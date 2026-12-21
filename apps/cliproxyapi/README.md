# CLIProxyAPI fork

This image builds the deployed v8.0.77 release with three additions from our
fork, kept on its `yggdrasil/v8.0.77-opus-5-6` branch:

- [weekly reset recovery](https://github.com/mia-riezebos/CLIProxyAPI/compare/a5e8f69e56309e1ef6d6872e667da81fdfbce2ce...cfb19c18378d40bfa950af1436e2d7475145a44f)
- [native-harness routing](https://github.com/mia-riezebos/CLIProxyAPI/compare/cfb19c18378d40bfa950af1436e2d7475145a44f...863d2959714989c6fdf1c75c39c8600fb82bb0df)
- [Claude Opus 5.6](https://github.com/mia-riezebos/CLIProxyAPI/compare/863d2959714989c6fdf1c75c39c8600fb82bb0df...a8d75ab1b617291e84037d0d86b9b2300205e8e6)

The Dockerfile pins the fork source commit and archive checksum, then replaces
the binary in the same upstream runtime image. Auth-manager, config and model
catalog tests run during the build.

`.github/workflows/cliproxyapi.yaml` publishes an amd64 image tagged with this
repository's full commit. Pin the resulting digest in
`argocd/cliproxyapi/deployment.yaml`. Publishing an image does not deploy it.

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

Keep future updates based on the selected upstream release, and retain its
existing model catalog and provider behavior unless an upgrade is requested.
