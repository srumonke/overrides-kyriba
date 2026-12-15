#!/usr/bin/env bash
# Evaluates policies/overrides.rego against every Harness override file in the
# repo, wherever Harness decided to put it.
#
# Override files are found by content, not by path: any .yaml/.yml with a
# non-empty top-level `overrides:` block. That matters, because the two
# overrides in this repo live at quite different paths --
#   .harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml
#   .harness/testsruthi_test.yaml
# and the path is chosen in the save dialog, not fixed by Harness. Detection by
# content keeps working wherever the next one lands, and ignores .harness files
# that are services, environments and so on.
#
# Needs only opa, jq and git. opa doubles as the YAML parser.
#
#   ./scripts/check.sh                        # on a branch -> treated as a PR
#   IS_PULL_REQUEST=false ./scripts/check.sh  # pretend it went straight to main
#   ACTOR=srumonke ./scripts/check.sh         # as a member of the platform team
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

BASE_REF="${BASE_REF:-origin/main}"
git rev-parse --verify --quiet "$BASE_REF" >/dev/null || BASE_REF=main

# Who is pushing, and are they on the platform team? The workflow passes
# github.actor. Locally ACTOR is unset, which counts as "not platform" -- the
# restrictive answer, so a local run never reports a change as more permissible
# than CI will.
ACTOR="${ACTOR:-}"
PLATFORM_TEAM_FILE="${PLATFORM_TEAM_FILE:-.github/platform-team}"
actor_is_platform=false
if [ -n "$ACTOR" ] && [ -f "$PLATFORM_TEAM_FILE" ]; then
	if sed -e 's/#.*//' -e 's/[[:space:]]//g' "$PLATFORM_TEAM_FILE" |
		grep -qxF "$ACTOR"; then
		actor_is_platform=true
	fi
fi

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

# Does this file hold a Harness override? The file carries no identifier, so the
# test is a top-level `overrides:` block with something in it. Never call this on
# the empty sentinel -- that is what it is designed to reject.
is_override() { [ "$(y2j "$1" | jq 'keys | length')" != "0" ]; }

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
echo "branch '$branch', pull request: $IS_PULL_REQUEST, actor '${ACTOR:-unset}' platform team: $actor_is_platform"

for path in $candidates; do
	# the two sides of the diff, and whether either of them is an override
	is=0

	head="$empty"
	if [ -f "$path" ]; then
		head="$path"
		is_override "$head" && is=1
	fi

	base="$empty"
	if git cat-file -e "$BASE_REF:$path" 2>/dev/null; then
		base="$tmp/base.yaml"
		git show "$BASE_REF:$path" >"$base"
		is_override "$base" && is=1
	fi

	[ "$is" = 1 ] || continue
	found=$((found + 1))

	jq -nc --argjson base "$(y2j "$base")" --argjson head "$(y2j "$head")" \
		--argjson ispr "$IS_PULL_REQUEST" --argjson isplat "$actor_is_platform" \
		'{base: $base, head: $head,
		  change: {isPullRequest: $ispr, actorIsPlatform: $isplat}}' >"$tmp/input.json"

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
	echo "  no override files in the repo - nothing to check"
	exit 1
fi

[ "$failed" = "0" ] || exit 1
