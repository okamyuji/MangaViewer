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
echo "git=\${GIT_DIR-}\${GIT_INDEX_FILE-}\${GIT_WORK_TREE-}" >"$work/inherited"
exit "\$(cat "$work/status")"
EOF
chmod +x "$work/bin/bundle"
PATH="$work/bin:$PATH"

git init -q "$work/repo"
cd "$work/repo"

save() {
    mkdir -p "$(dirname "$1")"
    echo "$2" >"$1"
    git add "$1"
    git -c user.name=t -c user.email=t@example.invalid -c commit.gpgSign=false commit -q -m "$2"
}

# check <name> <expected exit> <expected lane runs> <pushed commit> <remote commit> [remote ref] [second line]
check() {
    : >"$work/calls"
    actual=0
    printf 'refs/heads/x %s %s %s\n%s' "$4" "${6:-refs/heads/x}" "$5" "${7:-}" | sh "$hook" >/dev/null 2>&1 || actual=$?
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
save docs/plan.txt docs
save .github/workflows/ci.yml docs
save .coderabbit.yaml docs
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
verified="$(git rev-parse --git-path fastlane-ci-verified)"
rm "$verified"
check "compares with main when the remote commit is unknown" 0 1 "$code" 1111111111111111111111111111111111111111
rm "$verified"
check "reads the refs after a deleted branch" 0 1 "$zero" "$base" refs/heads/old "refs/heads/x $code refs/heads/x $base
"
rm "$verified"
check "reads the refs after a documentation change" 0 1 "$docs" "$base" refs/heads/docs "refs/heads/x $code refs/heads/x $base
"
rm "$verified"
export GIT_DIR="$work/repo/.git" GIT_WORK_TREE="$work/repo" GIT_INDEX_FILE="$work/repo/.git/index"
check "runs with the variables git sets for hooks" 0 1 "$code" "$base" refs/heads/x "refs/heads/old $zero refs/heads/old $base
"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
if [ "$(cat "$work/inherited")" != "git=" ]; then
    echo "FAIL the lane inherited: $(cat "$work/inherited")" >&2
    failures=$((failures + 1))
fi
save a.swift more
check "refuses a commit that is not checked out" 1 0 "$code" "$base"
check "runs the lane for new content" 0 1 "$(git rev-parse HEAD)" "$code"

[ "$failures" -eq 0 ] || exit 1
echo "pre-push: all checks passed"
