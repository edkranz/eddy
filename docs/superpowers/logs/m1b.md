# M1b execution log: deviations from the plan

Plan: `docs/superpowers/plans/2026-09-30-m1b-ios-core-logging.md`. Binding overrides: `docs/superpowers/plans/01-reconciliation.md`.

Each entry: task, what differed, why.

## Task 3: `parallettes` in the equipment vocabulary

- **What differed:** `EquipmentCatalog.all` gains `"parallettes"` (between `rings` and `other`). Added `ios/EddyTests/EquipmentCatalogTests.swift` (2 tests) that pins the full vocabulary and the title.
- **Why:** reconciliation R2 adds `parallettes` to the shared vocabulary for M5. The plan predates R2.

## Task 5: store file protection pinned to `completeUntilFirstUserAuthentication`

- **What differed:** `EddySchema.makeContainer` now calls `applyFileProtection(at:)` on on-disk stores. It sets `.completeUntilFirstUserAuthentication` on the store directory and on the store, `-wal` and `-shm` files (`EddySchema.storeFileProtection`). Test `EddySchemaTests.storeUsesCompleteUntilFirstUserAuthentication` records the calls through an injectable setter.
- **Why:** reconciliation R7. The plan set no class, so the store relied on the app default, which an app-wide `default-data-protection` entitlement could tighten to `complete` and break M8's locked-phone GTG writes. The simulator has no data protection and reports no protection class, so the test records the calls instead of reading the file attribute. On a device the test also checks the real attribute.
- **Device check:** confirm on a device that the store file reports `NSFileProtectionCompleteUntilFirstUserAuthentication`.

## Task 5: contracts §10 edit keeps the `SyncRegistry` line

- **What differed:** the plan's "replace this block" text for `00-contracts.md` omits the `enum SyncRegistry …` line that sits inside the same fenced block. Only the `protocol SyncRecord` lines were replaced; the `SyncRegistry` line stays, and the deviation note sits under the block.
- **Why:** the plan's replacement text did not match the file byte for byte, and deleting the `SyncRegistry` contract was not intended.

## Test counts differ from the plan's `Expected:` lines

- **What differed:** every full `EddyTests` run reports 3 more tests and 1 more suite than the plan says (final: 137 tests in 35 suites, against the plan's 134 in 34).
- **Why:** the 3 added tests are `EquipmentCatalogTests` (2, R2) and `EddySchemaTests.storeUsesCompleteUntilFirstUserAuthentication` (1, R7). The plan's own interim counts at Tasks 22 and 25 are also inconsistent with its per-task deltas. Every run passed.

## Task 27: the UI test was checked for vacuity

- **What differed:** the end-to-end XCUITest passed on its first run because the features already existed. To prove it can fail, the seeded previous weight was changed for one run (60 → 61 kg). The test failed at the "60 kg × 8" assertion, and the change was then reverted. No code changed.

## Final state

- Contracts §10 command: `** TEST SUCCEEDED **`. 137 unit tests in 35 suites and `LiveWorkoutUITests.testLogRoutineWorkoutEndToEnd` pass. There are zero Swift compiler warnings.
- **Manual or device checks:** the Live Activity (lock screen and Dynamic Island) and the rest notification are only covered through a fake presenter. The store file-protection class needs a device check (R7). The dev sign-in run against `wrangler dev` (plan Task 27 Step 4) needs M1a. Sign in with Apple needs the Apple Developer portal setup (contracts §11).
