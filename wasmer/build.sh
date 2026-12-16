#!/usr/bin/env bash
# Build ARTEX as a WASIX module for Wasmer Edge (see docs/wasmer.md).
#
#   GO=/path/to/go-wasix/bin/go wasmer/build.sh
#
# Output: dist/wasmer/artex.wasm, which wasmer.toml at the repository root packages.
#
# Toolchain: a stock Go toolchain compiles GOOS=wasip1, but its wasip1 port has no
# sockets, so the server could not listen. Wasmer's WASIX fork of Go
# (github.com/wasix-org/go) adds them. go.mod asks for Go 1.26.11, so the fork's
# 1.25 releases are too old: build the wasix-cgo-1.27.0 branch (pinned in
# .github/workflows/wasmer.yml) and point GO at it. GO=go with a stock toolchain
# still type-checks the whole program, which is how CI catches a regression in the
# WASI build without the fork.
#
# Environment:
#   GO=go                         Go binary (the WASIX fork for a deployable build).
#   ARTEX_SKIP_FRONTEND=1         Reuse server/webui/dist instead of rebuilding the UI.
#   ARTEX_BUILD_VERSION=dev       Version embedded in the binary.
#   ARTEX_WASM_OUTPUT=dist/wasmer/artex.wasm
set -euo pipefail

cd "$(cd "$(dirname "$0")/.." && pwd)"

info() { printf '\033[36m[*]\033[0m %s\n' "$*"; }
ok() { printf '\033[32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

GO="${GO:-go}"
OUT="${ARTEX_WASM_OUTPUT:-dist/wasmer/artex.wasm}"
VERSION="${ARTEX_BUILD_VERSION:-dev}"
VERSION="${VERSION#v}"
REVISION="${ARTEX_REVISION:-}"
if [ -z "$REVISION" ] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  REVISION="$(git rev-parse HEAD 2>/dev/null || true)"
fi
WORK=".wasmer-build"

info "Go toolchain: $("$GO" version)"

# ---------------------------------------------------------------- frontend ---
if [ "${ARTEX_SKIP_FRONTEND:-0}" = "1" ]; then
  [ -f server/webui/dist/index.html ] || die "ARTEX_SKIP_FRONTEND=1 but server/webui/dist/index.html does not exist"
else
  command -v npm >/dev/null 2>&1 || die "npm is required to build the frontend (or set ARTEX_SKIP_FRONTEND=1)"
  info "Building frontend static assets"
  (cd web && npm ci --ignore-scripts && npm run build:static)
  rm -rf server/webui/dist && mkdir -p server/webui/dist
  cp -R web/out/. server/webui/dist/
fi

# ------------------------------------------------- patched dependencies ---
# Two dependencies need small WASI build-constraint fixes (no process groups, no
# PTY). They are patched in a scratch copy and swapped in through an alternate
# module file, so the native build and go.mod stay untouched.
rm -rf "$WORK" && mkdir -p "$WORK"
GOFLAGS=-mod=mod "$GO" mod download github.com/Autumn-27/norma github.com/hinshun/vt10x
patch_module() { # module, directory name, patch file
  local dir
  dir="$("$GO" list -m -f '{{.Dir}}' "$1")"
  [ -n "$dir" ] && [ -d "$dir" ] || die "module $1 not found in the module cache"
  cp -R "$dir" "$WORK/$2"
  chmod -R u+w "$WORK/$2"
  patch -s -d "$WORK/$2" -p1 < "wasmer/patches/$3" || die "wasmer/patches/$3 no longer applies to $1: refresh the patch"
}
patch_module github.com/Autumn-27/norma norma norma.patch
patch_module github.com/hinshun/vt10x vt10x vt10x.patch
cp go.mod "$WORK/go.wasm.mod"
cp go.sum "$WORK/go.wasm.sum"
"$GO" mod edit -modfile="$WORK/go.wasm.mod" \
  -replace "github.com/Autumn-27/norma=./$WORK/norma" \
  -replace "github.com/hinshun/vt10x=./$WORK/vt10x"

# ------------------------------------------------------------------ build ---
info "Compiling wasip1/wasm, version ${VERSION}${REVISION:+ (${REVISION:0:12})}"
LDFLAGS="-s -w -buildid= -X main.version=${VERSION}"
[ -n "$REVISION" ] && LDFLAGS="${LDFLAGS} -X main.revision=${REVISION}"
mkdir -p "$(dirname "$OUT")"
# sqlite3_dotlk: WASI has no POSIX file locks; see traffic/sqlite_driver_wasip1.go.
CGO_ENABLED=0 GOOS=wasip1 GOARCH=wasm \
  "$GO" build \
    -modfile="$WORK/go.wasm.mod" \
    -tags "embedui sqlite3_dotlk" \
    -trimpath \
    -ldflags "$LDFLAGS" \
    -o "$OUT" \
    ./cmd/artex
ok "Build complete: $OUT ($(du -h "$OUT" | cut -f1))"
