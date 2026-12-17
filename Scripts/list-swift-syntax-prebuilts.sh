#!/usr/bin/env bash
# List which swift-syntax prebuilts swift.org publishes, per Swift release,
# swift-syntax version and platform.
#
# SwiftPM fetches, below https://download.swift.org/prebuilts/swift-syntax/<ss>/ :
#   Swift 6.3 and later   <tag>-<platform>.json          one manifest per platform
#   Swift 6.2.x           <tag>-manifest.json            one manifest, platforms listed inside
#   Swift 6.1.x           6.1-manifest.json              one manifest for all 6.1 releases, platforms inside
# (Sources/Workspace/Workspace+Prebuilts.swift on release/6.1, release/6.2 and release/6.3.)
# There is no directory listing, so every combination is probed: with HTTP HEAD for the per-platform
# manifests, by reading the manifest for the two older schemes.
# Missing files answer 404, or 302 to swift.org/404.html (hence curl -L). A 404 makes SwiftPM silently build swift-syntax from source.
#
# Sources of the inputs:
#  * Swift releases: https://www.swift.org/api/v1/install/releases.json (official list with
#    release tags; the GitHub tags of swiftlang/swift matched it when cross-checked).
#  * swift-syntax versions: `git ls-remote --tags` (no API token or rate limit involved).
#  * Platforms: enum PrebuiltsPlatform in swiftlang/swift-package-manager, branches
#    release/6.4.2 and release/6.4.4, Sources/PackageModel/PrebuiltLibrary.swift
#    (naming also in Sources/Workspace/Workspace+Prebuilts.swift). When SwiftPM adds a
#    platform, append its raw value to PLATFORMS below.
#
# Requires bash (3.2 ok), curl, jq. Prebuilts exist since Swift 6.1 / swift-syntax 600.

set -euo pipefail

BASE=https://download.swift.org/prebuilts/swift-syntax
RELEASES_URL=https://www.swift.org/api/v1/install/releases.json
SYNTAX_REPO=https://github.com/swiftlang/swift-syntax.git
UA="swift-syntax-prebuilt-lister/1.0"
PLATFORMS="macos_universal macos_aarch64 macos_x86_64 windows_x86_64 windows_aarch64
ubuntu_noble_x86_64 ubuntu_noble_aarch64 ubuntu_jammy_x86_64 ubuntu_jammy_aarch64
ubuntu_focal_x86_64 ubuntu_focal_aarch64 fedora_39_x86_64 fedora_39_aarch64
amazonlinux2_x86_64 amazonlinux2_aarch64 rhel_ubi9_x86_64 rhel_ubi9_aarch64
debian_12_x86_64 debian_12_aarch64"
MIN_SWIFT="6.1"   # first Swift release with prebuilts
MIN_SYNTAX=600

usage() {
  cat <<'EOF'
Usage: list-swift-syntax-prebuilts.sh [options]

  --swift LIST      only these Swift releases, comma separated (e.g. 6.4.3,6.4.4)
  --syntax LIST     only these swift-syntax versions (e.g. 604.0.0)
  --platform LIST   only these platforms (e.g. windows_x86_64,macos_universal)
  --format FMT      table (default on a terminal), tsv (default when piped), json
  --local           also check the Swift toolchain installed here (macOS; covers Xcode tags)
  --check           exit 0 if every selected combination has a prebuilt, 1 if one is
                    missing, 2 if it could not be checked or on usage errors
  --jobs N          parallel requests (default 16)
  --self-test       probe two known-good and one known-missing URL
  -h, --help        this help

Status: found (HTTP 200), missing (404), error (could not check after retries).
Table cells: # found, . missing, ? error. Exit status 2 if any check failed.
EOF
}

die() { echo "error: $*" >&2; exit 2; }
SELF=$0

# probe <url>: prints found|missing|error. Retries transient failures (timeouts, 429, 5xx).
probe() {
  local url=$1 code attempt
  for attempt in 1 2 3 4; do
    code=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 10 --max-time 30 \
      -A "$UA" -IL --max-redirs 3 "$url" 2>/dev/null) || code=000
    case $code in # HEAD not allowed: retry once as ranged GET
      403|405|501) code=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 10 \
        --max-time 30 -A "$UA" -L --max-redirs 3 -r 0-0 "$url" 2>/dev/null) || code=000 ;;
    esac
    case $code in
      200|206) echo found; return ;;
      404) echo missing; return ;;
    esac
    [ "$attempt" -lt 4 ] && sleep "$attempt"
  done
  echo error
}

# probe_listed <manifest url> <platform>: for the Swift 6.1 and 6.2 schemes, where one manifest lists its
# platforms. Prints found|missing|error.
probe_listed() {
  local url=$1 platform=$2 body code attempt
  for attempt in 1 2 3 4; do
    body=$(curl -s -w '\n%{http_code}' --connect-timeout 10 --max-time 30 -A "$UA" -L --max-redirs 3 \
      "$url" 2>/dev/null) || body=$'\n000'
    code=${body##*$'\n'}
    case $code in
      200)
        if printf '%s' "${body%$'\n'*}" | jq -e --arg p "$platform" \
            '[.manifest.libraries[].artifacts[]?.platform] | index($p) != null' >/dev/null 2>&1; then
          echo found
        else
          echo missing
        fi
        return ;;
      404) echo missing; return ;;
    esac
    [ "$attempt" -lt 4 ] && sleep "$attempt"
  done
  echo error
}

# Hidden worker mode used by xargs: <syntax> <swift label> <platform> <name>
if [ "${1:-}" = --probe ]; then
  case $3 in
    6.1|6.1.*) status=$(probe_listed "$BASE/$2/6.1-manifest.json" "$4") ;;
    6.2|6.2.*) status=$(probe_listed "$BASE/$2/$5-manifest.json" "$4") ;;
    *) status=$(probe "$BASE/$2/$5-$4.json") ;;
  esac
  printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$status"
  exit 0
fi

self_test() {
  local fail=0 url want got
  while read -r want url; do
    got=$(probe "$BASE/$url")
    [ "$got" = "$want" ] || { echo "FAIL $url: expected $want, got $got" >&2; fail=1; }
  done <<'EOF'
found 604.0.0/swift-6.4.1-RELEASE-windows_x86_64.json
found 603.0.1/swift-6.3.2-RELEASE-ubuntu_noble_x86_64.json
missing 604.0.0/swift-6.4.3-RELEASE-windows_x86_64.json
EOF
  # The older schemes, through the worker: <want> <syntax> <swift> <platform> <tag>
  while read -r want ss swift platform tag; do
    got=$("$SELF" --probe "$ss" "$swift" "$platform" "$tag" | cut -f4)
    [ "$got" = "$want" ] || { echo "FAIL $ss Swift $swift $platform: expected $want, got $got" >&2; fail=1; }
  done <<'EOF'
found 602.0.0 6.2.4 ubuntu_noble_x86_64 swift-6.2.4-RELEASE
missing 602.0.0 6.2.4 macos_universal swift-6.2.4-RELEASE
found 600.0.1 6.1.2 macos_aarch64 swift-6.1.2-RELEASE
EOF
  [ $fail = 0 ] && echo "self-test ok" >&2
  return $fail
}

SWIFT_F="" SYNTAX_F="" PLAT_F="" FORMAT="" LOCAL=0 CHECK=0 JOBS=16 SELFTEST=0
while [ $# -gt 0 ]; do
  case $1 in
    --swift|--syntax|--platform|--format|--jobs)
      [ $# -ge 2 ] || die "$1 needs a value"
      case $1 in
        --swift) SWIFT_F=$2 ;; --syntax) SYNTAX_F=$2 ;; --platform) PLAT_F=$2 ;;
        --format) FORMAT=$2 ;; --jobs) JOBS=$2 ;;
      esac
      shift 2 ;;
    --local) LOCAL=1; shift ;;
    --check) CHECK=1; shift ;;
    --self-test) SELFTEST=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "unknown option $1" ;;
  esac
done
case $JOBS in ''|*[!0-9]*|0) die "--jobs needs a positive number" ;; esac
[ -n "$FORMAT" ] || { if [ -t 1 ]; then FORMAT=table; else FORMAT=tsv; fi; }
case $FORMAT in table|tsv|json) ;; *) die "--format must be table, tsv or json" ;; esac
command -v curl >/dev/null || die "curl not found"
command -v jq >/dev/null || die "jq not found"

if [ $SELFTEST = 1 ]; then self_test; exit $?; fi

# keep <filter> : stdin lines (first column) restricted to the comma list <filter>
keep() { if [ -z "$1" ]; then cat; else awk -F'\t' -v l=",$1," 'index(l, "," $1 ",")'; fi; }

TMP=$(mktemp -d "${TMPDIR:-/tmp}/prebuilts.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

# --- inputs -----------------------------------------------------------------
echo "fetching Swift releases ..." >&2
curl -sSf --retry 3 -A "$UA" "$RELEASES_URL" | jq -r --arg min "$MIN_SWIFT" '
  [.[] | select((.name | split(".") | map(tonumber)) >= ($min | split(".") | map(tonumber)))]
  | sort_by(.name | split(".") | map(tonumber)) | .[] | [.name, .tag] | @tsv' \
  >"$TMP/all-swift" || die "could not read $RELEASES_URL"
[ -s "$TMP/all-swift" ] || die "no Swift releases >= $MIN_SWIFT in $RELEASES_URL"

echo "fetching swift-syntax tags ..." >&2
git ls-remote --tags "$SYNTAX_REPO" >"$TMP/tags" || die "git ls-remote $SYNTAX_REPO failed"
sed -n 's|.*refs/tags/\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$|\1|p' "$TMP/tags" |
  awk -F. -v min=$MIN_SYNTAX '$1 >= min' | sort -t. -k1,1n -k2,2n -k3,3n >"$TMP/all-syntax"
[ -s "$TMP/all-syntax" ] || die "no swift-syntax tags >= $MIN_SYNTAX found"

tr ' ' '\n' <<<"$PLATFORMS" | grep . >"$TMP/all-plat"
# filter lists; a filter that matches nothing is an error (typo guard)
for kind in swift syntax plat; do
  case $kind in swift) f=$SWIFT_F; src=all-swift ;; syntax) f=$SYNTAX_F; src=all-syntax ;;
    plat) f=$PLAT_F; src=all-plat ;; esac
  keep "$f" <"$TMP/$src" >"$TMP/sel-$kind"
  [ -s "$TMP/sel-$kind" ] || die "--$kind '$f' matches nothing (known: $(cut -f1 "$TMP/$src" | tr '\n' ' '))"
  want=$(printf '%s' "$f" | tr ',' '\n' | grep -c . || true)
  have=$(cut -f1 "$TMP/sel-$kind" | grep -c . || true)
  if [ -n "$f" ] && [ "$want" -ne "$have" ]; then
    die "--$kind '$f': unknown entry (known: $(cut -f1 "$TMP/$src" | tr '\n' ' '))"
  fi
done

# --- jobs: <syntax> <swift label> <platform> <name used in the URL> ----------
: >"$TMP/jobs"
while read -r ss; do
  while IFS=$'\t' read -r name tag; do
    while read -r p; do echo "$ss $name $p $tag" >>"$TMP/jobs"; done <"$TMP/sel-plat"
  done <"$TMP/sel-swift"
  if [ $LOCAL = 1 ]; then
    [ "$(uname)" = Darwin ] || die "--local is only supported on macOS"
    ltag=$(swiftc -print-target-info | jq -r '.swiftCompilerTag // empty') ||
      die "swiftc -print-target-info failed"
    [ -n "$ltag" ] || die "swiftc reports no swiftCompilerTag"
    case $ltag in
      swiftlang-*) # Xcode toolchain: SwiftPM appends the SDK name instead of a platform
        sdk=$(xcrun --sdk macosx --show-sdk-path) || die "xcrun failed"
        lplat=$(jq -r .CanonicalName "$sdk/SDKSettings.json") || die "cannot read SDK name"
        echo "$ss local:$ltag $lplat $ltag" >>"$TMP/jobs" ;;
      *) echo "$ss local:$ltag macos_universal $ltag" >>"$TMP/jobs" ;;
    esac
  fi
done <"$TMP/sel-syntax"
TOTAL=$(wc -l <"$TMP/jobs" | tr -d ' ')
echo "probing $TOTAL URLs with $JOBS parallel requests ..." >&2

# --- probe in parallel -----------------------------------------------------------
xargs -P "$JOBS" -L1 "$SELF" --probe <"$TMP/jobs" |
  awk -v t="$TOTAL" '{print; if (++n % 250 == 0) {printf "  %d/%d\n", n, t > "/dev/stderr"}}' \
  >"$TMP/raw"
[ "$(wc -l <"$TMP/raw" | tr -d ' ')" = "$TOTAL" ] || die "probe workers lost results"

# restore job order (parallel output is unordered)
tr ' ' '\t' <"$TMP/jobs" | awk -F'\t' '{print $1 "\t" $2 "\t" $3}' >"$TMP/order"
awk -F'\t' 'NR==FNR {ord[$0] = NR; next} {print ord[$1 "\t" $2 "\t" $3] "\t" $0}' \
  "$TMP/order" "$TMP/raw" | sort -n | cut -f2- >"$TMP/results"

# --- output ------------------------------------------------------------------------------
case $FORMAT in
  tsv) { printf 'swift_syntax\tswift\tplatform\tstatus\n'; cat "$TMP/results"; } ;;
  json) jq -Rn '[inputs | split("\t") |
         {swift_syntax: .[0], swift: .[1], platform: .[2], status: .[3]}]' <"$TMP/results" ;;
  table) awk -F'\t' '
    function sym(s) { return s == "found" ? "#" : (s == "missing" ? "." : "?") }
    { if (!($3 in pi)) { pi[$3] = ++np; pn[np] = $3 }
      key = $1 "\t" $2; if (length($2) > w) w = length($2)
      if (!(key in seen)) { seen[key] = 1; rows[++nr] = key }
      cell[key, pi[$3]] = sym($4) }
    END {
      print "Columns (# found, . missing, ? could not check):"
      for (i = 1; i <= np; i++) printf "  %c = %s\n", 96 + i, pn[i]
      printf "\n%-12s %-*s ", "swift-syntax", w, "Swift"
      for (i = 1; i <= np; i++) printf "%c", 96 + i
      printf "\n"
      for (r = 1; r <= nr; r++) {
        split(rows[r], k, "\t")
        if (k[1] != last && r > 1) printf "\n"
        last = k[1]
        printf "%-12s %-*s ", k[1], w, k[2]
        for (i = 1; i <= np; i++) printf "%s", ((rows[r], i) in cell) ? cell[rows[r], i] : " "
        printf "\n"
      }
    }' "$TMP/results" ;;
esac

# --- exit status -------------------------------------------------------------------------
if grep -q 'error$' "$TMP/results"; then
  echo "some combinations could not be checked" >&2; exit 2
fi
if [ $CHECK = 1 ] && grep -q 'missing$' "$TMP/results"; then
  echo "missing prebuilts:" >&2; grep 'missing$' "$TMP/results" >&2; exit 1
fi
exit 0
