# Verification plan and evidence

Scaffold/hash checks, a successful build, lint/types, preview status, or test-file existence do not establish application verification. This file contains operator-supplied observations; the offline gate helper executes and attests nothing.

## Map the checks to this stack

Reuse inspected repository scripts, CI jobs, fixtures and test setup. G1 builds/packages the production-equivalent artifact and exercises a critical success path plus an expected failure; G2 chooses the smallest additional suite covering the diff. For CLI/library/data/document projects, use the equivalent installed artifact, import/API, transformation or rendered-output check. A web server or sign-in flow is not universal.

Reconcile tests required for this change against the actual runner collection and final results for the same subject, configuration, projects, filters and intended shards. Distinguish helpers/fixtures and separately run suites from runnable specs. Missing, zero, skipped, interrupted or unexecuted required tests cannot support a pass; a list of collected tests alone is not execution evidence. Record actual scope and counts. See the generated Verify skill for the concrete procedure.

For checks affected by seed or fixture changes, record per-environment data prerequisites and their authorized setup/cleanup. A fresh-seeded CI pass does not establish long-lived target data; when a long-lived target is in scope verify meaningful behavior on a representative state without newly introduced seeds, or use an authorized isolated fixture. Do not reseed production to pass a test. If the required safe data is unavailable, record BLOCKED/NOT RUN rather than weakening the assertion; user-optional checks stay WAIVED.

For greenfield, first design a non-secret representative fixture, production-equivalent preparation, one observable success and one expected-denial/failure assertion, cleanup and concrete invocation using the chosen stack. Add that bounded test implementation task before claiming readiness. Unconfirmed designs are not executable commands and remain NOT RUN/BLOCKED.

## Two stages

Pre-merge readiness needs every still-required pre-merge check PASSED for the exact reviewed revision. G1/G2 default to required, but explicit user waivers are respected and visibly reported, not tests-passed. Future post-merge checks may remain NOT RUN at this point. A blocked diagnostic handoff can always be prepared; it is not release-ready.

After the separately authorized action, a still-required G3 confirms the actual deployed URL or installed/published artifact at the merged revision. If the user made G3 optional, report WAIVED rather than requiring execution or claiming it passed. Report failures or inability to run a required check immediately for the release owner/orchestrator, retain evidence and request the diagnosis/rollback decision within existing authority. An outcome with optional checks is COMPLETED WITH WAIVERS, not a tests-passed claim.

## Recording rules

Keep exactly one row for each gate ID across the record, with its configured stage.
Do not duplicate an acceptance ID to add production observations. Reference the
specific acceptance checks and their evidence from G3, or define a distinct,
reviewed post-action acceptance criterion with its own unique ID and stage rationale.
A cross-reference alone never means the linked check ran or passed; preserve each
observation's exact subject, actual target, result and evidence. The builder's optional
external acceptance-links record can validate traceability without changing readiness.

Optional structured smoke_gates.checks plans supply canonical JSON argv, an
environment label, variable names (never values) and a web/artifact target. Required
PASSED rows must match that command/environment/target; a match is still a supplied
claim, not execution or proof those variables were set. New observations retain the
actual subject. Use reviewed synchronized updates before changing configured plans.
Explicit video triggers create pre-merge V2 for pre_merge_preview and post-merge V1
for post_g3_release. Omitted triggers preserve release-only V1; disabled video adds
neither. Missing/wrong-stage expected rows remain errors even when optional.

Use the generated rows below. A1... tracks acceptance; R1... tracks selected research checks; V1 defaults required when done videos are enabled; users may explicitly waive it, and a required V1 follows G3 unless G3 was explicitly waived. Required extra checks may use X1...; promote permanent requirements into reviewed config/research so removal is detectable. Stage overrides for A/R require an operations check_stages rationale; post-action-only criteria must not be required before their action exists.

Replace a proposed design with the actual inspected command or explicit manual observation procedure. A PASSED record needs concrete environment, exact revision, evidence/artifact reference, actual target, ISO timestamp with timezone and exit status 0 (or manual for a genuinely manual observation). FAILED, BLOCKED or NOT RUN on a still-required check blocks its stage. Missing, malformed and duplicate rows remain errors even for optional defaults; stale or wrong-target evidence cannot satisfy a required check. Re-run after relevant revision/target changes; never fabricate evidence or treat a recorded claim as independently verified.

Expected G1/G2/G3 rows must remain present, but an explicit Required=no/false is a deliberate user waiver and is respected without extra approval. Optional checks are reported WAIVED, not tests-passed. A G3 NOT APPLICABLE record is allowed only for an explicitly accepted no-release scope with rationale in operations; an unresolved target is BLOCKED. Required confirmation for web and non-web releases needs the actual target; an explicit optional confirmation is reported WAIVED. Record statuses separately from authorization.

## Research-derived planned checks
Research status: COMPLETE. Source claims are not independently verified by this helper.

- R1 / P1 (intake): factory.yml declares concurrency group factory with queue: max and a gate step that exits without work when any pickup condition fails; a test issue from the owner is labelled factory:in-progress. - see the living gate record below for current result and evidence.

- R2 / P2 (intake, build): grep finds no github.event.issue.title or github.event.issue.body in .github/workflows/factory*.yml. - see the living gate record below for current result and evidence.

- R3 / P3 (plan): Each factory PR body contains an acceptance checklist and Closes #N, and the issue has a factory plan comment posted before the first commit. - see the living gate record below for current result and evidence.

- R4 / P4 (build): factory.yml build step uses claude_code_oauth_token, omits github_token, sets timeout-minutes 60 and the listed --allowedTools; the resulting PR's CI run starts automatically. - see the living gate record below for current result and evidence.

- R5 / P5 (verify): ios-build.yml runs only for ios/** PR paths and its iOS build job is green on the factory PR head before merge. - see the living gate record below for current result and evidence.

- R6 / P6 (verify): factory-review.yml parses structured_output.verdict and merges only on approve; a third failed attempt applies factory:needs-human. - see the living gate record below for current result and evidence.

- R7 / P7 (release): After a factory merge, a ci.yml run with event workflow_dispatch on main appears and its Deploy API job runs. - see the living gate record below for current result and evidence.

- R8 / P8 (release): factory-review.yml has a migration-guard step that blocks merge on a destructive keyword, and each merged factory PR carries a restore-point comment. - see the living gate record below for current result and evidence.

- R9 / P9 (release): factory-review.yml post-deploy job records the health response for the merged revision and opens factory:incident on failure. - see the living gate record below for current result and evidence.

- R10 / P10 (learn): Every factory-labelled issue has a final outcome comment, and the learning log lists recurring causes with a proposed change. - see the living gate record below for current result and evidence.

## Delivery gate records (required checks start NOT RUN)
| Gate | Stage | Check/design | Environment | Required? | Revision | Result | Evidence | Actual target | Checked at (ISO timezone) | Exit status (0/manual) |
|---|---|---|---|---|---|---|---|---|---|---|
| G1 | pre-merge | CI Backend + data job on the PR head: pnpm install --frozen-lockfile, pnpm typecheck, pnpm test (Workers runtime with local D1); ios-build job for ios/** changes | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| G2 | pre-merge | The build worker adds or updates vitest (backend/test) or Swift tests covering the changed behaviour and names them in the PR body | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| G3 | post-merge | After the main-branch CI run for the merge commit succeeds, GET https://api.eddy.au/v1/health returns {"ok":true} | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| A1 | pre-merge | Each picked issue produces a PR from branch factory/issue-N that references Closes #N, and the CI Backend + data job (pnpm typecheck, pnpm test) passes on its head commit | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| A2 | pre-merge | A PR that touches ios/** passes ios/scripts/check-design.sh and an unsigned iOS Simulator build with Xcode 26.2 on macos-26 before it can merge | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| A3 | pre-merge | A factory PR merges only after an independent Claude review job returns verdict approve, all PR checks are green and the migration guard finds no destructive SQL; otherwise it gets factory:needs-human after at most 2 repair attempts | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| A4 | pre-merge | After a factory merge, the main-branch CI run deploys and GET https://api.eddy.au/v1/health returns {"ok":true}; a failure opens a factory:incident issue and pickup halts until it is closed | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R1 | pre-merge | factory.yml declares concurrency group factory with queue: max and a gate step that exits without work when any pickup condition fails; a test issue from the owner is labelled factory:in-progress. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R2 | pre-merge | grep finds no github.event.issue.title or github.event.issue.body in .github/workflows/factory*.yml. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R3 | pre-merge | Each factory PR body contains an acceptance checklist and Closes #N, and the issue has a factory plan comment posted before the first commit. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R4 | pre-merge | factory.yml build step uses claude_code_oauth_token, omits github_token, sets timeout-minutes 60 and the listed --allowedTools; the resulting PR's CI run starts automatically. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R5 | pre-merge | ios-build.yml runs only for ios/** PR paths and its iOS build job is green on the factory PR head before merge. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R6 | pre-merge | factory-review.yml parses structured_output.verdict and merges only on approve; a third failed attempt applies factory:needs-human. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R7 | post-merge | After a factory merge, a ci.yml run with event workflow_dispatch on main appears and its Deploy API job runs. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R8 | post-merge | factory-review.yml has a migration-guard step that blocks merge on a destructive keyword, and each merged factory PR carries a restore-point comment. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R9 | post-merge | factory-review.yml post-deploy job records the health response for the merged revision and opens factory:incident on failure. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| R10 | post-merge | Every factory-labelled issue has a final outcome comment, and the learning log lists recurring causes with a proposed change. | unconfirmed | yes |  | NOT RUN |  |  |  |  |
| Q1 | pre-merge | Assess the explicitly selected supplied review round for the exact subject and diff artifact | unconfirmed | yes |  | NOT RUN |  |  |  |  |
