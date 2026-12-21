# syntax=docker/dockerfile:1
# Keep the deployed upstream release; add only our fork's changes (weekly reset recovery,
# native-harness routing, Opus 5.6, key policies) and our fork of the management panel.
FROM golang:1.26-bookworm AS build
WORKDIR /src
ADD --checksum=sha256:4235c5ceab9e939a058153f9079d07f2cc1347a1914d0bfd46e26ca90e4a337d https://codeload.github.com/mia-riezebos/CLIProxyAPI/tar.gz/c715b59c4e26b85919516e4fec4f164914ab6e74 /tmp/source.tar.gz
RUN tar -xzf /tmp/source.tar.gz --strip-components=1 && rm /tmp/source.tar.gz
RUN go test ./sdk/cliproxy/auth ./internal/config ./internal/keyquota
RUN CGO_ENABLED=1 go build -buildvcs=false -ldflags="-s -w -X main.Version=v8.0.77-yggdrasil-key-policies -X main.Commit=c715b59c4e26b85919516e4fec4f164914ab6e74" -o /out/CLIProxyAPI ./cmd/server

FROM oven/bun:1.4.3 AS panel
WORKDIR /src
ADD --checksum=sha256:6004bff6a51f5a1375e5d00029cdeaff07f6bd86918f7f6a2a49dfbd047d5e6c https://codeload.github.com/mia-riezebos/Cli-Proxy-API-Management-Center/tar.gz/2eba684da90eab5f0064fa693d23ee247812dd5c /tmp/panel.tar.gz
RUN tar -xzf /tmp/panel.tar.gz --strip-components=1 && rm /tmp/panel.tar.gz
RUN bun install --frozen-lockfile && bun run build && mv dist/index.html /out-management.html

FROM eceasy/cli-proxy-api:v8.0.77@sha256:2acf44fbadf9933a04e971048b4c2ddd184ce6e3ea08fc2dc25354f3a365f5ab
LABEL org.opencontainers.image.source=https://github.com/mia-cx/yggdrasil-spec
COPY --from=build /out/CLIProxyAPI /CLIProxyAPI/CLIProxyAPI
# Serve the panel shipped in this image instead of the copy CPA once downloaded to /data/static.
COPY --from=panel /out-management.html /CLIProxyAPI/panel/management.html
ENV MANAGEMENT_STATIC_PATH=/CLIProxyAPI/panel/management.html
