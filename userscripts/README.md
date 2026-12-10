# Userscripts

Install a script by opening its raw URL in a browser with a userscript manager (Violentmonkey or Tampermonkey). The manager updates it from the same URL.

## Arr queue resolver

[Install](https://raw.githubusercontent.com/mia-cx/yggdrasil-spec/main/userscripts/arr-queue-resolver.user.js)

Adds **Resolve Stuck** to the Sonarr and Radarr Activity → Queue toolbar. It previews a decision for every download stuck at "import pending" or "import blocked", and **Apply** carries them all out at once:

- **Import** files that beat the library file, or fill a missing one, in one `ManualImport` command.
- **Remove** downloads the library already matches or beats, deleting them from the download client without blocklisting.
- **Leave** anything else, such as unmatched releases, samples, or missing files, with the reason shown.

A candidate beats the library file on the first rule where they differ: quality rank in the quality profile, then custom format score, then codec (AV1 or HEVC over H.264), then revision (proper or repack). Tune the rules in `RULES` and `CODECS` at the top of the script.
