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
