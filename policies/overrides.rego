# Overrides governance, as a diff on the pull request. Same control as the
# Harness On Save policy, enforced where a before-state exists:
#
#   the platform team   may add, remove and retype override variables
#   everyone else       may change the VALUE of a variable that already exists
#   nobody              may commit an override straight to main
#
# input.base = the override as it is on main
# input.head = the override as proposed on this branch
# input.change.isPullRequest   = false when the commit landed straight on main
# input.change.actorIsPlatform = whether the person who pushed is in the
#                                platform team, per .github/platform-team
#
# Both sides are the top-level `overrides:` block of the file Harness wrote,
# which holds the override's content and nothing else:
#
#   overrides:
#     variables:
#       - name: test
#         type: String
#         value: b
#         required: false
#
# There is no identifier, type, environmentRef or serviceRef in the file -- for
# either kind of override. Which override a file is, is its path, and a path does
# not change within a diff of that path. So there are no identity rules here:
# re-pointing an override at another service is not expressible as an edit, it
# would be a file deleted and a file created, which is what rules 1-3 see.
#
# Unlike the On Save policy, this one does not need a record of what each
# override currently has -- the diff tells it. scripts/check.sh runs it over
# every override file in the repo.

package overrides

# 1 - only the platform team may add an override type (Manifest / Config File /
#     Application Settings / ...)
deny[msg] {
	not input.change.actorIsPlatform
	input.head[kind]
	not input.base[kind]
	msg := sprintf("new override type '%v' - only the platform team may add one; you may change the value of an existing override", [kind])
}

# 2 - only the platform team may add a variable
deny[msg] {
	not input.change.actorIsPlatform
	name := input.head.variables[_].name
	not in_base(name)
	msg := sprintf("new variable '%v' - only the platform team may add one; you may change the value of an existing override", [name])
}

# 3 - only the platform team may remove a variable. Deleting the whole file
#     lands here too, once per variable it used to declare.
deny[msg] {
	not input.change.actorIsPlatform
	name := input.base.variables[_].name
	not in_head(name)
	msg := sprintf("variable '%v' was removed - only the platform team may do that; you may change the value of an existing override", [name])
}

# 4 - only the platform team may retype a variable
deny[msg] {
	not input.change.actorIsPlatform
	variable := input.head.variables[_]
	base_type(variable.name) != variable.type
	msg := sprintf("variable '%v' changed type to '%v' - only the platform team may do that; you may change its value", [variable.name, variable.type])
}

# 5 - nobody commits an override straight to main, platform team included.
#     Gated on the file having actually changed in this push, so that merging a
#     reviewed pull request, or pushing anything else at all, does not report
#     every override in the repo as a direct commit. Only an override that really
#     moved on main is a bypass.
deny[msg] {
	not input.change.isPullRequest
	input.head != input.base
	msg := "overrides were committed straight to main - use a branch and open a pull request"
}

in_base(name) {
	input.base.variables[_].name == name
}

in_head(name) {
	input.head.variables[_].name == name
}

# Undefined for a variable that is not on main, so rule 4 stays quiet about a
# brand new variable -- rule 2 reports that one.
base_type(name) = type {
	variable := input.base.variables[_]
	variable.name == name
	type := variable.type
}
