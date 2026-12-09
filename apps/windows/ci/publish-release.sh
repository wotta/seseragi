#!/usr/bin/env bash
# Attaches files to the GitHub release for a tag, creating the release when it doesn't exist yet.
#   GITHUB_TOKEN=… ci/publish-release.sh v0.4.0 dist/Seseragi-Setup-0.4.0.exe dist/Seseragi-0.4.0-windows-x64.zip
# The token needs Contents: read and write on wotta/seseragi. A file that's already on the release is
# replaced, so a rebuilt tag ends up with the new files.
#
# A new release is created as a draft: try the setup program, then publish it on GitHub. An existing
# release for the tag is used as it is, draft or published.
set -euo pipefail
repository="${GITHUB_REPOSITORY:-wotta/seseragi}"
tag="$1"; shift
: "${GITHUB_TOKEN:?Set GITHUB_TOKEN}"
api() { curl -fsS -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" "$@"; }

# Looked up in the list rather than by tag: GitHub's by-tag lookup doesn't return drafts.
release=$(api "https://api.github.com/repos/$repository/releases?per_page=100" | jq --arg tag "$tag" '[.[] | select(.tag_name == $tag)][0] // empty')
if [[ -z "$release" ]]; then
    body=$(jq -n --arg tag "$tag" '{tag_name: $tag, name: ("Seseragi " + $tag), generate_release_notes: true, draft: true}')
    release=$(api -X POST "https://api.github.com/repos/$repository/releases" -d "$body")
    echo "Created a draft release for $tag: publish it on GitHub once the setup program checks out"
fi
id=$(jq -r .id <<<"$release")

for file in "$@"; do
    name=$(basename "$file")
    existing=$(jq -r --arg name "$name" '.assets[] | select(.name == $name) | .id' <<<"$release")
    [[ -n "$existing" ]] && api -X DELETE "https://api.github.com/repos/$repository/releases/assets/$existing"
    api -X POST -H "Content-Type: application/octet-stream" --data-binary "@$file" \
        "https://uploads.github.com/repos/$repository/releases/$id/assets?name=$name" >/dev/null
    echo "Uploaded $name"
done
