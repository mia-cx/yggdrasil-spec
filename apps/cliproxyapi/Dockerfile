# syntax=docker/dockerfile:1
# Keep the deployed upstream release; add only our fork's weekly reset recovery, native-harness routing and Claude Opus 5.6.
FROM golang:1.26-bookworm AS build
WORKDIR /src
ADD --checksum=sha256:c499064017bd998ea255490c7b20cfd3dbac4d3a50f7b4055d232fbfdf26d4dc https://codeload.github.com/mia-riezebos/CLIProxyAPI/tar.gz/a8d75ab1b617291e84037d0d86b9b2300205e8e6 /tmp/source.tar.gz
RUN tar -xzf /tmp/source.tar.gz --strip-components=1 && rm /tmp/source.tar.gz
RUN go test ./sdk/cliproxy/auth ./internal/config ./internal/registry
RUN CGO_ENABLED=1 go build -buildvcs=false -ldflags="-s -w -X main.Version=v8.0.77-yggdrasil-opus-5-6 -X main.Commit=a8d75ab1b617291e84037d0d86b9b2300205e8e6" -o /out/CLIProxyAPI ./cmd/server

FROM eceasy/cli-proxy-api:v8.0.77@sha256:2acf44fbadf9933a04e971048b4c2ddd184ce6e3ea08fc2dc25354f3a365f5ab
LABEL org.opencontainers.image.source=https://github.com/mia-cx/yggdrasil-spec
COPY --from=build /out/CLIProxyAPI /CLIProxyAPI/CLIProxyAPI
