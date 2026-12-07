#!/bin/sh
# Runs the same lint checks as the CI lint lane with pinned tool versions.
# Homebrew installs whatever version is current, so CI and a local machine drifted apart and a file that
# passed locally failed in CI; both now download the same release and check its SHA-256.
set -eu

SWIFTFORMAT_VERSION=0.64.7
SWIFTFORMAT_SHA256=e82e224325cbd3403fc7b68caf6c917926dc106de3af875fca4b87e3c4634038
SWIFTLINT_VERSION=0.65.1
SWIFTLINT_SHA256=c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0

root="$(cd "$(dirname "$0")/.." && pwd)"
cache="${LINT_TOOLS_DIR:-$HOME/Library/Caches/MangaViewer-lint-tools}"
mkdir -p "$cache"
cache="$(cd "$cache" && pwd)"

# fetch <name> <version> <url> <sha256>: prints the path of the pinned binary, downloading it once.
fetch() {
    dir="$cache/$1-$2"
    if [ ! -x "$dir/$1" ]; then
        mkdir -p "$dir"
        zip="$dir/download.zip"
        curl -fsSL -o "$zip" "$3"
        echo "$4  $zip" | shasum -a 256 -c - >/dev/null || {
            echo "SHA-256 mismatch for $1 $2 ($3)" >&2
            exit 1
        }
        unzip -oq "$zip" -d "$dir"
        rm -f "$zip"
        chmod +x "$dir/$1"
    fi
    echo "$dir/$1"
}

swiftformat="$(fetch swiftformat "$SWIFTFORMAT_VERSION" \
    "https://github.com/nicklockwood/SwiftFormat/releases/download/$SWIFTFORMAT_VERSION/swiftformat.zip" \
    "$SWIFTFORMAT_SHA256")"
swiftlint="$(fetch swiftlint "$SWIFTLINT_VERSION" \
    "https://github.com/realm/SwiftLint/releases/download/$SWIFTLINT_VERSION/portable_swiftlint.zip" \
    "$SWIFTLINT_SHA256")"

cd "$root"
case "${1:-}" in
    --fix)
        "$swiftformat" .
        "$swiftlint" lint --fix --quiet
        ;;
    "")
        "$swiftlint" lint --quiet
        "$swiftformat" --lint .
        sh scripts/stamp-version.test.sh
        ;;
    *)
        echo "usage: sh scripts/lint.sh [--fix]" >&2
        exit 2
        ;;
esac
