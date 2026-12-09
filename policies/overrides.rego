# Overrides governance. Only the VALUE of an existing variable may change.
#
# input.base = the override as it is on main
# input.head = the override as proposed on this branch
# input.change.isPullRequest = false when the commit landed straight on main

package overrides

# 1 - no new override type (Variable / Manifest / Config File / ...)
deny[msg] {
	input.head.spec[kind]
	not input.base.spec[kind]
	msg := sprintf("new override type '%v' is not allowed - only the value of an existing override may change", [kind])
}

# 2 - no new variable
deny[msg] {
	name := input.head.spec.variables[_].name
	not in_base(name)
	msg := sprintf("new variable '%v' is not allowed - only the value of an existing override may change", [name])
}

# 3 - no deleting a variable
deny[msg] {
	name := input.base.spec.variables[_].name
	not in_head(name)
	msg := sprintf("variable '%v' was removed - only the value of an existing override may change", [name])
}

# 4 - must arrive through a pull request
deny[msg] {
	not input.change.isPullRequest
	msg := "overrides were committed straight to main - use a branch and open a pull request"
}

in_base(name) {
	input.base.spec.variables[_].name == name
}

in_head(name) {
	input.head.spec.variables[_].name == name
}
