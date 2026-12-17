#!/usr/bin/env bash
# Builds swift-syntax as a SwiftPM prebuilt ("MacroSupport") for the Swift toolchain on PATH and this machine's
# platform, the same way SwiftPM's own swift-build-prebuilts tool does, and signs its manifest.
#
#   build-prebuilt.sh <swift-syntax version> <output dir> <leaf key .pem> <leaf cert .cer> <root cert .cer>
#
# Writes, in the layout SwiftPM downloads from:
#   <output dir>/swift-syntax/<version>/<toolchain tag>-<platform>.json
#   <output dir>/swift-syntax/<version>/<toolchain tag>-<platform>-MacroSupport.(zip|tar.gz)
#
# Runs on Linux and on Windows (Git Bash). macOS works for local tests with the installed toolchain only.
# Requires swift, git, jq, python3 (or python), openssl.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }
[ $# -eq 5 ] || die "usage: build-prebuilt.sh <swift-syntax version> <output dir> <leaf key> <leaf cert> <root cert>"
SYNTAX=$1
abs() { (cd "$(dirname "$1")" && printf '%s/%s\n' "$(pwd)" "$(basename "$1")"); }
mkdir -p "$2"; OUT=$(cd "$2" && pwd)
KEY=$(abs "$3"); LEAF=$(abs "$4"); ROOT=$(abs "$5")
HERE=$(cd "$(dirname "$0")" && pwd)
PYTHON=$(command -v python3 || command -v python) || die "python not found"

# --- toolchain tag and platform, as SwiftPM names them -------------------------------------
TAG=$(swiftc -print-target-info | jq -r '.swiftCompilerTag // empty' | tr -d '\r')
[ -n "$TAG" ] || die "swiftc reports no swiftCompilerTag"
case "$(uname -s)" in
  Linux)
    # shellcheck disable=SC1091
    . /etc/os-release
    arch=$(uname -m)
    case "$ID-${VERSION_CODENAME:-}" in
      ubuntu-noble|ubuntu-jammy|ubuntu-focal) PLATFORM="ubuntu_${VERSION_CODENAME}_$arch" ;;
      *) die "no SwiftPM prebuilt platform name known for $ID ${VERSION_CODENAME:-}" ;;
    esac
    EXT=tar.gz; LIB=libMacroSupport.a ;;
  MINGW*|MSYS*)
    case "${PROCESSOR_ARCHITECTURE:-}" in
      AMD64) PLATFORM=windows_x86_64 ;;
      ARM64) PLATFORM=windows_aarch64 ;;
      *) die "unknown Windows architecture '${PROCESSOR_ARCHITECTURE:-}'" ;;
    esac
    EXT=zip; LIB=MacroSupport.lib ;;
  Darwin)
    case $TAG in
      swiftlang-*) PLATFORM=$(jq -r .CanonicalName "$(xcrun --sdk macosx --show-sdk-path)/SDKSettings.json") ;;
      *) PLATFORM=macos_universal ;;
    esac
    EXT=zip; LIB=libMacroSupport.a ;;
  *) die "unsupported host $(uname -s)" ;;
esac
NAME="$TAG-$PLATFORM"
echo "prebuilt: swift-syntax $SYNTAX for $NAME"

# --- build -------------------------------------------------------------------------------------
WORK=$(mktemp -d "${TMPDIR:-/tmp}/prebuilt.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
git clone -q --depth 1 --branch "$SYNTAX" -c advice.detachedHead=false \
  https://github.com/swiftlang/swift-syntax.git "$WORK/ss"
cd "$WORK/ss"
swift package dump-package >"$WORK/package.json"
# The targets of every library product plus everything they depend on, like SwiftPM's builder.
TARGETS=$(jq -r '
  (.targets | map({key: .name, value: [.dependencies[] | (.byName // .target // empty) | .[0]]}) | from_entries) as $deps
  | [.products[] | select(.type | has("library")) | .targets[]] | unique
  | until((. as $s | ([$s[] | $deps[.] // [] | .[]] | unique) - $s | length) == 0;
          . as $s | ($s + [$s[] | $deps[.] // [] | .[]]) | unique)
  | map(select($deps[.] != null)) | map("\"\(.)\"") | join(",")' "$WORK/package.json" | tr -d '\r')
PRODUCTS=$(jq -r '[.products[] | select(.type | has("library")) | .name] | join(",")' "$WORK/package.json" | tr -d '\r')
INCLUDES=$(jq -r '[.targets[] | select(.name | test("CShims$")) | "\(.path // ("Sources/" + .name))/include"] | join(",")' "$WORK/package.json" | tr -d '\r')
[ -n "$TARGETS" ] && [ -n "$PRODUCTS" ] || die "could not read swift-syntax's targets and products"
printf '\npackage.products += [.library(name: "MacroSupport", type: .static, targets: [%s])]\n' "$TARGETS" >>Package.swift

# The classic build system puts the library and the modules where this script looks for them.
swift build -c release -debug-info-format none --product MacroSupport --build-system native
BIN=$(swift build -c release --build-system native --show-bin-path | tr -d '\r')
if command -v cygpath >/dev/null; then BIN=$(cygpath -u "$BIN"); fi

STAGE="$WORK/stage"; mkdir -p "$STAGE/lib" "$STAGE/Modules"
built=$(find "$BIN" -maxdepth 1 -type f \( -name 'libMacroSupport.a' -o -name 'MacroSupport.lib' \) | head -1)
[ -n "$built" ] || die "no MacroSupport library in $BIN"
cp "$built" "$STAGE/lib/$LIB"
# Only swift-syntax's own modules: the module cache next to them holds the SDK's.
find "$BIN" -maxdepth 2 -name '*.swiftmodule' -type f -not -path '*/ModuleCache/*' -exec cp {} "$STAGE/Modules/" \;
modules=$(find "$STAGE/Modules" -name '*.swiftmodule' | wc -l | tr -d ' ')
[ "$modules" -gt 0 ] || die "no .swiftmodule files in $BIN"
echo "packed $modules modules and $LIB"

# --- pack and sign -----------------------------------------------------------------------------
DEST="$OUT/swift-syntax/$SYNTAX"; mkdir -p "$DEST"
ARCHIVE="$DEST/$NAME-MacroSupport.$EXT"
rm -f "$ARCHIVE"
cd "$STAGE"
if [ "$EXT" = zip ]; then "$PYTHON" -I -m zipfile -c "$ARCHIVE" lib Modules; else tar -czf "$ARCHIVE" lib Modules; fi
"$PYTHON" -I "$HERE/sign_manifest.py" "$ARCHIVE" "$DEST/$NAME.json" "$KEY" "$LEAF" "$ROOT" "$PRODUCTS" "$INCLUDES" >/dev/null
cd "$OUT"
echo "wrote swift-syntax/$SYNTAX/$NAME.json and $(basename "$ARCHIVE")"
