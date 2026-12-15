#!/usr/bin/env bash
# Exercises policies/overrides_onsave.rego against the payloads Harness actually
# sends on an override save, so the Harness policy can be changed with some
# confidence.
#
# Every payload below is in the shape Harness really uses -- gitConfig plus the
# override content, and nothing else. Three of them are captured verbatim from
# Harness policy evaluations and are named LIVE; the rest are that same shape
# with one thing changed. Nothing here is written from the documentation
# samples: their field paths do not match reality, and an allow list with a
# wrong field path refuses every save.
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

# expect <name> <allow|deny> <<<payload
expect() {
	local name=$1 want=$2
	cat >"$tmp/input.json"

	local denials got
	denials=$(opa eval --v0-compatible -d "$POLICY" -i "$tmp/input.json" \
		-f json 'data.override.deny' | jq -c '.result[0].expressions[0].value // []')

	if [ "$(echo "$denials" | jq 'length')" = "0" ]; then got=allow; else got=deny; fi

	if [ "$got" = "$want" ]; then
		pass=$((pass + 1))
		printf '  ok    %-46s %s\n' "$name" "$got"
	else
		fail=$((fail + 1))
		printf '  FAIL  %-46s want %s, got %s\n' "$name" "$want" "$got"
	fi
	[ "$got" = allow ] || echo "$denials" | jq -r '.[] | "          - " + .'
}

echo "$POLICY"

# ---------------------------------------------------------------------------
# SERVICE SPECIFIC override -- testsruthi_test, service `test` in environment
# testsruthi. Harness writes it to .harness/testsruthi_test.yaml.
# ---------------------------------------------------------------------------

# Captured verbatim from evaluation 68766184: a developer added the variable
# `gdds` and aimed the commit at main. Both rules fired. This is the demo.
expect "LIVE: + a variable, committed to main" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "main",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "b"},
                {"name": "gdds", "required": false, "type": "String", "value": "sds"}]}}
JSON

# The same save with the variable removed and aimed at a branch: allowed. This
# is the freedom a developer is meant to have, and any change to the policy must
# keep it passing.
expect "SERVICE: value change, new branch" allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "anything-at-all"}]}}
JSON

expect "SERVICE: value change, commit to main" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "main",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"}]}}
JSON

expect "SERVICE: + a config file override" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"}],
  "configFiles": [{"configFile": {"identifier": "cf1",
    "spec": {"store": {"type": "Harness", "spec": {"files": ["/abc"]}}}}}]}}
JSON

expect "SERVICE: delete the variable" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": []}}
JSON

expect "SERVICE: retype the variable to Secret" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_test.yaml"},
  "variables": [{"name": "test", "required": false, "type": "Secret", "value": "s"}]}}
JSON

# The file name is the identifier, so moving or renaming the file takes the
# override outside the allow list. Intended: re-pointing an override is a
# platform-team change.
expect "SERVICE: file renamed" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "testsruthi_test-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/testsruthi_valuelogger.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"}]}}
JSON

# ---------------------------------------------------------------------------
# GLOBAL ENVIRONMENT override -- testsruthi. Same payload shape, different
# path: Harness wrote this one under the nested overrides/<env>/ convention.
# The policy does not care which, because it reads the file name.
# ---------------------------------------------------------------------------

# Captured verbatim from evaluation 67791231: a plain value change in the UI.
expect "LIVE: global value change in the UI" allow <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "undefined-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "sruthi"}]}}
JSON

expect "GLOBAL: + a second variable" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "undefined-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "sruthi"},
                {"name": "newvar", "required": false, "type": "String", "value": "x"}]}}
JSON

expect "GLOBAL: + a manifest override" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "undefined-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "sruthi"}],
  "manifests": [{"manifest": {"identifier": "m1", "type": "Values"}}]}}
JSON

expect "GLOBAL: value change, commit to master" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "master",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "sruthi"}]}}
JSON

# A brand new override, for an environment nobody approved.
expect "an override that is not in the allow list" deny <<'JSON'
{"overrideEntity": {
  "gitConfig": {"branch": "prod-patch",
                "connectorRef": "account.github_srumonke",
                "filePath": ".harness/orgs/default/projects/Kyriba/overrides/prod/prod.yaml"},
  "variables": [{"name": "test", "required": false, "type": "String", "value": "x"}]}}
JSON

# ---------------------------------------------------------------------------
# INLINE, captured verbatim from evaluation 68763177 -- an attempt to create
# testsruthi_test inline via the API, with identifier / environmentRef /
# serviceRef / type all supplied in the request body. Harness forwarded none of
# them, and there is no gitConfig either, so nothing identifies the override:
# the policy derives "unknown" and rule 1 refuses the save.
#
# The consequence is bigger than one blocked create -- with Git Experience off,
# this policy denies EVERY inline override save, a plain value change included.
# See README; remote storage is what makes identity, and therefore the allow
# list, expressible at all.
# ---------------------------------------------------------------------------
expect "LIVE INLINE: unidentifiable, denied" deny <<'JSON'
{"overrideEntity": {
  "variables": [{"name": "test", "required": false, "type": "String", "value": "b"}]}}
JSON

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
