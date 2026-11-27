#!/usr/bin/env bash
set -euo pipefail

die() { echo "release: $*" >&2; exit 1; }

cd "$(dirname "$0")/.."
source versions.env
git diff --quiet "$BUILT" HEAD -- . ':(exclude)*.md' ':(exclude)build.zig.zon' ||
    die "$GITHUB_REF_NAME has changed since the tested commit"

version=$(<dist/angle-macos/version.txt)
[[ $version =~ ^2\.1\.[0-9]+$ ]] || die "Invalid ANGLE version: $version"
archives=()
rows=""
for target in linux-aarch64 linux-x86_64 macos windows-aarch64 windows-x86_64; do
    dir=dist/angle-${target%%-*}
    [[ $(<"$dir/version.txt") == "$version" ]] || die "Expected $version in $dir/version.txt"
    archive="$dir/angle-$version-$target.tar.xz"
    package=angle_${target//-/_}
    requires="$dir/$package.requires"
    [[ -f $archive && -s $archive ]] || die "Missing or empty archive: $archive"
    [[ -f $requires ]] || die "Missing requirements: $requires"
    requirement=$(<"$requires")
    [[ $requirement =~ [^[:space:]] ]] || die "Empty requirements: $requires"
    archives+=("$archive")
    case "$target" in
        linux-*)   platform="Linux, ${target#linux-} | Vulkan" ;;
        macos)     platform="macOS, aarch64 and x86_64 | Metal" ;;
        windows-*) platform="Windows, ${target#windows-} | Direct3D 11" ;;
    esac
    rows+="| \`$package\` | $platform | $requirement |"$'\n'
done

tag=v$version
repo=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY
previous=$(sed -n 's/^    \.version = "\([^"]*\)",$/v\1/p' build.zig.zon)
# shellcheck disable=SC2016 # GitHub binds the GraphQL variables.
query='query($owner: String!, $name: String!, $tag: String!) {
    repository(owner: $owner, name: $name) { release(tagName: $tag) { isDraft } }
}'
state=$(gh api graphql -f query="$query" -f owner="${GITHUB_REPOSITORY%/*}" -f name="${GITHUB_REPOSITORY#*/}" -f tag="$tag" |
    jq -r '.data.repository | objects | select(has("release")) | .release |
        if . == null then "missing" elif .isDraft == true then "draft" elif .isDraft == false then "published" else error("Invalid release state") end')

tagged=$(git tag --list "$tag")
case "$state" in
    published)
        [[ -n $tagged ]] || die "Published release $tag has no local tag"
        git checkout "$tag" -- build.zig.zon
        ;;
    missing|draft)
        scripts/zon.sh build.zig.zon "$repo/releases/download/$tag/" "${archives[@]}"
        if [[ -n $tagged ]]; then
            git diff --quiet "$tag" -- build.zig.zon || die "Archive hashes differ from $tag. Retry with the original tested artifacts."
        fi
        ;;
    *) die "Invalid release lookup for $tag" ;;
esac

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add build.zig.zon
git diff --cached --quiet || git commit --quiet -m "ANGLE $version"
if [[ -z $tagged ]]; then
    git push origin "HEAD:refs/tags/$tag"
fi

if [[ $state == missing ]]; then
    changes=""
    if [[ $previous != "$tag" ]] && git show-ref --verify --quiet "refs/tags/$previous"; then
        previous_commit=$(git show "$previous:versions.env" | sed -n 's/^ANGLE_COMMIT=//p')
        changes=$'\n\n'"<details>"$'\n'"<summary>Changes since $previous</summary>"$'\n\n'"[View ANGLE commit log](https://chromium.googlesource.com/angle/angle/+log/$previous_commit..$ANGLE_COMMIT)"$'\n\n'"</details>"
    fi
    gh release create "$tag" --draft --verify-tag --title "ANGLE $version · Chrome ${CHROME_VERSION%%.*}" --notes-file - <<EOF
Chrome $CHROME_VERSION (stable for Mac) ships ANGLE [${ANGLE_COMMIT:0:12}](https://chromium.googlesource.com/angle/angle/+/$ANGLE_COMMIT) on $ANGLE_BRANCH

| Package | Platform | Backend | System requirements |
|---|---|---|---|
$rows
Pin this release with \`zig fetch --save=angle git+$repo#$tag\`. See the [integration example]($repo/blob/$tag/README.md#use-in-a-zig-project).$changes
EOF
fi
if [[ $state != published ]]; then
    gh release upload "$tag" "${archives[@]}" --clobber
    gh release edit "$tag" --draft=false
fi
# Publish the archives before the branch points to them.
git push origin "HEAD:refs/heads/$GITHUB_REF_NAME"
