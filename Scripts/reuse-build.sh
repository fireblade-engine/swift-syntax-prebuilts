#!/usr/bin/env bash
# Usage: reuse-build.sh <artifact name> <output dir> <swift-syntax version> <manifest file> <archive file>
# Makes sure a prebuilt is built once. In this order:
#   1. Already released (tag <manifest name without .json>/swift-syntax/<version>): takes the published files.
#      Releases are immutable.
#   2. A workflow artifact of that name from an earlier run of this repository: takes the newest.
#   3. Neither: the caller builds.
# <output dir> receives <version>/<files>. Sets the step outputs name and found (true or false).
# Needs GH_TOKEN (actions: read), GITHUB_REPOSITORY, GITHUB_REPOSITORY_ID, GITHUB_OUTPUT; curl, jq, python3 (or python).
# An artifact is only a time saver: verify-prebuilt.sh still checks its signature against certs/root.cer.
set -euo pipefail
name=$1 out=$2 version=$3 manifest=$4 archive=$5
echo "name=$name" >>"$GITHUB_OUTPUT"

release="https://github.com/$GITHUB_REPOSITORY/releases/download/${manifest%.json}/swift-syntax/$version"
mkdir -p "$out/$version"
if curl -sfL -o "$out/$version/$manifest" "$release/$manifest" \
    && curl -sfL -o "$out/$version/$archive" "$release/$archive"; then
  echo "already published: $release/$manifest"
  echo "found=true" >>"$GITHUB_OUTPUT"
  exit 0
fi
rm -f "$out/$version/$manifest" "$out/$version/$archive"
api="https://api.github.com/repos/$GITHUB_REPOSITORY/actions/artifacts"
auth=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json")
# Artifacts from forks are ignored: only runs of this repository hold the signing key.
id=$(curl -sSfL "${auth[@]}" "$api?name=$name&per_page=100" | jq -r --argjson repo "$GITHUB_REPOSITORY_ID" '
  [.artifacts[] | select(.expired | not) | select(.workflow_run.head_repository_id == $repo)]
  | sort_by(.created_at) | last | .id // empty' | tr -d '\r')
if [ -z "$id" ]; then
  echo "no earlier build named $name"
  echo "found=false" >>"$GITHUB_OUTPUT"
  exit 0
fi
tmp=$(mktemp -d)
curl -sSfL "${auth[@]}" -o "$tmp/artifact.zip" "$api/$id/zip"
mkdir -p "$out"
# Python, as in build-prebuilt.sh: Git Bash on the Windows runners has no unzip.
python=$(command -v python3 || command -v python)
"$python" -I -m zipfile -e "$tmp/artifact.zip" "$out"
rm -rf "$tmp"
echo "reused artifact $id ($name):"
find "$out" -type f | sort
echo "found=true" >>"$GITHUB_OUTPUT"
