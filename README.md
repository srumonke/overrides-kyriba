# Overrides governance

A Harness service override stored remotely in this repo. Two rules, enforced by
machines:

- **Only the value of an existing override may change.** No new override type
  (Variable / Manifest / Config File / ...), no new variable, no deletions.
- **Nothing is committed straight to `main`.** Branch, pull request, merge.

## Files

```
policies/overrides.rego            the 4 rules
scripts/check.sh                   run the rules locally
.github/workflows/overrides-governance.yml   run the rules on every PR
```

The override file itself is not in this repo — **Harness creates it** on first
save. The check finds override files by *content*, not by path: any `.yaml`
whose top-level `overrides:` block has an `identifier`. So it works wherever
Harness puts the file, and you do not have to tell the policy the path.

## What enforces what

| Rule | Enforced by |
| --- | --- |
| Only values may change | the OPA policy, as a required PR check |
| No direct commits to `main` | **GitHub branch protection** — the hard stop |
| No direct commits to `main` | OPA rule 4, on push to `main` — a detector, so a bypass shows up red |

Branch protection is what actually *prevents* the commit. The policy can only
*catch* it after the fact. Both are in place.

## Setup, in order

The order matters — the override has to exist on `main` before `main` is locked,
otherwise there is no baseline to compare against.

**1. Push this repo**

```sh
git push -u origin main
```

**2. Save the override from Harness into this repo**

In Harness → project `Kyriba` → **Environments → testsruthi → Overrides →
New Override**, choose **Remote**, and point it at:

| Field | Value |
| --- | --- |
| Connector | `GitHub - srumonke` |
| Repository | `overrides-kyriba` |
| Branch | `main` |
| YAML path | `.harness/orgs/default/projects/Kyriba/overrides/testsruthi/testsruthi.yaml` |

Note the path: overrides nest one level deeper than other entities —
`overrides/<id>/<id>.yaml`, not `overrides/<id>.yaml` the way pipelines do.
Harness pre-fills it; take whatever the field shows. The policy finds override
files by content, so it works at any path.

Add the `test` / `String` / `a` variable and save. Harness commits the file to
`main`.

> That commit goes red in Actions, on three rules at once — the override, its
> type and its variable are all new, and it landed on `main` outside a PR.
> **This is the first thing to show**, and it is the only commit you allow,
> because it is the baseline everything afterwards is diffed against.

**3. Lock `main`**

Settings → Branches → Add branch protection rule for `main`:

- Require a pull request before merging
- Require status checks to pass → `governance`
- Include administrators

> If GitHub will not let you add the rule, the repo is private on a free plan —
> branch protection needs a paid plan for private repos. Make the repo public
> and it works.

## The demo

1. **Change a value.** In Harness, edit the override value `a` → `b`. Harness
   asks where to commit: choose **a new branch** and open a PR. The `governance`
   check goes green, merge is allowed.

2. **Add a new override type.** On that same PR, add a Config File override (the
   `- Select -` dropdown in your screenshot). Push it. The check goes red:

   ```
   FAIL - blocked:
     - new override type 'configFiles' is not allowed - only the value of an
       existing override may change
   ```

   Merge is blocked.

3. **Try to commit straight to `main`.** GitHub refuses the push outright —
   before any policy runs.

Point worth making out loud in step 3: in step 1 the change was *legal* and
still had to go through a PR. Whether a change is allowed and how it is allowed
to travel are two separate questions, enforced by two different systems.

## Run the rules locally

```sh
./scripts/check.sh                        # on a branch -> treated as a PR
IS_PULL_REQUEST=false ./scripts/check.sh  # pretend it went straight to main
```

Needs `opa`, `jq`, `git`. `opa` doubles as the YAML parser, so there is nothing
else to install.
