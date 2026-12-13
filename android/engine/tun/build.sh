#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/bridge"
cache="$(cd ../../.. && pwd)/.gradle"
export GOBIN="$cache/bin"
export PATH="$GOBIN:$cache/go-sdk/go/bin:$PATH"
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/28.2.13676358}"
if ! command -v go >/dev/null; then
    echo "Install Go 1.27.5 to build the Android VPN library." >&2
    exit 1
fi
go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind
go test -timeout 45s ./...
mkdir -p "$(dirname "$1")"
gomobile bind -androidapi 29 -target android/arm64,android/amd64 -trimpath -ldflags="-s -w" -o "$1" .
