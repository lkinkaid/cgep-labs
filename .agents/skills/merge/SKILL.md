---
name: merge
description: >-
  Invoke only when the user explicitly requests merging or landing a change in
  lkinkaid/cgep-labs, not for review, preparation, passing checks, or installation.
disable-model-invocation: true
metadata:
  delta-action: land
---

# Merge cgep-labs through GitHub

An explicit request, including `/merge`, authorizes this workflow for the
requested change. Proceed without asking again or waiting for another merge
request. Stop for unclear scope, missing permissions, or genuine blockers.

## Prepare the change

1. Inspect `git remote -v`, `git --no-optional-locks status -sb`, staged and
   unstaged diffs, untracked files, and branch history. Verify `origin` points
   to `lkinkaid/cgep-labs`; never publish to the `local` backlink. Check
   `gh auth status` without displaying credentials, fetch `origin`, and verify
   the default branch, write access and merge commit availability with
   `gh repo view lkinkaid/cgep-labs --json defaultBranchRef,viewerPermission,mergeCommitAllowed`.
   Stop on unexpected destination changes. Inspect live rules with
   `gh api repos/lkinkaid/cgep-labs/rules/branches/main` and check for classic
   branch protection too. An absent classic policy does not negate rulesets.
   Follow current contribution instructions, templates and applicable rules.
2. Inspect the full proposed diff against `origin/main`. Reuse a suitable
   feature branch or create a descriptive one (e.g. `lab-f3-remote-state-drift`)
   with `git switch -c` from the intended starting commit, carrying scoped
   edits off `main`. Isolate unrelated edits or commits using a clean worktree
   if needed; never discard, stash indiscriminately, or publish them. Stage
   only reviewed paths or hunks. Exclude credentials, state, variable files,
   saved plans and local artifacts (see `.gitignore`). Review the staged diff,
   run `git diff --cached --check`, and commit any intended uncommitted changes
   with `git commit -m` and a concise lab-specific summary. Respect signing
   requirements. Use noninteractive commands throughout.
3. If integration is necessary, merge the fetched base into the clean feature
   branch with `git merge --no-edit origin/main`. Resolve only conflicts with
   unambiguous intent, preserving unrelated work. Inspect resolutions, stage
   them explicitly and finish with `GIT_EDITOR=true git commit --no-edit`.
   On ambiguity or unsafe changes, stop and describe the conflicting paths
   and decision needed. Never force-push or rewrite shared history.

## Verify the candidate

Check the complete branch diff with `git diff --check origin/main...HEAD`.
Test the exact candidate in a clean checkout. Review changed scripts and tests
before executing them. Use only safe local checks; do not apply infrastructure,
access live state, run live cloud plans or dispatch the manual cloud workflows
(`.github/workflows/grc-gate.yml`, `.github/workflows/gcp-wif-demo.yml`).

- For changes to `terraform/primitives/compliant-s3/` or its guardrails
  workflow, use Terraform 1.17.3 in that directory and run, in order:
  `terraform fmt -check -recursive`, `terraform init -backend=false -input=false`,
  `terraform validate`, `terraform test -test-directory=f1-tests -no-color`
  (`.github/workflows/terraform-guardrails.yml`, job `f1`). Expect the
  path-filtered PR workflow to pass; investigate missing expected runs.
- For F2 plan checks run `bash checks/test-plan.sh` from
  `terraform/labs/f2-brownfield-s3/` with jq
  (`terraform/labs/f2-brownfield-s3/checks/test-plan.sh`).
- For F3 workload changes in `terraform/labs/f3-remote-state-drift/`, use
  Terraform 1.17.3 and the same formatting, backend-disabled initialization
  and validation commands above, then `terraform test` using the default
  mocked plan suite, not F1's custom directory
  (`terraform/labs/f3-remote-state-drift/main.tf` requires >= 1.10;
  `terraform/labs/f3-remote-state-drift/tests/workload.tftest.hcl`).
  For drift checks run `bash checks/test-drift.sh` there with jq
  (`terraform/labs/f3-remote-state-drift/checks/test-drift.sh`).
- For policy changes run applicable local Rego tests with OPA against the
  policy and fixture tree (`policies/tests/`, `policies/README.md`). For
  docs-only changes check affected links and claims instead of unrelated
  infrastructure tests. For other changes use relevant verified local tests.
- If local tooling is unavailable, use equivalent verified CI results for
  the same revision where available. Otherwise disclose coverage gaps and
  stop if a necessary check cannot be verified. Never waive a failure.

## Publish, merge and confirm

1. Push only the reviewed feature branch with `git push -u origin HEAD`
   from the named branch. Find the matching open PR by head and base using
   `gh pr list`; reuse and update it or use `gh pr create` with explicit
   `--base main`, `--head`, `--title` and `--body`. Include scope, relevant
   issue references if known, checks and limitations. Preserve existing
   discussion and user text. Do not publish unrelated or sensitive material.
2. Recheck live rules, PR base, head SHA against `git rev-parse HEAD`, mergeability,
   approvals and review threads (use GitHub GraphQL with pagination for
   `reviewThreads.nodes.isResolved`). The repository currently requires a PR
   and resolved threads, with zero general approvals; enforce any applicable
   additional approvals and current rules. Do not dismiss reviews or mark
   discussions resolved just to unblock merging.
3. Inspect `gh pr checks` for the PR and wait for applicable checks. Compare
   results to the full required set under current GitHub rules, including
   any integration revision required by those rules. Verify **all required
   checks passed** for this candidate before merging. No listed checks is
   acceptable only if none are required or expected. Pending, missing,
   failing, skipped or unverifiable required checks are not success. If
   the candidate changes, repeat relevant local and remote verification
   and review checks. Never bypass protections, even with admin access.
4. Run `gh pr merge "$pr" --merge --match-head-commit "$sha"` with the verified
   PR number and full head SHA. If rules require a queue, follow the required
   queue process instead and monitor its checks and final outcome. Do not
   substitute another merge method without approval.
5. Confirm `gh pr view "$pr" --json state,baseRefName,headRefOid,mergeCommit`
   reports `MERGED` into `main` for the verified head. Fetch `origin` again
   and verify `git merge-base --is-ancestor "$merge_sha" origin/main` using
   the returned merge commit. Report the PR, merge SHA and checks. A push,
   open PR or queue entry is not completion. If blocked before merging,
   report that the change has not merged and why; if the outcome is uncertain,
   report what remains unverified rather than retrying blindly.
