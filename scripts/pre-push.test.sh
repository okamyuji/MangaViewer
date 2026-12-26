#!/bin/sh
# Runs the pre-push hook against a throwaway git repository with a fake bundle command.
set -eu

hook="$(cd "$(dirname "$0")/.." && pwd)/.githooks/pre-push"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
zero=0000000000000000000000000000000000000000

mkdir "$work/bin"
cat >"$work/bin/bundle" <<EOF
#!/bin/sh
echo "\$*" >>"$work/calls"
exit "\$(cat "$work/status")"
EOF
chmod +x "$work/bin/bundle"
PATH="$work/bin:$PATH"

git init -q "$work/repo"
cd "$work/repo"

save() {
    echo "$2" >"$1"
    git add "$1"
    git -c user.name=t -c user.email=t@example.invalid -c commit.gpgSign=false commit -q -m "$2"
}

# check <name> <expected exit> <expected lane runs> <pushed commit> <remote commit> [remote ref]
check() {
    : >"$work/calls"
    actual=0
    echo "refs/heads/x $4 ${6:-refs/heads/x} $5" | sh "$hook" >/dev/null 2>&1 || actual=$?
    [ "$actual" -eq 0 ] || actual=1
    runs=$(grep -c '^exec fastlane ci$' "$work/calls" || true)
    if [ "$actual" != "$2" ] || [ "$runs" != "$3" ]; then
        echo "FAIL $1: exit $actual (want $2), lane runs $runs (want $3)" >&2
        failures=$((failures + 1))
    fi
}

save a.swift base
base=$(git rev-parse HEAD)
git update-ref refs/remotes/origin/main "$base"
save README.md docs
docs=$(git rev-parse HEAD)
save a.swift code
code=$(git rev-parse HEAD)

echo 1 >"$work/status"
check "blocks the push when the lane fails" 1 1 "$code" "$base"
check "runs again after a failure" 1 1 "$code" "$base"
echo 0 >"$work/status"
check "ignores a tag" 0 0 "$code" "$zero" refs/tags/v1.0.0
check "ignores a deleted branch" 0 0 "$zero" "$code"
check "skips a documentation change" 0 0 "$docs" "$base"
echo dirty >a.swift
check "refuses uncommitted changes" 1 0 "$code" "$base"
git checkout -q a.swift
check "runs the lane for a new branch" 0 1 "$code" "$zero"
check "skips content that already passed" 0 0 "$code" "$base"
save a.swift more
check "refuses a commit that is not checked out" 1 0 "$code" "$base"
check "runs the lane for new content" 0 1 "$(git rev-parse HEAD)" "$code"

[ "$failures" -eq 0 ] || exit 1
echo "pre-push: all checks passed"
