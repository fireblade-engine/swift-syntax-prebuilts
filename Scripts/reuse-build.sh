#!/usr/bin/env bash
# Usage: reuse-build.sh <artifact name> <output dir>
# Fetches the newest unexpired workflow artifact of that name built in this repository, so that a prebuilt is
# built once and not again by the next run. Sets the step outputs name and found (true or false).
# Needs GH_TOKEN (actions: read), GITHUB_REPOSITORY, GITHUB_REPOSITORY_ID, GITHUB_OUTPUT; curl, jq, unzip.
# An artifact is only a time saver: verify-prebuilt.sh still checks its signature against certs/root.cer.
set -euo pipefail
name=$1 out=$2
echo "name=$name" >>"$GITHUB_OUTPUT"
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
unzip -q -o "$tmp/artifact.zip" -d "$out"
rm -rf "$tmp"
echo "reused artifact $id ($name):"
find "$out" -type f | sort
echo "found=true" >>"$GITHUB_OUTPUT"
