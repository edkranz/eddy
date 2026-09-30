# M1b execution log: deviations from the plan

Plan: `docs/superpowers/plans/2026-09-30-m1b-ios-core-logging.md`. Binding overrides: `docs/superpowers/plans/01-reconciliation.md`.

Each entry: task, what differed, why.

## Task 3: `parallettes` in the equipment vocabulary

- **What differed:** `EquipmentCatalog.all` gains `"parallettes"` (between `rings` and `other`). Added `ios/EddyTests/EquipmentCatalogTests.swift` (2 tests) that pins the full vocabulary and the title.
- **Why:** reconciliation R2 adds `parallettes` to the shared vocabulary for M5. The plan predates R2.
