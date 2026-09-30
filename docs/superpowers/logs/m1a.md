# M1a execution log: deviations from the plan

Plan: `docs/superpowers/plans/2026-09-30-m1a-backend-foundation.md`. Binding overrides: `01-reconciliation.md`.
Each entry: task, what differed, why.

## Task 10: equipment vocabulary gains `parallettes`

- **What differed:** `data/src/vocab.ts` `EQUIPMENT` includes `parallettes` (before `other`). Added the test
  "equipment vocabulary > includes parallettes" to `data/test/muscles.test.ts`.
- **Why:** reconciliation R2 (binding) adds it for M5's step exercises.

## Test counts

- **What differed:** data reports 40 tests (plan: 39), because of the R2 test above. Backend matches the plan: 126.

## Task 20: actionlint not run

- **What differed:** Step 2 (download actionlint 1.7.12 from GitHub releases and run it) was skipped. The workflow is
  the plan's text verbatim, which the plan reports as actionlint-clean when it was prototyped.
- **Why:** actionlint is not installed here, and downloading and running a release binary was not approved for this
  session. Run `actionlint .github/workflows/ci.yml` (e.g. `brew install actionlint`) to re-check.

## Task 20: contracts §12 lists `parallettes`

- **What differed:** item 3 of the appended §12 includes `parallettes` in the vocabulary.
- **Why:** reconciliation R2.
