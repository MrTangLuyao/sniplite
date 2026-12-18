#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

tag="${1:?Usage: bash scripts/release.sh vVERSION ASSET_DIRECTORY}"
assets="${2:?Usage: bash scripts/release.sh vVERSION ASSET_DIRECTORY}"
repo="${RELEASE_REPO:-${GITHUB_REPOSITORY:-MrTangLuyao/sniplite}}"
version=$(sed -n 's/^pub const version = "\([0-9.]*\)";.*/\1/p' src/core/config.zig)
if [ "$tag" != "v$version" ]; then
    echo "Release tag must match src/core/config.zig: v$version" >&2
    exit 1
fi
command -v gh >/dev/null
test -f docs/RELEASE.md
for name in sniplite.exe sniplite-macOS-arm64.dmg sniplite-macOS-x86_64.dmg; do
    test -s "$assets/$name"
done
commit=$(git rev-parse HEAD)
remote_commit=$(gh api "repos/$repo/commits/$tag" --jq .sha)
if [ "$remote_commit" != "$commit" ]; then
    echo "Remote tag does not point to the checked-out commit." >&2
    exit 1
fi
if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
    echo "Release already exists; refusing to replace its assets." >&2
    exit 1
fi
(
    cd "$assets"
    if command -v sha256sum >/dev/null; then
        sha256sum sniplite.exe sniplite-macOS-arm64.dmg sniplite-macOS-x86_64.dmg > SHA256SUMS
    else
        shasum -a 256 sniplite.exe sniplite-macOS-arm64.dmg sniplite-macOS-x86_64.dmg > SHA256SUMS
    fi
)
# Keep incomplete uploads hidden until all assets have reached GitHub.
gh release create "$tag" --repo "$repo" --verify-tag --draft \
    --title "sniplite $version - macOS 15+ and Windows" --notes-file docs/RELEASE.md \
    "$assets/sniplite.exe" "$assets/sniplite-macOS-arm64.dmg" \
    "$assets/sniplite-macOS-x86_64.dmg" "$assets/SHA256SUMS"
if [ "${PUBLISH_RELEASE:-0}" = 1 ]; then
    gh release edit "$tag" --repo "$repo" --draft=false --latest
fi
