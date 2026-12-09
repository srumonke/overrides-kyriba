#!/usr/bin/env bash
# Evaluates policies/overrides.rego against the override file.
# Needs only opa, jq and git. opa doubles as the YAML parser.
#
#   ./scripts/check.sh                        # on a branch -> treated as a PR
#   IS_PULL_REQUEST=false ./scripts/check.sh  # pretend it went straight to main
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

FILE="${FILE:-overrides/testsruthi.yaml}"
BASE_REF="${BASE_REF:-origin/main}"
git rev-parse --verify --quiet "$BASE_REF" >/dev/null || BASE_REF=main

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
empty="$tmp/empty.yaml"
echo "overrides: {}" >"$empty"

# Before Harness has saved the override into the repo there is nothing to guard.
if [ ! -f "$FILE" ] && ! git cat-file -e "$BASE_REF:$FILE" 2>/dev/null; then
	echo "no override file at $FILE yet - nothing to check"
	exit 0
fi

base="$empty"
if git cat-file -e "$BASE_REF:$FILE" 2>/dev/null; then
	base="$tmp/base.yaml"
	git show "$BASE_REF:$FILE" >"$base"
fi
head="$empty"
[ -f "$FILE" ] && head="$FILE"

y2j() { opa eval -d "$1" -f json 'data.overrides' | jq -c '.result[0].expressions[0].value // {}'; }

branch=$(git rev-parse --abbrev-ref HEAD)
if [ -z "${IS_PULL_REQUEST:-}" ]; then
	case "$branch" in main | master) IS_PULL_REQUEST=false ;; *) IS_PULL_REQUEST=true ;; esac
fi

jq -nc --argjson base "$(y2j "$base")" --argjson head "$(y2j "$head")" \
	--argjson ispr "$IS_PULL_REQUEST" \
	'{base: $base, head: $head, change: {isPullRequest: $ispr}}' >"$tmp/input.json"

denials=$(opa eval --v0-compatible -d policies/overrides.rego -i "$tmp/input.json" \
	-f json 'data.overrides.deny' | jq -c '.result[0].expressions[0].value // []')

echo "branch '$branch', pull request: $IS_PULL_REQUEST"
if [ "$(echo "$denials" | jq 'length')" = "0" ]; then
	echo "PASS - allowed"
	exit 0
fi
echo "FAIL - blocked:"
echo "$denials" | jq -r '.[] | "  - " + .'
exit 1
