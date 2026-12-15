# ---------------------------------------------------------------------------
# Kyriba -- Overrides: only the VALUE of an existing override may change, and
# never directly on a protected branch.
#
# This is the copy of record for the Harness policy
#   project Kyriba -> Policies -> "Overrides - value changes only, via PR (On Save)"
#   policy set      -> entity type Override, event On Save, severity Error
# Keep the two in step. Harness stores it as a v0 policy, so evaluate it with
# `opa eval --v0-compatible`; scripts/check-onsave.sh does that for you.
#
# Every case in that script is a payload captured from a real Harness
# evaluation. Do NOT write rules from the documentation samples -- their field
# paths do not match what Harness sends, and because these rules are an allow
# list, a wrong field path refuses every save including a legitimate value
# change.
#
# THE WHOLE PAYLOAD, captured from evaluation 68766184 (a Service Specific
# override saved from the UI):
#
#   { "overrideEntity": {
#       "gitConfig": { "branch": "main",
#                      "connectorRef": "account.github_srumonke",
#                      "filePath": ".harness/testsruthi_test.yaml" },
#       "variables": [ { "name": "test", "required": false,
#                        "type": "String", "value": "b" } ] } }
#
# That is all of it. There is no identifier, no type, no environmentRef, no
# serviceRef and no spec wrapper -- for either kind of override. The override is
# identified by its git file path and by nothing else.
#
# An On Save payload carries only the override as proposed -- there is no
# "before" state to diff against. So the rules are an ALLOW LIST: the override
# must be a known one, may contain nothing but the variables named in
# approved_variables, and their values are free. Adding an entry here is the
# platform team's change, not a developer's.
# ---------------------------------------------------------------------------

package override

# The only override types a developer may save. Anything else -- manifests,
# configFiles, applicationSettings, connectionStrings, a type Harness adds
# later -- is denied, because it is not in here.
approved_override_types = {"variables"}

# The only variables that may appear, per override. The key is the override's
# identifier, which is also the name of the file Harness writes:
#
#   testsruthi       Global Environment override on environment testsruthi
#                    .harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml
#   testsruthi_test  Service Specific override, service `test` in that
#                    environment. Harness auto-generates a service override's
#                    identifier as <environmentRef>_<serviceRef>.
#                    .harness/testsruthi_test.yaml
approved_variables = {
	"testsruthi": {"test"},
	"testsruthi_test": {"test"},
}

# Branches an override change may never be committed to directly. The save
# dialog offers "Commit to an existing branch: main"; rule 6 refuses it.
protected_branches = {"main", "master"}

# The payload mixes the override's content in with gitConfig, so gitConfig has
# to be excluded by name or rule 2 would read it as a new override type.
metadata_keys = {"gitConfig"}

content = input.overrideEntity

# Which override is this? Only gitConfig.filePath says. Harness names the file
# after the override's identifier -- that holds for both kinds, whether the file
# sits under the nested overrides/<env>/ convention or flat in .harness/ -- so
# the file name is the identifier.
#
# Renaming or moving the file is therefore itself a denied change: the new name
# is not in approved_variables and rule 1 refuses it. That is the intended
# behaviour, not a gap. An inline override has no gitConfig at all, so it
# resolves to "unknown" and is refused for the same reason -- see README.
identifier = id {
	parts := split(input.overrideEntity.gitConfig.filePath, "/")
	id := strip_yaml(parts[count(parts) - 1])
}

identifier = "unknown" {
	not input.overrideEntity.gitConfig.filePath
}

strip_yaml(name) = trim_suffix(trim_suffix(name, ".yaml"), ".yml")

# RULE 1 -- the override itself must be one of the approved ones. A developer
# may change what an existing override says, not bring a new one into being.
deny[msg] {
	not approved_variables[identifier]
	msg := sprintf("[no-new-override] Override '%v' is not in the approved list %v. Creating an override is a platform-team change; you may only change the value of one that already exists.", [identifier, object.keys(approved_variables)])
}

# RULE 2 -- no new override type.
deny[msg] {
	content[kind]
	not metadata_keys[kind]
	not approved_override_types[kind]
	msg := sprintf("[no-new-override-type] Override '%v' adds the override type '%v'. Only %v is approved, and only the value of an existing override may be changed. Introducing a new override type is a platform-team change.", [identifier, kind, approved_override_types])
}

# RULE 3 -- no new variable inside the approved type. Guarded on `approved` so
# that an unapproved override is reported once, by rule 1, and so that the
# message below never interpolates an undefined lookup -- that would make this
# whole rule undefined and let the save through.
deny[msg] {
	approved := approved_variables[identifier]
	name := content.variables[_].name
	not approved[name]
	msg := sprintf("[no-new-override-variable] Override '%v' adds the variable '%v'. Approved variables: %v. You may change the value of an existing variable, not add one.", [identifier, name, approved])
}

# RULE 4 -- an approved variable may not be dropped. This is also what catches a
# payload that carries no variables block at all, so the allow list fails closed
# rather than falling through every other rule.
deny[msg] {
	name := approved_variables[identifier][_]
	not declared(name)
	msg := sprintf("[no-override-deletion] Override '%v' no longer declares the variable '%v'. Deleting an override is restricted to the platform team.", [identifier, name])
}

# RULE 5 -- the variable's type may not change; only its value may. Retyping
# `test` to Secret would change what the value means.
deny[msg] {
	variable := content.variables[_]
	approved_variables[identifier][variable.name]
	variable.type != "String"
	msg := sprintf("[no-variable-type-change] Override '%v' changes variable '%v' to type '%v'. Only its value may change.", [identifier, variable.name, variable.type])
}

# RULE 6 -- the change may not be committed straight to a protected branch.
# In the "Save Overrides to Git" dialog this is the difference between
# "Commit to an existing branch: main" and "Commit to a new branch". The
# payload carries the target branch in gitConfig.branch, so the save aimed at
# main is refused here, before any commit is made.
#
# This rule cannot see whether "Start a pull request" was ticked -- the payload
# does not say. It enforces "not directly on main". GitHub branch protection on
# main is what then forces the branch to arrive through a pull request; that is
# the hard stop, and this rule is the early, legible one.
deny[msg] {
	branch := input.overrideEntity.gitConfig.branch
	protected_branches[branch]
	msg := sprintf("[no-direct-commits] This change targets the protected branch '%v'. Choose 'Commit to a new branch' and tick 'Start a pull request to merge', then get the pull request reviewed. Overrides never land on '%v' directly.", [branch, branch])
}

declared(name) {
	content.variables[_].name == name
}
