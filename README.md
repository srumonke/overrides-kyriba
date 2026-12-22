# Overrides governance

Who may change what in the Harness overrides of project `Kyriba`, and how that
is enforced. The overrides are stored remotely in this repo.

| Tab in the Overrides UI | Identifier | File Harness writes |
| --- | --- | --- |
| **Service Specific** | `testsruthi_test` — service `test` in environment `testsruthi` | `.harness/testsruthi_test.yaml` |
| **Global Environment** | `testsruthi` — environment `testsruthi` | `.harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml` |

The Service Specific one is the demo. The Global Environment override is
governed by the same rules rather than removed: its file *is* the override, so
deleting the file from this repo would delete the override in Harness.

## The rule, in one table

| | May do |
| --- | --- |
| **`Platform_Team`** | Add, remove and retype override variables. Add override types (manifest, config file, ...). They own the *shape* of an override. |
| **Everyone else** | Change the **value** of a variable that already exists. Nothing else. |
| **Nobody** | Commit an override straight to `main`. Branch, pull request, review, merge — platform team included. |

Authorisation comes from **group membership**, never from a list of approved
variables. **No variable name appears in any policy.** Adding a variable never
means editing a policy, and onboarding a person never means editing a policy.

## How it is enforced: three layers

No single layer can enforce the whole rule, because they see different things.

| Layer | Where | What it can see | What it enforces |
| --- | --- | --- | --- |
| **1. Harness On Save policy** | The Harness UI, at the save dialog | The override *as proposed*, plus who is saving and their groups. **No before-state.** | Only `Platform_Team` adds an override type or retypes a variable. No one saves to `main`. |
| **2. PR check** (`governance`) | GitHub, on every pull request | The override on `main` **and** on the branch — a real diff. Plus the PR author. | Only the platform team adds, removes or retypes a variable, or adds an override type. Also catches YAML edited directly in GitHub. |
| **3. GitHub ruleset on `main`** | GitHub | Whether a change arrived by pull request, and whether checks and review passed | Forces the pull request. Makes the `governance` check and a Code Owner review mandatory. |

### Why add/remove variable is not in the Harness policy

An On Save payload is the override **as proposed**. There is no "before" state,
so *"did this save add a variable?"* cannot be answered: the payload says *what
the override contains*, not *what it contained a moment ago*. A save with two
variables looks identical whether it added the second or edited the value of an
existing one.

There are only three ways to give a policy a before-state, and none is used:

- **A stored list of variable names in the rego.** This is what an earlier
  version did (`existing_variables`). It was removed on purpose: it is a second
  copy of the repo that someone must keep in step, and it is a list of names.
- **Fetching `main` from GitHub inside the policy.** Harness does not allow
  `http.send` in policies (`rego_type_error: undefined function http.send`).
- **A diff.** Only the PR check has one. So the PR check owns add and remove.

The consequence, stated plainly: **a non-member can add a variable in the Harness
UI and save it to a branch. They cannot merge it.** The pull request fails the
`governance` check and the Merge button is disabled.

## What happens to each action

| Action | By a non-member | By a Platform_Team member |
| --- | --- | --- |
| Change a variable's **value** on a new branch | Allowed at save. PR check passes. Needs a Code Owner review. | Same. |
| **Add** a variable | Allowed at save (layer 1 cannot see it). **PR check fails, cannot merge.** | Allowed at save. PR check passes if their GitHub login is in `.github/platform-team`. |
| **Remove** a variable | Allowed at save. **PR check fails, cannot merge.** | Allowed at save. PR check passes if listed. |
| **Retype** a variable (e.g. to `Secret`) | **Refused at save.** Also fails the PR check. | Allowed. |
| Add an **override type** (config file, ...) | **Refused at save.** Also fails the PR check. | Allowed. |
| Save to **`main`** | **Refused at save** — `[no-direct-commits]`. | **Refused at save**, same. |
| Edit the YAML **directly in GitHub** | Bypasses Harness; the PR check still sees the diff and fails an illegal one. | Passes if listed. |
| Push straight to `main` | Blocked by the ruleset. If it happens anyway, the `push` run of the check goes red (rule 5). | Same. |

## Who is a member — two lists that must match

| Where | List | Used by |
| --- | --- | --- |
| Harness → Project Kyriba → Access Control → User Groups → **`Platform_Team`** | Harness users (email) | Layer 1 — read from `metadata.userGroups` in the save payload |
| **`.github/platform-team`** | GitHub logins, one per line | Layer 2 — compared to the PR author |

They are different systems and nothing syncs them. **Keep them in step.** A
person in only the Harness group can save an added variable but their PR fails.
A person in only the GitHub file is the dangerous one: the PR check treats them
as platform and lets their added variable through whatever their Harness group
says. (This is exactly how PR #6 got an added variable merged: the demo's own
GitHub logins were in the file.)

To onboard someone:

1. Add them to `Platform_Team` in Harness.
2. Open a PR adding their GitHub login to `.github/platform-team`. CODEOWNERS
   puts it in front of a reviewer.

To offboard, remove both.

The file ships **empty**. With it empty nobody can add or remove variables
through a PR, including the repo owner, until a login is added.

## Files

```
.harness/testsruthi_test.yaml       the Service Specific override
.harness/orgs/default/projects/Kyriba/overrides/
  testsruthi/testsruthi.yaml        the Global Environment override
.harness/service/test.yaml          service `test` — a service override can only
                                    be remote if its service is remote

policies/overrides_onsave.rego      layer 1: refuses the save in the Harness UI
scripts/check-onsave.sh             its tests, against real On Save payloads

policies/overrides.rego             layer 2: the same intent as a diff, on the PR
scripts/check.sh                    runs it over every override file

.github/platform-team               platform team, by GitHub login
.github/CODEOWNERS                  who reviews changes to the governance itself
.github/workflows/overrides-governance.yml   runs both scripts on every PR
```

## Layer 1 — the Harness On Save policy

`policies/overrides_onsave.rego` is the copy of record for:

| | |
| --- | --- |
| Policy | `Overrides - value changes only, via PR (On Save)` (`overrides_value_only_onsave`) |
| Policy set | `overrides_value_only_onsave_set`, enabled |
| Entity type | `override` |
| Event | `On Save` |
| Severity | `Error` — the save is refused, not warned about |
| Scope | project `Kyriba`, all overrides in scope |
| Rego version | **v0** — evaluate with `opa eval --v0-compatible` |

Three rules, no stored names:

| Rule | Applies to | Refuses |
| --- | --- | --- |
| 1 | non-members | an override type other than `variables` |
| 2 | non-members | a variable whose type is not `String` |
| 3 | **everyone** | a save whose `gitConfig.branch` is `main` or `master` |

Rules 1 and 2 start with `not in_platform_team`; rule 3 does not, so it binds
the platform team too. `in_platform_team` is true only when the payload actually
lists the group. **A payload with no metadata counts as "not in the platform
team"** — an unidentified principal gets the smaller set of rights, never the
larger.

After editing the file, push it to Harness. The repo file and the Harness policy
are two copies; Harness is what actually runs. A dry run against recent real
saves checks it without saving:

```
harness_execute resource_type=policy action=dry_run resource_id=overrides_value_only_onsave
    body={ type: "override", action: "onsave", rego: "<the file>" }
```

(The entity type is lowercase `override` — `Override` is rejected.)

### What the payload really looks like

Captured verbatim from Harness evaluation `68766184`, a Service Specific
override saved from the UI. This is the entire payload:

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
wrapper. The Global Environment override's payload (evaluation `67791231`)
differs only in `gitConfig.filePath`. The published `Override – Variable` /
`Override – Config` samples imply a `spec` wrapper and identity fields; a policy
written from them blocks every save. Consequences:

- **`metadata.userGroups` is what makes group-based control possible.** Harness
  sends the saving principal and every group they belong to, so the policy asks
  *who is this* rather than *is this change on a list*.
- **Role does not matter.** Being a project admin grants nothing here. Only the
  group is read.
- **The file path is the only thing that identifies an override.** Harness
  names the file after the override's identifier, and the path is chosen in the
  save dialog, not dictated by Harness.
- **`serviceRef` cannot be policed at save time**, because it never arrives. A
  service override's identity is its file.
- **An inline override cannot be identified at all** (evaluation `68763177`):
  Harness forwarded no `gitConfig`, no identifier, no metadata. Rules 1 and 2
  still apply to its content, but there is no pull request for an inline
  override, so **adding or removing a variable inline is not governed at all.**
  Remote storage is what makes the rest expressible, so keep
  `Enforce Git Experience` on.

### Two halves of "no direct commits"

Rule 3 reads `gitConfig.branch` and refuses the save when it is `main` or
`master`. That covers the **"Commit to an existing branch: main"** option in the
save dialog, with a message naming the branch.

What rule 3 *cannot* see is the **"Start a pull request to merge"** tick box.
The payload does not carry it. A developer can still commit to a new branch with
the box unticked. That is fine as long as `main` is protected on GitHub: the
branch exists but cannot reach `main` except through a reviewed pull request.
**The ruleset is what actually forces the PR**; rule 3 only stops the shortcut,
and says so at the moment it is attempted.

## Layer 2 — the PR check

`policies/overrides.rego` receives `input.base` (the override on `main`),
`input.head` (the override on the branch) and `input.change` (`isPullRequest`,
`actorIsPlatform`). Both sides are the top-level `overrides:` block of the file
Harness wrote:

```yaml
overrides:
  variables:
    - name: test
      type: String
      value: b
      required: false
```

| Rule | Non-members | Fires on |
| --- | --- | --- |
| 1 | cannot | an override type present in head but not in base |
| 2 | cannot | a variable name present in head but not in base (**add**) |
| 3 | cannot | a variable name present in base but not in head (**remove**; deleting the file lands here once per variable) |
| 4 | cannot | a variable whose `type` differs from base |
| 5 | **nobody** | a push to `main` that changed an override (a bypass detector) |

No names are stored: both sides of every comparison come from the diff.

`scripts/check.sh` finds override files by **content** — any `.yaml` with a
non-empty top-level `overrides:` block — not by path, so it picks up both
overrides wherever the save dialog puts them and ignores the service and
environment YAML beside them. It **fails when it finds no override files at
all** rather than passing quietly: a gate that silently checks nothing is worse
than no gate.

The workflow `.github/workflows/overrides-governance.yml` has one job,
`governance`, that runs `check.sh` and then `check-onsave.sh`. The actor is the
**PR author**, not whoever approves or merges. On a push to `main`, it diffs
against the commit `main` was at before the push, since diffing a commit against
itself sees nothing.

## Layer 3 — GitHub ruleset on `main`

Settings → Rules → Rulesets → `protect-main`, enforcement **Active**:

- **Require a pull request before merging**, with **Require review from Code
  Owners** — this is what gives `.github/CODEOWNERS` teeth.
- **Require status checks to pass** → **`governance`** (the job name, not the
  workflow name), plus *Require branches to be up to date*.
- **Block force pushes** and **Restrict deletions**.
- **Bypass list empty.** If admins can bypass, the check only advises. The save
  dialog says "Using connector credentials to make changes to Git", so the
  connector's own identity must be subject to the rule too.

The `governance` check only appears in the picker once it has run on a PR, and
the Merge button shows it as **Required** once the rule is active.

## Why RBAC cannot do this

Overrides are gated by `Service: Create/Edit` for service-specific ones and
`Environment: Create/Edit` (`core_environment_edit`) for Global Environment and
Infrastructure Specific ones. There is no finer-grained permission, so the same
permission that lets a developer change a value lets them add an override type.
The restriction has to come from a policy, and group membership is how the
policy tells the two apart.

## Testing

### Automated

```sh
./scripts/check-onsave.sh                                 # layer 1, 19 cases

IS_PULL_REQUEST=true ACTOR=some-dev ./scripts/check.sh    # a non-member, on a PR
IS_PULL_REQUEST=true ACTOR=srumonke ./scripts/check.sh    # a listed login, on a PR
ACTOR=srumonke ./scripts/check.sh                         # straight to main -> denied
```

`check-onsave.sh` pairs its cases: the same save made by a developer and by a
platform-team member, so the difference the group makes is visible case by case.
Cases a payload cannot judge (adding or removing a variable, creating an
override file) are asserted as **allowed** with a comment, so the limit is
documented in the tests rather than hidden. `ACTOR` is matched against
`.github/platform-team`; with `ACTOR` unset, nobody is on it, which is the safe
default. Needs `opa`, `jq`, `git`; `opa` doubles as the YAML parser. Both
policies are stored in Harness as rego v0, so both scripts use
`opa eval --v0-compatible`.

### End to end, in Harness and GitHub

Make sure you are **not** in `Platform_Team` and your GitHub login is **not** in
`.github/platform-team`. Always save to a new branch, ticking *Start a pull
request*.

| # | Do this | Expected |
| --- | --- | --- |
| 1 | Overrides → Service Specific → `testsruthi_test` → **+ New**, add a variable | Harness saves to the branch. The PR's `governance` check goes **red** (`new variable '...' - only the platform team may add one`). Merge is disabled. |
| 2 | Edit only the **value** of `test` | `governance` goes **green**. Needs a Code Owner review. |
| 3 | Change `test` to type `Secret` | **Refused at save** by Harness. |
| 4 | Save with **Commit to an existing branch: main** | **Refused at save**, `[no-direct-commits]`. |
| 5 | Add your login to `Platform_Team` **and** `.github/platform-team` (by PR), repeat test 1 | `governance` goes green. |

Test 1 was verified live: with the user removed from `Platform_Team`, adding a
variable was caught by the PR check.

## Troubleshooting

- **An added variable merged.** Check `.github/platform-team` first: the author's
  login is probably listed. Then check the ruleset: `governance` must be a
  required check and the bypass list empty.
- **A variable added in the UI was not refused at save.** Expected. See *Why
  add/remove variable is not in the Harness policy*. It is refused at merge.
- **Still treated as a platform member after leaving the group.** Group
  membership can lag; log out and back in, or wait a minute.
- **`governance` is not in the ruleset's check picker.** It lists only checks
  that have run recently. Open a PR so it runs, or type the name in.
- **Dry run says `invalid policy set type: Override`.** Use lowercase
  `override`.
- **`governance` fails with "no override files".** It found no YAML with a
  non-empty `overrides:` block. Do not make it pass; find out why.
- **Harness policy and repo differ.** Push `policies/overrides_onsave.rego` to
  the Harness policy; it is the copy that runs.

## Known limits and open items

- **Adding or removing a variable is refused at merge, not at save.** The save
  dialog cannot do better without a stored list of names, which was rejected.
- **The PR check trusts `.github/platform-team` as it stands in the PR.** A PR
  that adds its author to the list and adds a variable is judged with the new
  list. CODEOWNERS requires a review of that file, and the author cannot approve
  their own PR; but only because the ruleset says so. Treat the list as the most
  sensitive file in the repo.
- **The two membership lists are separate.** Nothing syncs `Platform_Team` and
  `.github/platform-team`.
- **`Enforce Git Experience`** was turned off in project `Kyriba` to create these
  overrides. While it is off, an override can be created inline, where nothing
  identifies it and nothing governs it. Turn it back on.
- **The `Platform_Team` group description in Harness is stale.** It says
  non-members may change the value of a variable that already exists; that is
  now enforced at merge, not at save.
