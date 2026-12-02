#!/usr/bin/env bash
#
# Publish the artifacts produced by one matrix job to the GitHub release.
# Safe to run concurrently from several jobs: the first job creates the
# release, later jobs add their assets to it.

set -euo pipefail

: "${GH_TOKEN:?GH_TOKEN is required}"
: "${GH_REPO:?GH_REPO is required}"
: "${TAG:?TAG is required}"
: "${NIGHTLY:?NIGHTLY is required}"
: "${SHA:?SHA is required}"
: "${RUN_URL:?RUN_URL is required}"

if [ "$#" -eq 0 ]; then
  echo "No release assets were given" >&2
  exit 1
fi

notes_file=$(mktemp)
trap 'rm -f "$notes_file"' EXIT

if [ "$NIGHTLY" = "true" ]; then
  title="Nightly $(date -u +%Y-%m-%d)"
  {
    echo "Automated nightly build of master at \`$SHA\`."
    echo
    echo "These builds are unsupported. Use them for testing only."
    echo
    echo "Artifacts are uploaded as each platform finishes."
  } > "$notes_file"
else
  title="Ardour $TAG"
  {
    echo "Release build of tag \`$TAG\` at \`$SHA\`."
    echo
    echo "Built automatically by GitHub Actions. These builds are unsupported."
    echo
    echo "Artifacts are uploaded as each platform finishes."
  } > "$notes_file"
fi

{
  echo
  echo "Workflow run: $RUN_URL"
  echo
  echo "Platforms: Linux x86_64/arm64, macOS arm64, Windows x86_64."
} >> "$notes_file"

# Keep one rolling nightly tag, moved to the current commit.
if [ "$NIGHTLY" = "true" ]; then
  gh api "repos/$GH_REPO/git/refs/tags/$TAG" -X PATCH \
    -f sha="$SHA" -F force=true >/dev/null 2>&1 || \
  gh api "repos/$GH_REPO/git/refs" -X POST \
    -f ref="refs/tags/$TAG" -f sha="$SHA" >/dev/null 2>&1 || true
fi

# Several matrix jobs finish at different times. Only one needs to create the
# release; the others wait for it and then add their own assets.
created=false
remaining=10
while [ "$remaining" -gt 0 ]; do
  if gh release view "$TAG" >/dev/null 2>&1; then
    break
  fi

  if [ "$created" = false ]; then
    if [ "$NIGHTLY" = "true" ]; then
      gh release create "$TAG" --verify-tag --title "$title" \
        --notes-file "$notes_file" --prerelease >/dev/null 2>&1 || true
    else
      gh release create "$TAG" --verify-tag --title "$title" \
        --notes-file "$notes_file" >/dev/null 2>&1 || true
    fi
    created=true
  fi

  remaining=$((remaining - 1))
  sleep 2
done

if ! gh release view "$TAG" >/dev/null 2>&1; then
  echo "Release $TAG could not be created" >&2
  exit 1
fi

if [ "$NIGHTLY" = "true" ]; then
  gh release edit "$TAG" --title "$title" --notes-file "$notes_file" \
    --target "$SHA" --prerelease
else
  gh release edit "$TAG" --title "$title" --notes-file "$notes_file"
fi

gh release upload "$TAG" "$@" --clobber
