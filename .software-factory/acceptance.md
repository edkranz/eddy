# Acceptance criteria

- A1: Each picked issue produces a PR from branch factory/issue-N that references Closes #N, and the CI Backend + data job (pnpm typecheck, pnpm test) passes on its head commit
  Owner: unassigned; status: NOT VERIFIED; evidence: none.
- A2: A PR that touches ios/** passes ios/scripts/check-design.sh and an unsigned iOS Simulator build with Xcode 26.2 on macos-26 before it can merge
  Owner: unassigned; status: NOT VERIFIED; evidence: none.
- A3: A factory PR merges only after an independent Claude review job returns verdict approve, all PR checks are green and the migration guard finds no destructive SQL; otherwise it gets factory:needs-human after at most 2 repair attempts
  Owner: unassigned; status: NOT VERIFIED; evidence: none.
- A4: After a factory merge, the main-branch CI run deploys and GET https://api.eddy.au/v1/health returns {"ok":true}; a failure opens a factory:incident issue and pickup halts until it is closed
  Owner: unassigned; status: NOT VERIFIED; evidence: none.
