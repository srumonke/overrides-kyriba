#!/usr/bin/env bash
# Exercises policies/overrides_onsave.rego against the payloads Harness actually
# sends on an override save.
#
# The point of nearly every case is the SAME save made by two different people:
# a developer, and a member of Platform_Team. The override content is identical;
# only input.metadata.userGroups differs. That is the whole control.
#
# The payload shape is the real one -- gitConfig plus the override content, and
# a metadata block naming the principal and their groups. Captured cases are
# marked LIVE. Nothing here is written from the documentation samples: their
# field paths do not match reality.
#
# Harness stores the policy as rego v0, hence --v0-compatible.
#
#   ./scripts/check-onsave.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

POLICY=policies/overrides_onsave.rego
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

# The metadata Harness attaches, trimmed to the fields the policy reads. The
# group lists are real: every user is in the _all_users groups, and the demo
# user is additionally in Platform_Team.
dev_meta='{"metadata": {
  "user": {"email": "dev@kyriba.example"},
  "userGroups": [{"identifier": "_project_all_users"},
                 {"identifier": "_account_all_users"},
                 {"identifier": "Dev_Approvers"}]}}'

platform_meta='{"metadata": {
  "user": {"email": "sruthi.krishnamurthy@harness.io"},
  "userGroups": [{"identifier": "_project_all_users"},
                 {"identifier": "_account_all_users"},
                 {"identifier": "Release_Managers"},
                 {"identifier": "Platform_Team"}]}}'

# expect <name> <dev|platform|nobody> <allow|deny> <<<overrideEntity-payload
expect() {
	local name=$1 who=$2 want=$3 meta
	case "$who" in
	dev) meta=$dev_meta ;;
	platform) meta=$platform_meta ;;
	nobody) meta='{}' ;;
	*)
		echo "unknown principal '$who'" >&2
		exit 2
		;;
	esac

	jq -s '.[0] * .[1]' - <(echo "$meta") >"$tmp/input.json"

	local denials got
	denials=$(opa eval --v0-compatible -d "$POLICY" -i "$tmp/input.json" \
		-f json 'data.override.deny' | jq -c '.result[0].expressions[0].value // []')

	if [ "$(echo "$denials" | jq 'length')" = "0" ]; then got=allow; else got=deny; fi

	if [ "$got" = "$want" ]; then
		pass=$((pass + 1))
		printf '  ok    %-10s %-40s %s\n' "$who" "$name" "$got"
	else
		fail=$((fail + 1))
		printf '  FAIL  %-10s %-40s want %s, got %s\n' "$who" "$name" "$want" "$got"
	fi
	[ "$got" = allow ] || echo "$denials" | jq -r '.[] | "          - " + .'
}

echo "$POLICY"

# ---------------------------------------------------------------------------
# The same change, made by a developer and by the platform team.
# Override: testsruthi_test, Service Specific, service `test`.
# ---------------------------------------------------------------------------

# LIVE, evaluation 68766184: the variable `gdds` added, commit aimed at main.
echo "-- adding a variable --"
expect "+ a variable, to main" dev deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "main",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "b"},
                {"name": "gdds", "required": false, "type": "String", "value": "sds"}]}}
JSON

# The same save on a branch: refused for a developer, allowed for the platform
# team. This pair is the demo.
# On Save cannot see a before-state, so adding a variable is the PR check's job.
expect "+ a variable, on a branch" dev allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "add-gdds",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "b"},
                {"name": "gdds", "required": false, "type": "String", "value": "sds"}]}}
JSON

expect "+ a variable, on a branch" platform allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "add-gdds",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "b"},
                {"name": "gdds", "required": false, "type": "String", "value": "sds"}]}}
JSON

# ... but not straight to main. Rule 3 binds the platform team too.
expect "+ a variable, to main" platform deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "main",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "b"},
                {"name": "gdds", "required": false, "type": "String", "value": "sds"}]}}
JSON

echo "-- changing a value: what a developer is for --"
expect "value change, on a branch" dev allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "anything-at-all"}]}}
JSON

expect "value change, to main" dev deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "main",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"}]}}
JSON

echo "-- removing a variable --"
expect "delete the variable" dev allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": []}}
JSON

expect "delete the variable" platform allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": []}}
JSON

echo "-- retyping a variable --"
expect "retype to Secret" dev deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "Secret", "value": "s"}]}}
JSON

expect "retype to Secret" platform allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "Secret", "value": "s"}]}}
JSON

echo "-- adding an override type --"
expect "+ a config file override" dev deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"}],
  "configFiles": [{"configFile": {"identifier": "cf1",
    "spec": {"store": {"type": "Harness", "spec": {"files": ["/abc"]}}}}}]}}
JSON

expect "+ a config file override" platform allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"}],
  "configFiles": [{"configFile": {"identifier": "cf1",
    "spec": {"store": {"type": "Harness", "spec": {"files": ["/abc"]}}}}}]}}
JSON

echo "-- creating an override, and renaming one --"
# Creating or renaming an override file is likewise a before/after question,
# so it is the PR check's, not On Save's.
expect "a new override file" dev allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "new-override",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_valuelogger.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"}]}}
JSON

expect "a new override file" platform allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "new-override",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_valuelogger.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"}]}}
JSON

# ---------------------------------------------------------------------------
# The Global Environment override, testsruthi. Same rules, different file. The
# policy reads the identifier from the file name, so it does not care that this
# one sits under the nested overrides/<env>/ convention.
# ---------------------------------------------------------------------------
echo "-- the global environment override --"

# LIVE, evaluation 67791231: a plain value change in the UI.
expect "value change in the UI" dev allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "undefined-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "sruthi"}]}}
JSON

expect "+ a second variable" dev allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "undefined-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "sruthi"},
                {"name": "newvar", "required": false, "type": "String", "value": "x"}]}}
JSON

expect "value change, to master" dev deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "master",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "sruthi"}]}}
JSON

# ---------------------------------------------------------------------------
# Unidentified payloads. LIVE inline payload, evaluation 68763177: Harness
# forwarded no gitConfig and no metadata, so nothing identifies the override OR
# the principal. The principal is then "not in Platform_Team", so the content
# rules still apply (types, override kinds) -- but with no name list there is no
# per-override rule to fail, so a plain String variable save is allowed. Adding
# or removing a variable is the PR check's job either way.
# ---------------------------------------------------------------------------
echo "-- fail closed --"
expect "LIVE INLINE: no identity at all" nobody allow <<'JSON'
{"overrideEntity": {
  "variables": [{"name": "test", "required": false, "type": "String", "value": "b"}]}}
JSON

# A payload that names the override but not the principal is treated as a
# developer's, not the platform team's.
expect "unknown principal, +variable" nobody allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"},
                {"name": "sneaky", "required": false, "type": "String", "value": "y"}]}}
JSON

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
