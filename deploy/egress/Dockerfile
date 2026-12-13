FROM --platform=$BUILDPLATFORM golang:1.27.4 AS builder
WORKDIR /src
RUN go mod download tailscale.com@v1.106.5 && \
    cp -R "$(go env GOMODCACHE)/tailscale.com@v1.106.5/." . && \
    chmod -R u+w . && \
    grep -Fq 'httpProxyHandler(dialer.UserDial)' cmd/tailscaled/proxy.go && \
    sed -i 's/httpProxyHandler(dialer.UserDial)/httpProxyHandler(dialer.ProxyDial)/' cmd/tailscaled/proxy.go
COPY proxy_dial*.go net/tsdial/
ENV CGO_ENABLED=0
RUN go test -run '^TestProxyDial$' ./net/tsdial
ARG TARGETARCH
RUN GOOS=linux GOARCH=$TARGETARCH go build -trimpath \
    -ldflags="-s -w -X tailscale.com/version.shortStamp=1.106.5 -X tailscale.com/version.longStamp=1.106.5-sway" \
    -o /out/ ./cmd/tailscaled ./cmd/tailscale

FROM ruby:4.0.9-alpine
COPY --from=builder /out/ /usr/local/bin/
COPY --from=builder /src/LICENSE /usr/local/share/licenses/tailscale/LICENSE
