#!/usr/bin/env bash
# Evaluates policies/overrides.rego against every Harness override file in the
# repo, wherever Harness decided to put it.
#
# Override files are found by content, not by path: any .yaml/.yml whose
# top-level `overrides:` block has an identifier. So it does not matter whether
# Harness writes to overrides/testsruthi.yaml or
# .harness/orgs/default/projects/Kyriba/overrides/testsruthi.yaml.
#
# Needs only opa, jq and git. opa doubles as the YAML parser.
#
#   ./scripts/check.sh                        # on a branch -> treated as a PR
#   IS_PULL_REQUEST=false ./scripts/check.sh  # pretend it went straight to main
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

BASE_REF="${BASE_REF:-origin/main}"
git rev-parse --verify --quiet "$BASE_REF" >/dev/null || BASE_REF=main

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
empty="$tmp/empty.yaml"
echo "overrides: {}" >"$empty"

branch=$(git rev-parse --abbrev-ref HEAD)
if [ -z "${IS_PULL_REQUEST:-}" ]; then
	case "$branch" in main | master) IS_PULL_REQUEST=false ;; *) IS_PULL_REQUEST=true ;; esac
fi

# YAML -> JSON of the top-level `overrides:` block
y2j() {
	opa eval -d "$1" -f json 'data.overrides' 2>/dev/null |
		jq -c '.result[0].expressions[0].value // {}' 2>/dev/null || echo '{}'
}

# does this file hold a Harness override?
is_override() { [ "$(y2j "$1" | jq -r '.identifier // "null"')" != "null" ]; }

# every yaml that exists now (tracked or not) or existed on the base branch
candidates=$(
	{
		git ls-files '*.yaml' '*.yml'
		git ls-files --others --exclude-standard '*.yaml' '*.yml'
		git ls-tree -r --name-only "$BASE_REF" 2>/dev/null | grep -E '\.ya?ml$' || true
	} | sort -u
)

found=0
failed=0
echo "branch '$branch', pull request: $IS_PULL_REQUEST"

for path in $candidates; do
	head="$empty"
	[ -f "$path" ] && head="$path"

	base="$empty"
	if git cat-file -e "$BASE_REF:$path" 2>/dev/null; then
		base="$tmp/base.yaml"
		git show "$BASE_REF:$path" >"$base"
	fi

	is_override "$head" || is_override "$base" || continue
	found=$((found + 1))

	jq -nc --argjson base "$(y2j "$base")" --argjson head "$(y2j "$head")" \
		--argjson ispr "$IS_PULL_REQUEST" \
		'{base: $base, head: $head, change: {isPullRequest: $ispr}}' >"$tmp/input.json"

	denials=$(opa eval --v0-compatible -d policies/overrides.rego -i "$tmp/input.json" \
		-f json 'data.overrides.deny' | jq -c '.result[0].expressions[0].value // []')

	if [ "$(echo "$denials" | jq 'length')" = "0" ]; then
		echo "  PASS  $path"
	else
		failed=1
		echo "  FAIL  $path"
		echo "$denials" | jq -r '.[] | "          - " + .'
	fi
done

if [ "$found" = "0" ]; then
	echo "  no override files in the repo yet - nothing to check"
	exit 0
fi

[ "$failed" = "0" ] || exit 1
