# ---------------------------------------------------------------------------
# Kyriba -- Overrides: who may change what.
#
#   Platform_Team     may add, remove and retype override variables, and add
#                     override types. They own the shape of an override.
#   everyone else     may change the VALUE of a variable that already exists,
#                     and nothing else.
#   nobody            may commit an override straight to main.
#
# Privilege comes from Harness user group membership, read out of the save
# payload -- not from a list of what is allowed. This is the copy of record for
#   project Kyriba -> Policies -> "Overrides - value changes only, via PR (On Save)"
#   policy set      -> entity type Override, event On Save, severity Error
# Keep the two in step. Harness stores it as a v0 policy, so evaluate it with
# `opa eval --v0-compatible`; scripts/check-onsave.sh does that for you.
#
# THE PAYLOAD. Captured from evaluation 68766184, a Service Specific override
# saved from the UI. Two parts matter:
#
#   { "overrideEntity": {
#       "gitConfig": { "branch": "main",
#                      "connectorRef": "account.github_srumonke",
#                      "filePath": ".harness/testsruthi_test.yaml" },
#       "variables": [ { "name": "test", "required": false,
#                        "type": "String", "value": "b" } ] },
#     "metadata": {
#       "user": { "email": "sruthi.krishnamurthy@harness.io", ... },
#       "userGroups": [ { "identifier": "Platform_Team", ... }, ... ],
#       "roleAssignmentMetadata": [ { "roleIdentifier": "_project_admin" }, ... ] } }
#
# The override itself carries no identifier, type, environmentRef or serviceRef
# -- the git file path is the only thing that identifies it. `metadata` is what
# makes group-based control possible: it names the principal doing the saving
# and every group they belong to.
#
# THE ONE LIMIT, and the reason `existing_variables` below is not dead weight:
# a save payload is the override *as proposed*. There is no "before" state, so
# "did this add a key?" cannot be answered from the payload alone -- only "does
# this contain key X". `existing_variables` is the stand-in for that missing
# before-state. It is not a list of what is permitted; it is a record of what is
# there today, and only the rules that need a before-state consult it. Members
# of Platform_Team skip those rules entirely, so adding a key never requires
# editing this file -- but a key they add should be recorded here afterwards, or
# the next developer cannot change its value. See README for how to keep it in
# step with the repo automatically.
# ---------------------------------------------------------------------------

package override

# The group that owns the shape of an override. Membership is managed in
# Harness -> Access Control -> User Groups, not here.
platform_group = "Platform_Team"

# Override types a developer may save. Platform_Team is not held to this.
developer_override_types = {"variables"}

# The variables each override has today, keyed by override identifier, which is
# also the name of the file Harness writes. NOT an allow list -- see the header.
#
#   testsruthi       Global Environment override on environment testsruthi
#                    .harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml
#   testsruthi_test  Service Specific override, service `test` in that
#                    environment. Harness auto-generates a service override's
#                    identifier as <environmentRef>_<serviceRef>.
#                    .harness/testsruthi_test.yaml
existing_variables = {
	"testsruthi": {"test"},
	"testsruthi_test": {"test"},
}

# Branches an override change may never be committed to directly, whoever is
# making it. The save dialog offers "Commit to an existing branch: main";
# rule 6 refuses it.
protected_branches = {"main", "master"}

# gitConfig travels alongside the override's content in the same object, so it
# has to be excluded by name or rule 2 would read it as an override type.
metadata_keys = {"gitConfig"}

content = input.overrideEntity

# --- who is doing this ------------------------------------------------------

# True only when the payload actually shows the group. A payload with no
# metadata therefore counts as "not in the platform team", so the restrictions
# apply -- an unidentified principal gets the smaller set of rights, not the
# larger.
in_platform_team {
	input.metadata.userGroups[_].identifier == platform_group
}

actor = input.metadata.user.email

actor = "an unidentified principal" {
	not input.metadata.user.email
}

# --- which override is this -------------------------------------------------

# Only gitConfig.filePath says. Harness names the file after the override's
# identifier, so the file name is the identifier. Renaming or moving the file is
# therefore itself a change only Platform_Team can make, which is the intent --
# re-pointing an override is not a value change. An inline override has no
# gitConfig at all and resolves to "unknown"; see README.
identifier = id {
	parts := split(input.overrideEntity.gitConfig.filePath, "/")
	id := strip_yaml(parts[count(parts) - 1])
}

identifier = "unknown" {
	not input.overrideEntity.gitConfig.filePath
}

strip_yaml(name) = trim_suffix(trim_suffix(name, ".yaml"), ".yml")

# RULE 1 -- only Platform_Team may bring a new override into being. For everyone
# else the override has to be one this policy already knows about, because an
# override it does not know about has no recorded before-state to protect.
deny[msg] {
	not in_platform_team
	not existing_variables[identifier]
	msg := sprintf("[not-platform-team] %v is not in %v, so may not create the override '%v'. Known overrides: %v. Creating an override, or renaming its file, belongs to the platform team; you may change the value of an existing variable.", [actor, platform_group, identifier, object.keys(existing_variables)])
}

# RULE 2 -- only Platform_Team may add an override type (manifests, config
# files, application settings, connection strings, anything Harness adds later).
# This needs no before-state: it is a property of what is being saved.
deny[msg] {
	not in_platform_team
	content[kind]
	not metadata_keys[kind]
	not developer_override_types[kind]
	msg := sprintf("[not-platform-team] %v is not in %v, so may not add the override type '%v' to '%v'. Only %v may be changed, and only its values.", [actor, platform_group, kind, identifier, developer_override_types])
}

# RULE 3 -- only Platform_Team may add a variable. Guarded on `existing` so that
# an override rule 1 already rejected is reported once, and so the message never
# interpolates an undefined lookup -- that would make the whole rule undefined
# and let the save through.
deny[msg] {
	not in_platform_team
	existing := existing_variables[identifier]
	name := content.variables[_].name
	not existing[name]
	msg := sprintf("[not-platform-team] %v is not in %v, so may not add the variable '%v' to override '%v'. It has: %v. You may change the value of one of those.", [actor, platform_group, name, identifier, existing])
}

# RULE 4 -- only Platform_Team may remove a variable. This also catches a
# payload carrying no variables block at all, so the rules fail closed rather
# than falling through.
deny[msg] {
	not in_platform_team
	name := existing_variables[identifier][_]
	not declared(name)
	msg := sprintf("[not-platform-team] %v is not in %v, so may not remove the variable '%v' from override '%v'. Deleting an override variable belongs to the platform team.", [actor, platform_group, name, identifier])
}

# RULE 5 -- only Platform_Team may retype a variable. Retyping `test` to Secret
# changes what the value means, so it is not a value change. Needs no
# before-state either: a developer's variables must be String.
deny[msg] {
	not in_platform_team
	variable := content.variables[_]
	variable.type != "String"
	msg := sprintf("[not-platform-team] %v is not in %v, so may not change variable '%v' of override '%v' to type '%v'. You may change its value, not its type.", [actor, platform_group, variable.name, identifier, variable.type])
}

# RULE 6 -- nobody commits an override straight to a protected branch, platform
# team included. In the "Save Overrides to Git" dialog this is the difference
# between "Commit to an existing branch: main" and "Commit to a new branch". The
# payload carries the target branch, so the save aimed at main is refused before
# any commit is made.
#
# This rule cannot see whether "Start a pull request" was ticked -- the payload
# does not say. It enforces "not directly on main". GitHub branch protection is
# what then forces the branch to arrive through a reviewed pull request; that is
# the hard stop, and this rule is the early, legible one.
deny[msg] {
	branch := input.overrideEntity.gitConfig.branch
	protected_branches[branch]
	msg := sprintf("[no-direct-commits] This change targets the protected branch '%v'. Choose 'Commit to a new branch' and tick 'Start a pull request to merge', then get the pull request reviewed. Overrides never land on '%v' directly, whoever is making the change.", [branch, branch])
}

declared(name) {
	content.variables[_].name == name
}
