#!/usr/bin/env bash
# Exercises release retries with a local Git remote and stand-ins for GitHub and Zig.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
export fixture GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=example/angle-zig GITHUB_REF_NAME=main
export PATH="$fixture/bin:$PATH"
mkdir "$fixture/bin"
git init -q --bare -b main "$fixture/origin"
git init -q -b main "$fixture/work"
cd "$fixture/work"
git remote add origin "$fixture/origin"
mkdir scripts
cp "$root"/scripts/{common.sh,release.sh,zon.sh,zon.py} scripts/
cp "$root"/{versions.env,build.zig.zon} .
git add .
git -c user.name=Test -c user.email=test@example.org commit -qm fixture
git push -q origin main
BUILT=$(git rev-parse HEAD)
export BUILT

cat > "$fixture/bin/gh" <<'MOCK'
#!/usr/bin/env bash
set -eu
case "$1 $2" in
    "api graphql")
        [[ -z ${FAIL_LOOKUP:-} ]] || { echo "API unavailable" >&2; exit 1; }
        printf '{"data":{"repository":{"release":%s}}}\n' "$(cat "$fixture/state")"
        ;;
    "release create")
        cat > "$fixture/notes"
        echo '{"isDraft":true}' > "$fixture/state"
        ;;
    "release upload")
        [[ -z ${FAIL_UPLOAD:-} ]] || exit 1
        printf '%s\n' "${@:4}" > "$fixture/upload"
        ;;
    "release edit") echo '{"isDraft":false}' > "$fixture/state" ;;
    *) exit 1 ;;
esac
echo "$1 $2" >> "$fixture/calls"
MOCK
cat > "$fixture/bin/zig" <<'MOCK'
#!/usr/bin/env bash
[[ $1 == fetch ]] || exit 1
git hash-object "$2"
MOCK
chmod +x "$fixture/bin/gh" "$fixture/bin/zig"

version=2.1.42
tag=v$version
for target in macos linux-aarch64 linux-x86_64 windows-aarch64 windows-x86_64; do
    dir=dist/angle-${target%%-*}
    mkdir -p "$dir"
    echo "$version" > "$dir/version.txt"
    echo "$target" > "$dir/angle-$version-$target.tar.xz"
    echo "requirements for $target" > "$dir/angle_${target//-/_}.requires"
done
echo null > "$fixture/state"
remote_git() { git --git-dir="$fixture/origin" "$@"; }
expect_failure() {
    if "$@" > "$fixture/log" 2>&1; then
        echo "Expected failure: $*" >&2
        exit 1
    fi
}
retry_checkout() {
    git fetch -q --tags origin
    git checkout -qf --detach origin/main
}

# Incomplete input and API failures must leave the remote untouched.
archive=dist/angle-linux/angle-$version-linux-aarch64.tar.xz
mv "$archive" "$fixture/saved"
expect_failure scripts/release.sh
grep -Fq "$archive" "$fixture/log"
mv "$fixture/saved" "$archive"
requires=dist/angle-windows/angle_windows_x86_64.requires
mv "$requires" "$fixture/saved"
expect_failure scripts/release.sh
grep -Fq "$requires" "$fixture/log"
mv "$fixture/saved" "$requires"
echo 2.1.41 > dist/angle-linux/version.txt
expect_failure scripts/release.sh
echo "$version" > dist/angle-linux/version.txt
expect_failure env FAIL_LOOKUP=1 scripts/release.sh
grep -Fq 'API unavailable' "$fixture/log"
[[ -z $(remote_git tag) && $(remote_git rev-parse main) == "$BUILT" && ! -e $fixture/calls ]]
echo '{}' > "$fixture/state"
expect_failure scripts/release.sh
grep -Fq 'Invalid release state' "$fixture/log"
[[ -z $(remote_git tag) && $(remote_git rev-parse main) == "$BUILT" ]]
echo null > "$fixture/state"

# Resume an interrupted first publication using the tagged archive hashes.
expect_failure env FAIL_UPLOAD=1 scripts/release.sh
[[ $(remote_git tag) == "$tag" && $(remote_git rev-parse main) == "$BUILT" ]]
[[ $(grep -c '^| `angle_' "$fixture/notes") == 5 ]]
retry_checkout
echo changed >> "$archive"
expect_failure scripts/release.sh
grep -Fq "Archive hashes differ" "$fixture/log"
echo linux-aarch64 > "$archive"
retry_checkout
scripts/release.sh
[[ $(grep -c '\.tar\.xz$' "$fixture/upload") == 5 ]]
[[ $(grep -c 'release create' "$fixture/calls") == 1 ]]
[[ $(grep -c 'release edit' "$fixture/calls") == 1 ]]
remote_git diff --exit-code "$tag" main -- build.zig.zon

# A published release can restore the branch manifest without replacing assets.
remote_git update-ref refs/heads/main "$BUILT"
retry_checkout
echo rebuilt >> "$archive"
scripts/release.sh
remote_git diff --exit-code "$tag" main -- build.zig.zon
[[ $(grep -c 'release upload' "$fixture/calls") == 1 ]]
[[ $(grep -c 'release edit' "$fixture/calls") == 1 ]]

# An uninterrupted release links back to the preceding version.
retry_checkout
for file in dist/*/*.tar.xz; do mv "$file" "${file/$version/2.1.43}"; done
for file in dist/*/version.txt; do echo 2.1.43 > "$file"; done
echo null > "$fixture/state"
scripts/release.sh
grep -Fq "View ANGLE commit log](https://chromium.googlesource.com/angle/angle/+log/" "$fixture/notes"
[[ $(remote_git rev-parse v2.1.43) == "$(remote_git rev-parse main)" ]]
echo "Release checks passed"
