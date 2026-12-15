# syntax=docker/dockerfile:1
# Keep the deployed upstream release; add only our fork's weekly reset recovery and native-harness routing.
FROM golang:1.26-bookworm AS build
WORKDIR /src
ADD --checksum=sha256:caa2d610071228a2a54a87fa6688c14f8b434259310b563848396bbe6085526f https://codeload.github.com/mia-riezebos/CLIProxyAPI/tar.gz/863d2959714989c6fdf1c75c39c8600fb82bb0df /tmp/source.tar.gz
RUN tar -xzf /tmp/source.tar.gz --strip-components=1 && rm /tmp/source.tar.gz
RUN go test ./sdk/cliproxy/auth ./internal/config
RUN CGO_ENABLED=1 go build -buildvcs=false -ldflags="-s -w -X main.Version=v8.0.77-yggdrasil-native-harness -X main.Commit=863d2959714989c6fdf1c75c39c8600fb82bb0df" -o /out/CLIProxyAPI ./cmd/server

FROM eceasy/cli-proxy-api:v8.0.77@sha256:2acf44fbadf9933a04e971048b4c2ddd184ce6e3ea08fc2dc25354f3a365f5ab
LABEL org.opencontainers.image.source=https://github.com/mia-cx/yggdrasil-spec
COPY --from=build /out/CLIProxyAPI /CLIProxyAPI/CLIProxyAPI
