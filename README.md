# Overrides governance

Two Harness overrides in project `Kyriba`, both stored remotely in this repo:

| Tab in the Overrides UI | Identifier | File Harness writes |
| --- | --- | --- |
| **Service Specific** | `testsruthi_test` — service `test` in environment `testsruthi` | `.harness/testsruthi_test.yaml` |
| **Global Environment** | `testsruthi` — environment `testsruthi` | `.harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml` |

The demo is the Service Specific one. The Global Environment override is
governed by the same rules rather than removed — its file *is* the override, so
deleting the file from this repo would delete the override in Harness.

Both are held to the same two rules, enforced by machines:

- **Only the value of an existing override may change.** No new override type
  (Manifest / Config File / Application Settings / ...), no new variable, no
  deletions, no retyping a variable.
- **Nothing is committed straight to `main`.** Branch, pull request, merge.

## Files

```
.harness/testsruthi_test.yaml       the Service Specific override
.harness/orgs/default/projects/Kyriba/overrides/
  testsruthi/testsruthi.yaml        the Global Environment override
.harness/service/test.yaml          service `test` -- a service override can only
                                    be remote if its service is remote

policies/overrides_onsave.rego      refuses the save in the Harness UI
scripts/check-onsave.sh             13 cases, against real On Save payloads

policies/overrides.rego             the same intent as a diff, on the PR
scripts/check.sh                    run that locally
.github/workflows/overrides-governance.yml   run both on every PR
```

## What the payload really looks like

This is the single most important thing in the repo, because the On Save rules
are an allow list, and an allow list keyed on a field that does not exist
refuses *everything*, legitimate value changes included.

Captured verbatim from Harness evaluation `68766184`, a Service Specific
override saved from the UI. **This is the entire payload:**

```json
{ "overrideEntity": {
    "gitConfig": { "branch": "main",
                   "connectorRef": "account.github_srumonke",
                   "filePath": ".harness/testsruthi_test.yaml" },
    "variables": [ { "name": "test", "required": false,
                     "type": "String", "value": "b" } ] } }
```

No `identifier`, no `type`, no `environmentRef`, **no `serviceRef`**, no `spec`
wrapper — and the same is true of the Global Environment override's payload
(evaluation `67791231`), which differs only in `gitConfig.filePath`. The
published `Override – Variable` / `Override – Config` samples imply a `spec`
wrapper and identity fields; a policy written from them blocks every save.

Two consequences run through the whole design.

**The file path is the only thing that identifies an override.** Harness names
the file after the override's identifier, so `policies/overrides_onsave.rego`
takes the identifier from the file name. Renaming or moving the file is
therefore itself refused — the new name is not in the allow list — which is the
behaviour you want, since re-pointing an override is a platform-team change.
Note that the path is chosen in the save dialog, not dictated by Harness: these
two overrides sit at quite different paths for that reason, and the policy does
not care which.

**`serviceRef` cannot be policed at save time**, because it never arrives. An
earlier version of this policy had a rule pinning each override to its service;
it could never fire, and it has been removed. Nothing is lost — a service
override's identity is its file, and rule 1 pins that.

**An inline override cannot be identified at all.** From evaluation `68763177`,
an attempt to create `testsruthi_test` inline with `identifier`,
`environmentRef`, `serviceRef` and `type` all supplied in the request body.
Harness forwarded none of them, and there is no `gitConfig` either:

```json
{ "overrideEntity": { "variables": [ { "name": "test", "required": false,
                                       "type": "String", "value": "b" } ] } }
```

So an inline save has nothing to match the allow list against: the policy
derives `"unknown"` and rule 1 refuses it. That blocks far more than a create —
**with Git Experience off, every inline override save is denied, a plain value
change included.** Governing inline overrides at all would mean giving up the
"*which* override is this" half of the rules and keeping only the content half:
variables only, no new override type, type `String`. That is a weaker control,
and it is the price of inline. Remote storage is what makes the rest
expressible, which is why `Enforce Git Experience` is load-bearing here rather
than incidental.

## What enforces what

| Rule | Enforced by |
| --- | --- |
| Only values may change | **Harness Policy as Code** — entity type `Override`, event `On Save`, severity `Error`. Refuses the change in the Harness UI, before anything is written. |
| Only values may change | `policies/overrides.rego` as a required PR check — catches someone editing the YAML directly in GitHub, bypassing Harness |
| No direct commits to `main` | **Harness On Save rule 6** — refuses a save whose `gitConfig.branch` is `main`, i.e. the "Commit to an existing branch: main" option in the save dialog |
| No direct commits to `main` | **GitHub branch protection** — the hard stop, and the only thing that forces the *pull request* |
| No direct commits to `main` | `policies/overrides.rego` rule 5, on push to `main` — a detector, so a bypass shows up red |

**RBAC cannot express the first rule.** Overrides are gated by `Service:
Create/Edit` for the service-specific ones and `Environment: Create/Edit`
(`core_environment_edit`) for Global Environment and Infrastructure Specific
ones. There is no finer-grained permission, so the same permission that lets a
developer change a value lets them add an override type. The restriction has to
come from a policy.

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

Because a save payload has no "before" state, it cannot be written as a diff. It
is an **allow list**: the override must be a known one, may contain nothing but
the `variables` block, and that block may contain nothing but the approved
variable names at type `String`. Values are unconstrained, which is exactly the
freedom a developer is meant to have.

Approving a new override, override type or variable therefore means editing
`approved_variables` / `approved_override_types` in that file *and* in the
Harness policy — a platform-team change, which is the point. The same goes for
creating an override: adding `testsruthi_test` was itself that change, which is
why its baseline lands alongside the allow-list edit, reviewed, rather than
slipping through as a value change.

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
- Require status checks to pass → `governance`
- **Include administrators** — the save dialog says "Using connector
  credentials to make changes to Git", so the connector's own identity must be
  subject to the rule too

## Run the rules locally

```sh
./scripts/check-onsave.sh                 # the Harness On Save policy
./scripts/check.sh                        # on a branch -> treated as a PR
IS_PULL_REQUEST=false ./scripts/check.sh  # pretend it went straight to main
```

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
