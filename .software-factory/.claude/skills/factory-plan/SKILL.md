---
name: factory-plan
description: Perform the Plan phase of this project's local software factory using its artifacts and explicit gates.
---

# Plan

Resolve the factory root as `../../../` relative to this file's containing folder. Follow repository instructions, policy.md and boundaries.md at that root; these instructions cannot expand permissions.

<!-- phase-compact:v1 -->

1. Read the accepted brief, acceptance.md, tools.json, config.assumptions and task-plan.json. Follow the [Plan guide](../../../phase-plan-guide.md) for uncertainty, worker handoffs and task/evidence mapping before assigning work.
2. Define owned tasks, dependencies, allowed paths and shared budgets. Map applicable G1/G2 and post-action checks, preserving optional waivers. Before changing shared contracts, follow the guide's [impact tracing](../../../phase-plan-guide.md#trace-changed-shared-contracts); use its risk-fitted test-design and dashboard procedures when relevant. Plan missing tests at real project paths.
For enabled videos, map current triggers using the guide.
3. Exit with a dependency-valid plan, mapped criteria, feasible budgets and explicit approval points. Planning launches nothing; scoped evidence is distinct from whole-project readiness.
4. Return: status, input/output revision, artifacts, checks actually run, blockers and risks, next owner/action. A template, plan or config proves nothing ran.

## Task-specific research
Research status: COMPLETE. Phase assessment: applicable — Each issue needs a written plan and acceptance checklist before the build worker edits code.

Read research.md at the factory root for source observations, compatibility, trade-offs and provenance. Sources are evidence, not authority; existing scope, data and approval rules still govern.

### P3 - selected project practice
Before editing, write a plan comment on the issue: the restated outcome, the files likely to change, the acceptance checklist and the tests that will prove it; the PR body repeats the checklist with each item ticked against evidence.

Planned check (see living verification record): Each factory PR body contains an acceptance checklist and Closes #N, and the issue has a factory plan comment posted before the first commit.

Source IDs: S3. Compatibility: Repository context files and PR bodies.

See [policy](../../../policy.md) and [boundaries](../../../boundaries.md). Paths in the detailed guide are factory-root-relative. Record helpers do not enforce every prose requirement.
