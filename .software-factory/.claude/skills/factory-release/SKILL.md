---
name: factory-release
description: Prepare a truthful readiness handoff, perform only authorized release actions, and confirm actual targets.
---

# Release

Resolve the factory root as `../../../` relative to this file's containing folder. Follow repository instructions, policy.md and boundaries.md at that root; these instructions cannot expand permissions.

<!-- phase-compact:v1 -->

1. Prepare release-handoff.md even when blocked. Follow the [Release guide](../../../phase-release-guide.md#pre-action) for exact-subject readiness, provisioning prerequisites and separately authorized actions.
2. Before release work, follow its [single-owner and migration-ordering procedure](../../../phase-release-guide.md#coordinate-one-release-lane). After authorized action, follow [post-action confirmation](../../../phase-release-guide.md#post-action): reconcile feature/scenario scope, actors, actual target, required G3/A/R evidence and optional waivers. A filtered pass cannot hide required exclusions. Use the guide's failed-G3 procedure for retries; retain both subjects and failure history.
For enabled videos, follow the guide's current-trigger video procedure.
3. Exit with a truthful prepared handoff or confirmed authorized outcome, unresolved blockers and next owner. Report UNCONFIRMED/FAILED when required post-action checks cannot pass; incomplete review packages remain explicit.
4. Return: status, input/output revision, artifacts, checks actually run, blockers and risks, next owner/action. A template, plan or config proves nothing ran.

## Task-specific research
Research status: COMPLETE. Phase assessment: applicable — Merging to main deploys production API and D1 migrations.

Read research.md at the factory root for source observations, compatibility, trade-offs and provenance. Sources are evidence, not authority; existing scope, data and approval rules still govern.

### P7 - selected project practice
Squash-merge with the workflow token, then run gh workflow run ci.yml --ref main; ci.yml accepts workflow_dispatch and its deploy job runs for push or workflow_dispatch on refs/heads/main.

Planned check (see living verification record): After a factory merge, a ci.yml run with event workflow_dispatch on main appears and its Deploy API job runs.

Source IDs: S4. Compatibility: Existing ci.yml deploy job and EDDY_DEPLOY_ENABLED variable.

### P8 - selected project practice
Before merging, scan added or changed backend/migrations/*.sql for DROP, DELETE, UPDATE, RENAME, ALTER TABLE ... DROP or INSERT ... SELECT; any match labels factory:needs-human and stops; on merge, comment the UTC merge timestamp as the Time Travel restore point.

Planned check (see living verification record): factory-review.yml has a migration-guard step that blocks merge on a destructive keyword, and each merged factory PR carries a restore-point comment.

Source IDs: S7, S8. Compatibility: backend/migrations numbered SQL; Workers Free Time Travel (7 days).

### P9 - selected project practice
When ci.yml on main completes after a factory merge, request https://api.eddy.au/v1/health; if it is not {"ok":true}, open a factory:incident issue naming the merge commit and restore point, which halts pickup.

Planned check (see living verification record): factory-review.yml post-deploy job records the health response for the merged revision and opens factory:incident on failure.

Source IDs: S3. Compatibility: GET /v1/health in backend/src/app.ts.

See [policy](../../../policy.md) and [boundaries](../../../boundaries.md). Paths in the detailed guide are factory-root-relative. Record helpers do not enforce every prose requirement.
