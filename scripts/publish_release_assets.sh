#!/usr/bin/env bash
# All platform jobs attach their own assets to one tag's Release. Never edit
# an existing title/body or replace assets: a rerun must preserve release notes
# and files already published by another platform job.
set -euo pipefail

if [[ "${GITHUB_EVENT_NAME:-}" != 'push' || "${GITHUB_REF:-}" != refs/tags/v* ]]; then
  echo 'Release uploads are only allowed for a pushed version tag.' >&2
  exit 1
fi
release_name="${GITHUB_REF#refs/tags/}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if command -v python3 >/dev/null 2>&1; then
  python3 "$script_dir/verify_release_tag.py" "$release_name"
else
  python "$script_dir/verify_release_tag.py" "$release_name"
fi
if [[ "$#" -eq 0 ]]; then
  echo 'No release assets specified.' >&2
  exit 1
fi
for asset in "$@"; do
  if [[ ! -s "$asset" ]]; then
    echo "Missing or empty release asset: $asset" >&2
    exit 1
  fi
done

if ! gh release view "$release_name" >/dev/null 2>&1; then
  notes_file="$(mktemp)"
  trap 'rm -f "$notes_file"' EXIT
  release_notes="$script_dir/../docs/releases/$release_name.md"
  if [[ -s "$release_notes" ]]; then
    cat "$release_notes" > "$notes_file"
  else
    git for-each-ref "refs/tags/$release_name" --format='%(contents)' > "$notes_file"
  fi
  if [[ ! -s "$notes_file" ]]; then
    git log --format=%s -n 1 > "$notes_file"
  fi
  options=(--verify-tag --title "$release_name" --notes-file "$notes_file")
  if [[ "$release_name" == *-* ]]; then
    options+=(--prerelease)
  fi
  # Another platform may create the Release after our initial view request.
  if ! gh release create "$release_name" "${options[@]}"; then
    found=false
    for delay in 1 2 4; do
      sleep "$delay"
      if gh release view "$release_name" >/dev/null 2>&1; then
        found=true
        break
      fi
    done
    if [[ "$found" != true ]]; then
      echo "Cannot create or find Release: $release_name" >&2
      exit 1
    fi
  fi
fi

asset_exists() {
  local name
  name="$(basename -- "$1")"
  gh release view "$release_name" --json assets --jq '.assets[].name' | grep -Fxq -- "$name"
}

for asset in "$@"; do
  if asset_exists "$asset"; then
    echo "Release asset already exists, skipping: $(basename -- "$asset")"
    continue
  fi
  if gh release upload "$release_name" "$asset"; then
    continue
  fi
  # Handle a concurrent run uploading the same file between view and upload.
  if asset_exists "$asset"; then
    echo "Release asset appeared during upload, skipping: $(basename -- "$asset")"
    continue
  fi
  echo "Failed to upload release asset: $asset" >&2
  exit 1
done
