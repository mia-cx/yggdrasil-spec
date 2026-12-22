# CLIProxyAPI fork

This image builds the deployed v8.0.77 release with additions from our fork,
kept on its `yggdrasil/v8.0.77-console` branch:

- [weekly reset recovery](https://github.com/mia-riezebos/CLIProxyAPI/compare/a5e8f69e56309e1ef6d6872e667da81fdfbce2ce...cfb19c18378d40bfa950af1436e2d7475145a44f)
- [native-harness routing](https://github.com/mia-riezebos/CLIProxyAPI/compare/cfb19c18378d40bfa950af1436e2d7475145a44f...863d2959714989c6fdf1c75c39c8600fb82bb0df)
- [Claude Opus 5.6](https://github.com/mia-riezebos/CLIProxyAPI/compare/863d2959714989c6fdf1c75c39c8600fb82bb0df...a8d75ab1b)
- [key policies](https://github.com/mia-riezebos/CLIProxyAPI/compare/a8d75ab1b...48f6b3298780ab7acbf3617a2f6883a2a16fc1dc)
- [Daybreak](https://github.com/mia-riezebos/CLIProxyAPI/compare/48f6b3298780ab7acbf3617a2f6883a2a16fc1dc...c7e17452e9b161c4ebfa6505a859050a6e0d779e)
- [console paths](https://github.com/mia-riezebos/CLIProxyAPI/compare/c7e17452e9b161c4ebfa6505a859050a6e0d779e...7a3da07b637c82064b30f43dfa393a370f34562f):
  the management console is also served at `/app` and `/dashboard`

Instead of upstream's management panel it ships our own console,
[`mia-cx/cpa-console`](https://github.com/mia-cx/cpa-console) (SvelteKit,
Tailwind, shadcn-svelte). It groups pages by task (Access, Upstream, Routing,
Activity, System), searches every page and setting (Ctrl/⌘ K), and edits key
policies, Daybreak access, the quota poll interval and native-harness routing.

The Dockerfile pins the fork and console commits and their archive checksums,
replaces the binary in the same upstream runtime image, and builds the console
into `/CLIProxyAPI/panel/management.html`. `MANAGEMENT_STATIC_PATH` points CPA
at that file, so `/management.html`, `/app` and `/dashboard` serve the console
from the image rather than the copy CPA once downloaded to `/data/static`.
Auth-manager, config, model catalog and key-quota tests run during the build.

`.github/workflows/cliproxyapi.yaml` publishes an amd64 image tagged with this
repository's full commit. Pin the resulting digest in
`argocd/cliproxyapi/deployment.yaml`. Publishing an image does not deploy it.

The deployment sets `MANAGEMENT_STATIC_PATH=/data/static` for the panel CPA
used to download, and that overrides the image's value. In the same change that
pins an image with the bundled panel, delete that `env` entry; otherwise
`/management.html` keeps serving the old copy on the volume. Pinning an older
image without the entry leaves no panel at the image path, so revert both
together.

## Weekly reset recovery

The fork adds `upstream.codex.auto-reset-weekly-limit`, defaulting to false.
Our seed config enables it. Existing installations require an authenticated
`PUT /v8/management/config/upstream/codex/auto-reset-weekly-limit` with JSON
body `true` after deploying the image; this changes only that field and
persists it on CPA's volume. Set it to `false` to disable automatic redemption.

The recovery contract and journal are described in the
[fork documentation](https://github.com/mia-riezebos/CLIProxyAPI/blob/cfb19c18378d40bfa950af1436e2d7475145a44f/docs/codex-weekly-reset.md).

## Native-harness routing

Each model family runs only in its own harness: Claude models only from Claude
Code, Gemini models only from the Antigravity CLI. CPA tracks usage; it doesn't
hand one provider's sign-in to another provider's client.

`routing.native-harness` maps a provider to the inbound API formats that may
reach it. A request for a restricted provider's model in any other format gets
a 403 before a credential is tried, and model listings hide what the endpoint
can't use. Unlisted providers are unrestricted, and an empty map (the default)
keeps upstream behavior. Our seed config restricts `claude` to the Claude
Messages API and `antigravity` to the Gemini API. Existing installations
require an authenticated `PUT /v8/management/config/routing/native-harness`
with JSON body `{"claude":["claude"],"antigravity":["gemini"]}` after deploying
the image; it applies immediately and persists on CPA's volume.

The check matches the API format, not the program, so any client speaking the
Claude Messages API can still reach Claude models. See the
[fork documentation](https://github.com/mia-riezebos/CLIProxyAPI/blob/863d2959714989c6fdf1c75c39c8600fb82bb0df/docs/native-harness.md).

## Claude Opus 5.6

Upstream's model catalog doesn't list `claude-opus-5-6` yet, so the fork adds
it with Opus 5.5's capabilities until the catalog does. Opus 5.6 gets the same
request handling as Opus 5.5, and its refusal fallback is `claude-opus-5-5`.
No config change is needed.

## Key policies

`access.key-policies` gives a client key a name, the upstream providers and
model globs it may use, and caps on its share of each subscription pool:

```yaml
access:
  key-policies:
    - key: sk-…
      name: spacedouut
      providers: [codex]
      models: ["gpt-6.2-*"]
      quota: { codex: { 5h: 50, weekly: 20 } }
```

A pool is a provider, or `antigravity/gemini` and `antigravity/claude-gpt` for
Antigravity's two model groups. Windows are `5h`, `daily` or `weekly`, as the
provider reports them. Every 5 minutes (`access.quota-poll-interval`) CPA reads
each Claude, Codex, Antigravity and Devin account's usage endpoint and splits
any rise across client keys by their token share since the last rise. A key
past a cap gets 429 until that window resets, so it can overshoot by up to one
interval. Models or providers outside a key's lists get 403. Keys without a
policy are unrestricted.

Edit policies in the console under **Access → Client keys → Edit policy**, or with
`PUT /v8/management/config/access/key-policies`.
`GET /v8/management/key-quota` reports each pool's utilization and each key's
consumption. CPA keeps its attribution ledger in `/data/key-quota.json`. See the
[fork documentation](https://github.com/mia-riezebos/CLIProxyAPI/blob/c7e17452e9b161c4ebfa6505a859050a6e0d779e/docs/key-policies.md).

## Daybreak

Codex's Daybreak mode (OpenAI's cyber access programs) works through CPA. Each
poll also reads every Codex account's own model catalog, so CPA's catalog
advertises Daybreak where an account is enrolled. A Daybreak request goes only
to enrolled accounts; with none, CPA returns OpenAI's
`403 access_program_not_enabled`. Only the Codex CLI, identified by its
User-Agent, is offered Daybreak; other clients get
`403 daybreak_requires_codex`. A client faking that User-Agent gets through, so
the key policy is what limits who may use it. A key with a policy may use
Daybreak only when its policy sets `daybreak: true` (**Allow Daybreak** in the
policy editor); keys without a policy are unrestricted.

Codex sends Daybreak selections only to providers that declare support, so the
`cpa` provider needs this in `~/.codex/config.toml`:

```toml
[model_providers.cpa.capabilities]
cyber_access_programs = true
```

See the
[fork documentation](https://github.com/mia-riezebos/CLIProxyAPI/blob/c7e17452e9b161c4ebfa6505a859050a6e0d779e/docs/daybreak.md).

Keep future updates based on the selected upstream release, and retain its
existing model catalog and provider behavior unless an upgrade is requested.
