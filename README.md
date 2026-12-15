# Overrides governance

Two Harness overrides in project `Kyriba`, both stored remotely in this repo:

| Tab in the Overrides UI | Identifier | File Harness writes |
| --- | --- | --- |
| **Service Specific** | `testsruthi_test` — service `test` in environment `testsruthi` | `.harness/testsruthi_test.yaml` |
| **Global Environment** | `testsruthi` — environment `testsruthi` | `.harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml` |

The demo is the Service Specific one. The Global Environment override is
governed by the same rules rather than removed — its file *is* the override, so
deleting the file from this repo would delete the override in Harness.

## The control model: who, not what

Authorisation comes from **group membership**, not from a list of approved
variables. There is no catalogue of what may be overridden for the platform team
to curate.

| | May do |
| --- | --- |
| **`Platform_Team`** (Harness user group) | add, remove and retype override variables; add override types; create an override. They own the *shape* of an override. |
| **Everyone else** | change the **value** of a variable that already exists. Nothing else. |
| **Nobody** | commit an override straight to `main`. Branch, pull request, merge — platform team included. |

Membership is managed in **Harness → Access Control → User Groups →
`Platform_Team`** (project scope `default/Kyriba`). Adding someone to that group
is the only act that grants the right to add override keys; no policy file is
edited to onboard a person, and no policy file is edited to add a key.

On the GitHub side the equivalent list is `.github/platform-team`, one login per
line. In a GitHub organisation you would use a team (`@org/platform`) and read
membership from the API instead; this repo is a personal one, so membership is a
file — owned by CODEOWNERS, so changing it needs a review.

## Files

```
.harness/testsruthi_test.yaml       the Service Specific override
.harness/orgs/default/projects/Kyriba/overrides/
  testsruthi/testsruthi.yaml        the Global Environment override
.harness/service/test.yaml          service `test` -- a service override can only
                                    be remote if its service is remote

policies/overrides_onsave.rego      refuses the save in the Harness UI
scripts/check-onsave.sh             19 cases, against real On Save payloads

policies/overrides.rego             the same intent as a diff, on the PR
scripts/check.sh                    run that locally
.github/platform-team               platform team, by GitHub login
.github/CODEOWNERS                  who reviews changes to the governance itself
.github/workflows/overrides-governance.yml   run both on every PR
```

## What the payload really looks like

This is the single most important thing in the repo. Captured verbatim from
Harness evaluation `68766184`, a Service Specific override saved from the UI.
**This is the entire payload**, trimmed only where noted:

```json
{ "overrideEntity": {
    "gitConfig": { "branch": "main",
                   "connectorRef": "account.github_srumonke",
                   "filePath": ".harness/testsruthi_test.yaml" },
    "variables": [ { "name": "test", "required": false,
                     "type": "String", "value": "b" } ] },
  "metadata": {
    "user": { "email": "sruthi.krishnamurthy@harness.io" },
    "userGroups": [ { "identifier": "Platform_Team" }, ... ],
    "roleAssignmentMetadata": [ { "roleIdentifier": "_project_admin" }, ... ] } }
```

No `identifier`, no `type`, no `environmentRef`, **no `serviceRef`**, no `spec`
wrapper — and the same is true of the Global Environment override's payload
(evaluation `67791231`), which differs only in `gitConfig.filePath`. The
published `Override – Variable` / `Override – Config` samples imply a `spec`
wrapper and identity fields; a policy written from them blocks every save.

Three consequences run through the whole design.

**`metadata.userGroups` is what makes group-based control possible.** Harness
sends the saving principal and every group they belong to, so the policy can ask
*who is this* rather than *is this change on a list*. A payload with no metadata
counts as "not in the platform team" — an unidentified principal gets the
smaller set of rights, never the larger.

**The file path is the only thing that identifies an override.** Harness names
the file after the override's identifier, so `policies/overrides_onsave.rego`
takes the identifier from the file name. Renaming or moving the file is
therefore something only the platform team can do, which is the behaviour you
want — re-pointing an override is not a value change. Note the path is chosen in
the save dialog, not dictated by Harness: these two overrides sit at quite
different paths for that reason, and the policy does not care which.

**`serviceRef` cannot be policed at save time**, because it never arrives. An
earlier version of this policy had a rule pinning each override to its service;
it could never fire, and it has been removed. Nothing is lost — a service
override's identity is its file.

**An inline override cannot be identified at all.** From evaluation `68763177`,
an attempt to create `testsruthi_test` inline with `identifier`,
`environmentRef`, `serviceRef` and `type` all supplied in the request body.
Harness forwarded none of them, and there is no `gitConfig` either:

```json
{ "overrideEntity": { "variables": [ { "name": "test", "required": false,
                                       "type": "String", "value": "b" } ] } }
```

An inline save derives the identifier `"unknown"`, which no recorded
before-state matches, so a non-platform user is refused — **with Git Experience
off, every inline override save by a developer is denied, a plain value change
included.** Governing inline overrides would mean giving up the "*which*
override is this" half of the rules and keeping only the content half. That is a
weaker control, and it is the price of inline. Remote storage is what makes the
rest expressible, which is why `Enforce Git Experience` is load-bearing here.

## The one limit, and what stands in for it

An On Save payload is the override **as proposed**. There is no "before" state,
so *"did this change add a key?"* cannot be answered from the payload alone —
only *"does this contain key X"*.

Two of the rights above need no before-state, because they are properties of
what is being saved: *contains an override type other than `variables`*, and
*contains a variable whose type is not `String`*. Those are checked directly.

The rest — added a variable, removed a variable, created a new override — need a
baseline. `existing_variables` in `policies/overrides_onsave.rego` is the
stand-in for that missing before-state:

```rego
existing_variables = {
	"testsruthi":      {"test"},
	"testsruthi_test": {"test"},
}
```

**It is not an allow list.** It is a record of what is there today, consulted
only by the rules that need a baseline, and **members of `Platform_Team` skip
every one of those rules**. So adding a key never requires editing this file to
get permission. It should be recorded here *afterwards*, or the next developer
cannot change that key's value.

### How to stop hand-maintaining it

The file is derivable from the repo — every override YAML in `.harness/` already
says which variables exist. Two ways to keep it in step without a human:

1. **Generate it in CI.** A job on `main` walks the override files, maps each
   file name (the identifier) to the variable names inside it, rewrites the
   `existing_variables` block, and pushes the policy to Harness with
   `PUT /v1/policy/overrides_value_only_onsave`. This is the recommended shape:
   the record of "what exists" becomes a *consequence* of the repo rather than a
   second copy of it, and it updates the moment a platform-team PR merges. Not
   built yet — it is the obvious next piece of work.

2. **Drop the baseline rules from On Save entirely** and rely on the PR check for
   them. `policies/overrides.rego` has a real diff (`input.base` vs
   `input.head`), so it answers "was a key added?" exactly, with no stand-in. The
   cost is that a developer adding a key learns about it on the pull request
   rather than in the save dialog.

The PR check already enforces the group rule correctly on a true diff, so option
2 loses no enforcement — only the early, legible message.

## What enforces what

| Rule | Enforced by |
| --- | --- |
| Only `Platform_Team` changes an override's shape | **Harness Policy as Code** — entity type `Override`, event `On Save`, severity `Error`. Reads `metadata.userGroups`. Refuses the change in the Harness UI, before anything is written. |
| Only `Platform_Team` changes an override's shape | `policies/overrides.rego` as a required PR check — catches someone editing the YAML directly in GitHub, bypassing Harness. Reads the author from `.github/platform-team`. |
| No direct commits to `main` | **Harness On Save rule 6** — refuses a save whose `gitConfig.branch` is `main`, i.e. the "Commit to an existing branch: main" option in the save dialog |
| No direct commits to `main` | **GitHub branch protection** — the hard stop, and the only thing that forces the *pull request* |
| No direct commits to `main` | `policies/overrides.rego` rule 5, on push to `main` — a detector, so a bypass shows up red |

**RBAC cannot express the first rule.** Overrides are gated by `Service:
Create/Edit` for the service-specific ones and `Environment: Create/Edit`
(`core_environment_edit`) for Global Environment and Infrastructure Specific
ones. There is no finer-grained permission, so the same permission that lets a
developer change a value lets them add an override type. The restriction has to
come from a policy — and group membership is how the policy tells the two apart.

### The Harness policy

`policies/overrides_onsave.rego` is the copy of record for:

| | |
| --- | --- |
| Policy | `Overrides - value changes only, via PR (On Save)` (`overrides_value_only_onsave`) |
| Policy set | `overrides_value_only_onsave_set`, enabled |
| Entity type | `Override` |
| Event | `On Save` |
| Severity | `Error` — the save is refused, not warned about |
| Scope | project `Kyriba`, all overrides in scope |
| Rego version | **v0** — evaluate with `opa eval --v0-compatible` |

Rules 1–5 all open with `not in_platform_team`; rule 6 applies to everyone.
Keep the file and the Harness copy in step.

### Two halves of "no direct commits", and why both are needed

Rule 6 reads `gitConfig.branch` out of the save payload and refuses the save
when it is `main` or `master`. That covers the **"Commit to an existing branch:
main"** radio button in the save dialog — the developer is stopped at the
dialog, with a message naming the branch.

What rule 6 *cannot* see is the **"Start a pull request to merge"** tick box.
The payload does not carry it. So a developer can still commit to a new branch
with the box unticked, and rule 6 is satisfied.

That is fine, as long as `main` is protected on GitHub: the branch exists but
cannot reach `main` except through a reviewed pull request. **Branch protection
is the rule that actually forces the PR** — rule 6 only stops the shortcut, and
says so clearly at the moment it is attempted.

| | Stops what | Where the developer sees it |
| --- | --- | --- |
| Harness On Save rule 6 | aiming the commit at `main` | the save dialog, immediately |
| GitHub branch protection | a branch reaching `main` unreviewed | the pull request |
| `policies/overrides.rego` as a PR check | an illegal *diff* on the PR | the PR's checks |

Branch protection on `main` needs, in Settings → Branches:

- Require a pull request before merging
- Require review from Code Owners (this is what gives `.github/CODEOWNERS` teeth)
- Require status checks to pass → `governance`
- **Include administrators** — the save dialog says "Using connector
  credentials to make changes to Git", so the connector's own identity must be
  subject to the rule too

## Run the rules locally

```sh
./scripts/check-onsave.sh                        # the Harness On Save policy

IS_PULL_REQUEST=true ACTOR=some-dev ./scripts/check.sh    # developer, on a PR
IS_PULL_REQUEST=true ACTOR=srumonke ./scripts/check.sh    # platform team, on a PR
ACTOR=srumonke ./scripts/check.sh                         # straight to main -> denied
```

`check-onsave.sh` pairs its cases: the same save made by a developer and by a
platform-team member, so the difference the group makes is visible case by case.
`ACTOR` is matched against `.github/platform-team`; with `ACTOR` unset, nobody is
on the platform team, which is the safe default.

Needs `opa`, `jq`, `git`. `opa` doubles as the YAML parser, so there is nothing
else to install. Both policies are stored in Harness as rego v0, so both scripts
evaluate with `opa eval --v0-compatible`.

`scripts/check.sh` finds override files by **content** — any `.yaml` with a
non-empty top-level `overrides:` block — not by path, so it picks up both
overrides wherever the save dialog puts them, and ignores the service and
environment YAML alongside them. It **fails when it finds no override files at
all** rather than passing quietly: a gate that silently checks nothing is worse
than no gate, and that is exactly how this one failed before. The files Harness
writes carry no `identifier` field, and detection used to require one.

## Open items

- **`Enforce Git Experience` is currently off** in project `Kyriba`. It was
  turned off to create this override and has not been turned back on. While it
  is off, someone can create a new override inline — where, per the payload
  above, nothing identifies it.
- **Branch protection on `main` looks ineffective.** Commits `5ba95fc` ("Moving
  Service [test] to Git") and `b910cdf` ("Moving Service Overrides
  [testsruthi_test] to Git") landed directly on `main` with no pull request, as
  connector pushes. If *Include administrators* is not ticked, the layer this
  README calls the hard stop is not stopping anything.
- **`Platform_Team` has one member** (`sruthi.krishnamurthy@harness.io`). The
  demo's whole point is the difference between being in it and not, so a second,
  non-member test user makes the contrast live rather than simulated.
