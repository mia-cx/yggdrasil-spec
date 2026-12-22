# syntax=docker/dockerfile:1
# Keep the deployed upstream release; add only our fork's changes (weekly reset recovery,
# native-harness routing, Opus 5.6, key policies, Daybreak, console paths) and our console.
FROM golang:1.26-bookworm AS build
WORKDIR /src
ADD --checksum=sha256:85c2bbb7c00a982110fffcc669a2764cf127941207748733f7e77d59854cf102 https://codeload.github.com/mia-riezebos/CLIProxyAPI/tar.gz/7a3da07b637c82064b30f43dfa393a370f34562f /tmp/source.tar.gz
RUN tar -xzf /tmp/source.tar.gz --strip-components=1 && rm /tmp/source.tar.gz
RUN go test ./sdk/cliproxy/auth ./internal/config ./internal/registry ./internal/keyquota
RUN CGO_ENABLED=1 go build -buildvcs=false -ldflags="-s -w -X main.Version=v8.0.77-yggdrasil-console -X main.Commit=7a3da07b637c82064b30f43dfa393a370f34562f" -o /out/CLIProxyAPI ./cmd/server

FROM node:24-alpine AS console
WORKDIR /src
ADD --checksum=sha256:93fef74224e7078b08601fafa290cc26f30800da531d4fa6225bc9e10a163e73 https://codeload.github.com/mia-cx/cpa-console/tar.gz/0521ffa8b65cc64519c96b8950d3a8ed16afe055 /tmp/console.tar.gz
RUN tar -xzf /tmp/console.tar.gz --strip-components=1 && rm /tmp/console.tar.gz
RUN corepack enable && pnpm install --frozen-lockfile && pnpm build

FROM eceasy/cli-proxy-api:v8.0.77@sha256:2acf44fbadf9933a04e971048b4c2ddd184ce6e3ea08fc2dc25354f3a365f5ab
LABEL org.opencontainers.image.source=https://github.com/mia-cx/yggdrasil-spec
COPY --from=build /out/CLIProxyAPI /CLIProxyAPI/CLIProxyAPI
# Serve the console shipped in this image instead of the copy CPA once downloaded to /data/static.
# A deployment that sets MANAGEMENT_STATIC_PATH itself overrides this.
COPY --from=console /src/dist/management.html /CLIProxyAPI/panel/management.html
ENV MANAGEMENT_STATIC_PATH=/CLIProxyAPI/panel/management.html
