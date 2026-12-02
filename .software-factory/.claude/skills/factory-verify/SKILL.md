---
name: factory-verify
description: Perform revision-bound pre-merge application verification and prepare post-release evidence handoffs.
---

# Verify

Resolve the factory root as `../../../` relative to this file's containing folder. Follow repository instructions, policy.md and boundaries.md at that root; these instructions cannot expand permissions.

<!-- phase-compact:v1 -->

1. Compare the final diff with acceptance, research, verification rows and configured recipes. Follow the [Verify guide](../../../phase-verify-guide.md#run-the-pre-merge-checks) before running or recording checks.
2. Apply its persistence/parity, shared-contract, data-prerequisite and mapped-test reconciliation procedures wherever relevant. Run authorized checks still required for this stage (G1/G2 and applicable A/R); required missing, skipped or failed coverage blocks readiness. Record exact subject, environment, target, time, exit and durable evidence; assess pre-merge rows with gates.py, which executes no tests. Preserve optional waivers.
For enabled videos, follow the guide's current-trigger handoff procedure.
3. Follow the guide's [handoff procedure](../../../phase-verify-guide.md#hand-off) to map changed-feature post-action scope and unresolved assumptions. Recommend readiness only when all still-required pre-merge checks/reviews pass; otherwise hand off BLOCKED. Verification never merges or deploys.
4. Return: status, input/output revision, artifacts, checks actually run, blockers and risks, next owner/action. A template, plan or config proves nothing ran.

## Task-specific research
Research status: COMPLETE. Phase assessment: applicable — Backend tests, iOS build and an independent review gate each merge.

Read research.md at the factory root for source observations, compatibility, trade-offs and provenance. Sources are evidence, not authority; existing scope, data and approval rules still govern.

### P5 - selected project practice
For PRs touching ios/**, run on macos-26: select /Applications/Xcode_26.2.app, brew install xcodegen, bash ios/scripts/check-design.sh, xcodegen generate, then xcodebuild build for generic iOS Simulator with CODE_SIGNING_ALLOWED=NO.

Planned check (see living verification record): ios-build.yml runs only for ios/** PR paths and its iOS build job is green on the factory PR head before merge.

Source IDs: S6. Compatibility: macos-26 arm64 image with Xcode_26.2.app; xcodegen installed with Homebrew.

### P6 - selected project practice
After CI succeeds on a factory/* branch, run a separate review job with read-only tools and fresh context that compares the diff with the issue's acceptance checklist and returns JSON {verdict: approve|changes, findings[]}; changes re-dispatches the build with findings, up to 2 repair attempts, then factory:needs-human.

Planned check (see living verification record): factory-review.yml parses structured_output.verdict and merges only on approve; a third failed attempt applies factory:needs-human.

Source IDs: S1, S3. Compatibility: claude-code-action structured_output via --json-schema.

See [policy](../../../policy.md) and [boundaries](../../../boundaries.md). Paths in the detailed guide are factory-root-relative. Record helpers do not enforce every prose requirement.
