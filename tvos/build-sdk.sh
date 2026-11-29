#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
platform=${1:-appletvos}
arch=${2:-arm64}
case "$platform/$arch" in
  appletvos/arm64) target=arm64-apple-tvos16.0 ;;
  appletvsimulator/arm64|appletvsimulator/x86_64) target="$arch-apple-tvos16.0-simulator" ;;
  *) echo "Unsupported target: $platform/$arch" >&2; exit 2 ;;
esac
command -v go >/dev/null || { echo 'Install Go 1.26.3+ and retry.' >&2; exit 1; }
out="$PWD/.build/$platform/$arch"
src="$PWD/.build/openhg"
pin=$(awk '/^  openhongguo:/{p=1} p && /resolved-ref:/{print $2; exit}' ../pubspec.lock)
[[ "$pin" =~ ^[0-9a-f]{40}$ ]]
mkdir -p "$out"
if [[ ! -d "$src/.git" ]]; then git init -q "$src"; fi
if ! git -C "$src" cat-file -e "$pin^{commit}" 2>/dev/null; then
  git -C "$src" fetch --depth 1 https://github.com/Sxuan-Coder/openhongguo.git "$pin"
fi
git -C "$src" checkout -q --detach "$pin"
work="$out/module"
mkdir -p "$work"
cp bridge/main.go "$work/"
cd "$work"
if [[ ! -f go.mod ]]; then go mod init apextv.local/bridge; fi
go mod edit -require=github.com/beilunyang/openhongguo@v0.0.0 -replace="github.com/beilunyang/openhongguo=$src"
sdk=$(xcrun --sdk "$platform" --show-sdk-path)
export CC="$(xcrun --sdk "$platform" --find clang) -target $target -isysroot $sdk"
export GOOS=ios CGO_ENABLED=1 GOARCH="$arch"
if [[ "$arch" == x86_64 ]]; then export GOARCH=amd64; fi
go build -mod=mod -buildmode=c-archive -o "$out/libApexSDK.a" .
