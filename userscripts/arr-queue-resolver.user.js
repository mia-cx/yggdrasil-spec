// ==UserScript==
// @name         Arr queue resolver
// @namespace    https://github.com/mia-cx/yggdrasil-spec
// @version      1.0.1
// @description  Resolve every Sonarr/Radarr download stuck at "import pending" in one pass: import the upgrades, remove the rest.
// @match        https://sonarr.yggdrasil.mia.cx/*
// @match        https://radarr.yggdrasil.mia.cx/*
// @grant        none
// @run-at       document-idle
// @downloadURL  https://raw.githubusercontent.com/mia-cx/yggdrasil-spec/main/userscripts/arr-queue-resolver.user.js
// @updateURL    https://raw.githubusercontent.com/mia-cx/yggdrasil-spec/main/userscripts/arr-queue-resolver.user.js
// ==/UserScript==

(() => {
  if (!window.Sonarr && !window.Radarr) return;
  const isSonarr = Boolean(window.Sonarr);
  /** The page sets only `urlBase` up front; the API key arrives later from /initialize.json, so read it per request. */
  const config = () => window.Sonarr ?? window.Radarr;

  // ---- Rules: tune here -----------------------------------------------------

  /** Higher wins. AV1 and HEVC count as equals; anything unrecognised skips the codec rule. */
  const CODECS = [
    [/\b(av1|x265|h\.?265|hevc)\b/i, 1],
    [/\b(x264|h\.?264|avc)\b/i, 0],
  ];

  /** Compared in order; the first rule where both files differ decides. */
  const RULES = [
    ['quality', (f) => f.rank],
    ['custom format score', (f) => f.score],
    ['codec', (f) => f.codec],
    ['revision', (f) => f.revision],
  ];

  /** Is `candidate` better than `existing`? Names the rule that decided. */
  function compare(candidate, existing) {
    for (const [rule, key] of RULES) {
      const a = key(candidate);
      const b = key(existing);
      if (a == null || b == null || a === b) continue;
      return { better: a > b, rule };
    }
    return { better: false, rule: null };
  }

  // ---- Arr API ----------------------------------------------------------------

  /** Rejections that only say "not an upgrade"; the rules above re-judge those. */
  const UPGRADE_REJECTION = /^Not an? .*upgrade for existing/i;
  const STUCK_STATES = new Set(['importPending', 'importBlocked']);

  async function api(path, init = {}) {
    const { urlBase, apiKey } = config();
    const res = await fetch(`${urlBase}/api/v3/${path}`, {
      ...init,
      headers: { 'X-Api-Key': apiKey, 'Content-Type': 'application/json' },
    });
    const body = await res.text();
    if (!res.ok) throw new Error(`${init.method ?? 'GET'} ${path}: ${res.status} ${body}`);
    return body ? JSON.parse(body) : null;
  }

  function codecRank(...texts) {
    for (const text of texts.filter(Boolean)) {
      for (const [pattern, rank] of CODECS) if (pattern.test(text)) return rank;
    }
    return null;
  }

  /** The comparable facts of one file, candidate or library. */
  function facts(file, profile, ...codecTexts) {
    const { quality, revision } = file.quality;
    const rank = profile.items.findIndex(
      (item) => item.quality?.id === quality.id || item.items?.some((sub) => sub.quality.id === quality.id),
    );
    return {
      label: `${quality.name}, CF ${file.customFormatScore}`,
      rank,
      score: file.customFormatScore,
      codec: codecRank(...codecTexts),
      revision: revision.version * 100 + revision.real,
    };
  }

  function importPayload(candidate) {
    const { path, folderName, downloadId, quality, languages, releaseGroup, indexerFlags } = candidate;
    const target = isSonarr
      ? {
          seriesId: candidate.series.id,
          episodeIds: candidate.episodes.map((e) => e.id),
          releaseType: candidate.releaseType,
        }
      : { movieId: candidate.movie.id };
    return { path, folderName, downloadId, quality, languages, releaseGroup, indexerFlags, ...target };
  }

  /** Decide one candidate file against the library files it would replace. */
  async function decideFile(candidate, profiles, libraryFile) {
    const blocker = candidate.rejections.find((r) => !UPGRADE_REJECTION.test(r.reason));
    if (blocker) return { action: 'leave', reason: blocker.reason };
    const media = isSonarr ? candidate.series && candidate.episodes?.length : candidate.movie;
    if (!media) return { action: 'leave', reason: `Not matched to ${isSonarr ? 'an episode' : 'a movie'}` };

    const profile = profiles.get((isSonarr ? candidate.series : candidate.movie).qualityProfileId);
    const fileIds = isSonarr ? candidate.episodes.map((e) => e.episodeFileId) : [candidate.movie.movieFileId];
    const payload = importPayload(candidate);
    if (fileIds.some((id) => !id)) return { action: 'import', reason: 'No library file yet', payload };

    const mine = facts(candidate, profile, candidate.name, candidate.relativePath);
    let beaten;
    for (const id of new Set(fileIds)) {
      const lib = await libraryFile(id);
      const theirs = facts(lib, profile, lib.mediaInfo?.videoCodec, lib.sceneName, lib.relativePath);
      const { better, rule } = compare(mine, theirs);
      if (!better) {
        const why = rule ? `wins on ${rule}` : 'is as good';
        return { action: 'remove', reason: `Library ${theirs.label} ${why} (this: ${mine.label})` };
      }
      beaten ??= `Beats library ${theirs.label} on ${rule}`;
    }
    return { action: 'import', reason: beaten, payload };
  }

  /** One row per stuck download: import its better files, remove it, or leave it. */
  async function plan(onProgress) {
    const queue = await api('queue?page=1&pageSize=1000&includeUnknownSeriesItems=true&includeUnknownMovieItems=true');
    const downloads = new Map();
    for (const record of queue.records) {
      if (record.status === 'completed' && STUCK_STATES.has(record.trackedDownloadState)) {
        downloads.set(record.downloadId, downloads.get(record.downloadId) ?? record);
      }
    }
    const profiles = new Map((await api('qualityprofile')).map((p) => [p.id, p]));
    const files = new Map();
    const libraryFile = (id) => {
      if (!files.has(id)) files.set(id, api(`${isSonarr ? 'episodefile' : 'moviefile'}/${id}`));
      return files.get(id);
    };

    const rows = [];
    for (const record of downloads.values()) {
      onProgress(rows.length + 1, downloads.size);
      const row = { title: record.title, queueId: record.id, size: record.size };
      const candidates = await api(`manualimport?downloadId=${record.downloadId}&filterExistingFiles=true`);
      const decisions = [];
      for (const candidate of candidates) decisions.push(await decideFile(candidate, profiles, libraryFile));
      const leave = decisions.find((d) => d.action === 'leave');
      const imports = decisions.filter((d) => d.action === 'import');
      if (!decisions.length) {
        const messages = record.statusMessages.flatMap((m) => m.messages);
        rows.push({ ...row, action: 'leave', reason: messages[0] ?? 'No importable files' });
      } else if (leave) rows.push({ ...row, ...leave });
      else if (imports.length)
        rows.push({ ...row, action: 'import', reason: imports[0].reason, files: imports.map((d) => d.payload) });
      else rows.push({ ...row, ...decisions[0] });
    }
    return rows;
  }

  async function apply(rows) {
    const files = rows.flatMap((r) => (r.action === 'import' ? r.files : []));
    const ids = rows.filter((r) => r.action === 'remove').map((r) => r.queueId);
    if (files.length) {
      await api('command', {
        method: 'POST',
        body: JSON.stringify({ name: 'ManualImport', importMode: 'auto', files }),
      });
    }
    if (ids.length) {
      await api('queue/bulk?removeFromClient=true&blocklist=false', {
        method: 'DELETE',
        body: JSON.stringify({ ids }),
      });
    }
  }

  // ---- UI -------------------------------------------------------------------

  const ACTION_COLOR = { import: '#27c24c', remove: '#f05050', leave: '#888' };
  const gib = (bytes) => `${(bytes / 2 ** 30).toFixed(1)} GiB`;

  function openDialog() {
    const page = getComputedStyle(document.querySelector('[class*="PageToolbar-toolbar"]') ?? document.body);
    const dialog = document.createElement('dialog');
    dialog.style.cssText = `width:min(1100px,95vw);max-height:85vh;padding:0;border:0;border-radius:6px;
      background:${page.backgroundColor};color:${getComputedStyle(document.body).color};font:inherit;`;
    dialog.innerHTML = `
      <style>
        dialog::backdrop{background:#0009}
        .aqr-head,.aqr-foot{display:flex;align-items:center;gap:12px;padding:14px 20px}
        .aqr-head h2{margin:0;font-size:18px;font-weight:400;flex:1}
        .aqr-body{overflow:auto;max-height:calc(85vh - 120px);padding:0 20px}
        .aqr-body table{width:100%;border-collapse:collapse;font-size:13px}
        .aqr-body td{padding:6px 8px;border-top:1px solid #8883;vertical-align:top}
        .aqr-tag{display:inline-block;min-width:56px;padding:1px 6px;border-radius:3px;color:#fff;text-align:center;font-size:12px}
        .aqr-title{width:45%;overflow-wrap:anywhere}
        .aqr-reason{opacity:.75}
        .aqr-foot{justify-content:flex-end}
        .aqr-foot .aqr-status{flex:1;opacity:.75}
        .aqr-foot button{padding:6px 14px;border:1px solid #8886;border-radius:4px;background:transparent;color:inherit;font:inherit;cursor:pointer}
        .aqr-foot button.aqr-apply{background:#5d9cec;border-color:#5d9cec;color:#fff}
        .aqr-foot button:disabled{opacity:.5;cursor:default}
      </style>
      <div class="aqr-head"><h2>Resolve stuck imports</h2></div>
      <div class="aqr-body"><table><tbody></tbody></table></div>
      <div class="aqr-foot"><span class="aqr-status">Checking…</span>
        <button class="aqr-close">Cancel</button><button class="aqr-apply" disabled>Apply</button></div>`;
    const [tbody, status, close, applyButton] = ['tbody', '.aqr-status', '.aqr-close', '.aqr-apply'].map((s) =>
      dialog.querySelector(s),
    );
    close.onclick = () => dialog.close();
    dialog.onclose = () => dialog.remove();
    document.body.append(dialog);
    dialog.showModal();

    plan((done, total) => (status.textContent = `Checking ${done} of ${total}…`))
      .then((rows) => {
        const order = { import: 0, remove: 1, leave: 2 };
        rows.sort((a, b) => order[a.action] - order[b.action] || a.title.localeCompare(b.title));
        for (const row of rows) {
          const tr = tbody.insertRow();
          tr.innerHTML = `<td><span class="aqr-tag"></span></td><td class="aqr-title"></td><td class="aqr-reason"></td>`;
          const [tag, title, reason] = tr.cells;
          tag.firstChild.textContent = row.action;
          tag.firstChild.style.background = ACTION_COLOR[row.action];
          title.textContent = row.title;
          reason.textContent = row.reason;
        }
        const count = (action) => rows.filter((r) => r.action === action);
        const [imports, removes, leaves] = ['import', 'remove', 'leave'].map(count);
        const freed = removes.reduce((sum, r) => sum + r.size, 0);
        status.textContent = rows.length
          ? `${imports.length} import · ${removes.length} remove (${gib(freed)}) · ${leaves.length} leave`
          : 'Nothing is stuck.';
        const label = [imports.length && `import ${imports.length}`, removes.length && `remove ${removes.length}`];
        applyButton.textContent =
          label
            .filter(Boolean)
            .join(', ')
            .replace(/^./, (c) => c.toUpperCase()) || 'Apply';
        applyButton.disabled = !imports.length && !removes.length;
        applyButton.onclick = async () => {
          applyButton.disabled = true;
          status.textContent = 'Applying…';
          try {
            await apply(rows);
            status.textContent = `Done. ${imports.length} importing in the background, ${removes.length} removed.`;
            close.textContent = 'Close';
          } catch (error) {
            status.textContent = error.message;
          }
        };
      })
      .catch((error) => (status.textContent = error.message));
  }

  /** A toolbar button beside Sonarr's own, re-added whenever React re-renders the queue page. */
  function ensureButton() {
    if (!location.pathname.endsWith('/activity/queue') || document.querySelector('.aqr-button')) return;
    const section = document.querySelector('[class*="PageToolbarSection-left"]');
    const template = section?.querySelector('button[class*="PageToolbarButton-toolbarButton"]');
    if (!template) return;
    const button = template.cloneNode(true);
    button.classList.add('aqr-button');
    button.className = button.className.replace(/\S*isDisabled\S*/g, '');
    button.disabled = false;
    button.querySelector('svg').outerHTML =
      '<svg viewBox="0 0 24 24" width="21" height="21" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 6l2 2 4-4M3 14l2 2 4-4M13 6h8M13 14h8M13 20h8"/></svg>';
    button.querySelector('[class*="PageToolbarButton-label"]:not([class*="labelContainer"])').textContent =
      'Resolve Stuck';
    button.onclick = openDialog;
    section.append(button);
  }

  new MutationObserver(ensureButton).observe(document.body, { childList: true, subtree: true });
  ensureButton();
})();
