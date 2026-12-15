# Overrides governance, as a diff on the pull request. Only the VALUE of an
# existing variable may change.
#
# input.base = the override as it is on main
# input.head = the override as proposed on this branch
# input.change.isPullRequest = false when the commit landed straight on main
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
# scripts/check.sh runs this over every override file in the repo.

package overrides

# 1 - no new override type (Manifest / Config File / Application Settings / ...)
deny[msg] {
	input.head[kind]
	not input.base[kind]
	msg := sprintf("new override type '%v' is not allowed - only the value of an existing override may change", [kind])
}

# 2 - no new variable
deny[msg] {
	name := input.head.variables[_].name
	not in_base(name)
	msg := sprintf("new variable '%v' is not allowed - only the value of an existing override may change", [name])
}

# 3 - no deleting a variable. Deleting the whole file lands here too, once per
# variable it used to declare.
deny[msg] {
	name := input.base.variables[_].name
	not in_head(name)
	msg := sprintf("variable '%v' was removed - only the value of an existing override may change", [name])
}

# 4 - a variable's type may not change; only its value may.
deny[msg] {
	variable := input.head.variables[_]
	base_type(variable.name) != variable.type
	msg := sprintf("variable '%v' changed type to '%v' - only the value of an existing override may change", [variable.name, variable.type])
}

# 5 - must arrive through a pull request. Gated on the file having actually
# changed in this push, so that merging a reviewed pull request, or pushing
# anything else at all, does not report every override in the repo as a direct
# commit. Only an override that really moved on main is a bypass.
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
