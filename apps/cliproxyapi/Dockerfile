# syntax=docker/dockerfile:1
# Keep the deployed upstream release; add only our fork's changes (weekly reset recovery,
# native-harness routing, Opus 5.6, key policies, Daybreak) and our fork of the management panel.
FROM golang:1.26-bookworm AS build
WORKDIR /src
ADD --checksum=sha256:f6053db61b77588c6a2965ad6c9b237c2422a2677ad4623afdc0fbd12118ed0a https://codeload.github.com/mia-riezebos/CLIProxyAPI/tar.gz/55ea0729869e3573e349905a1d7669c4a21e6562 /tmp/source.tar.gz
RUN tar -xzf /tmp/source.tar.gz --strip-components=1 && rm /tmp/source.tar.gz
RUN go test ./sdk/cliproxy/auth ./internal/config ./internal/registry ./internal/keyquota
RUN CGO_ENABLED=1 go build -buildvcs=false -ldflags="-s -w -X main.Version=v8.0.77-yggdrasil-daybreak -X main.Commit=55ea0729869e3573e349905a1d7669c4a21e6562" -o /out/CLIProxyAPI ./cmd/server

FROM oven/bun:1.4.3 AS panel
WORKDIR /src
ADD --checksum=sha256:2cc4c606d0fcac91444e5be9b4cab32aebb0b5068bcca3a249ed0857caf84d80 https://codeload.github.com/mia-riezebos/Cli-Proxy-API-Management-Center/tar.gz/a67f68c3dec453b1c735be4399f27c84f469360f /tmp/panel.tar.gz
RUN tar -xzf /tmp/panel.tar.gz --strip-components=1 && rm /tmp/panel.tar.gz
RUN bun install --frozen-lockfile && bun run build && mv dist/index.html /out-management.html

FROM eceasy/cli-proxy-api:v8.0.77@sha256:2acf44fbadf9933a04e971048b4c2ddd184ce6e3ea08fc2dc25354f3a365f5ab
LABEL org.opencontainers.image.source=https://github.com/mia-cx/yggdrasil-spec
COPY --from=build /out/CLIProxyAPI /CLIProxyAPI/CLIProxyAPI
# Serve the panel shipped in this image instead of the copy CPA once downloaded to /data/static.
# A deployment that sets MANAGEMENT_STATIC_PATH itself overrides this.
COPY --from=panel /out-management.html /CLIProxyAPI/panel/management.html
ENV MANAGEMENT_STATIC_PATH=/CLIProxyAPI/panel/management.html
