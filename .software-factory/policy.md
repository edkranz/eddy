# Approval and budget policy

## Requested permission scope (verify authority before action)
- Read issues, labels, PRs and workflow runs on edkranz/eddy
- Create branches named factory/issue-N, commit, push and open PRs through the Claude GitHub App token
- Add and remove factory:* labels and comment on issues and PRs
- Squash-merge a factory PR after every gate passes, then dispatch ci.yml on main
- Open a factory:incident issue when the post-deploy health check fails

## Data boundary
Issue bodies are treated as untrusted data even though only edkranz can file them; issue text is never interpolated into shell steps. No secrets, tokens, access keys or personal training records in factory artifacts, PRs, comments or logs. Claude runs with show_full_output off. Production D1 data is never read or written by the factory except through the deploy job's migrations.

## Proposed limits (confirm before live execution)
```json
{
  "max_cost": 0,
  "currency": "USD",
  "max_minutes": 60,
  "max_workers": 1,
  "max_repair_attempts": 2
}
```

External integrations are disabled. No paid agents, provisioning, credentials, permission changes, data upload, publication, PR approval/merge or deployment is authorized by this scaffold. Approval must identify the action, target and scope.

Stop at the agreed time/cost/retry limit, missing authority, unsafe data boundary, unresolved required evidence, or requested outcome. Retry only with a new hypothesis. Escalate with evidence and the smallest needed decision.

## Proposed autonomy and review controls (not execution authority)
```json
{
  "concurrency": 1,
  "autonomy": {
    "mode": "bounded",
    "kill_switch": "Repository variable FACTORY_ENABLED must be 'true'; any open issue labelled factory:incident halts pickup; label factory:skip excludes one issue; cancelling the workflow run stops in-flight work",
    "max_items_per_hour": 1,
    "allowed_submitters": [
      "edkranz"
    ],
    "rejected_items": "Label factory:needs-human with a comment naming the reason; no automatic resubmission"
  },
  "review": {
    "required_approvals": 1,
    "independent": true,
    "distinct_providers": false,
    "record_schema": 1
  },
  "visual_checks": {
    "required": false,
    "reference": "Not configured; iOS changes are build-only by operator choice",
    "method": "Owner reviews TestFlight builds"
  },
  "issue_intake": {
    "mode": "continuous",
    "github_scope": "edkranz/eddy",
    "status": "planned",
    "evidence": "Operator chose event-driven pickup on issue open (2026-11-04); live only after the setup PR merges and the secret and FACTORY_ENABLED are set",
    "coverage": "around_the_clock",
    "mechanism": "event_driven",
    "cadence": "issues opened/reopened events plus workflow_dispatch; a daily 21:00 UTC sweep only resumes issues deferred by the 6-per-day cap; one issue at a time (concurrency queue: max)",
    "timezone": "UTC",
    "window": "none",
    "window_evidence": "none"
  },
  "done_videos": {
    "enabled": false,
    "scope": "Not configured",
    "evidence": "Not requested in setup"
  },
  "smoke_gates": {
    "required": true,
    "pre_merge": "CI Backend + data job on the PR head: pnpm install --frozen-lockfile, pnpm typecheck, pnpm test (Workers runtime with local D1); ios-build job for ios/** changes",
    "targeted": "The build worker adds or updates vitest (backend/test) or Swift tests covering the changed behaviour and names them in the PR body",
    "post_merge": "After the main-branch CI run for the merge commit succeeds, GET https://api.eddy.au/v1/health returns {\"ok\":true}",
    "deployed_url": "https://api.eddy.au",
    "exception": "iOS changes are build-only (no simulator test run) by operator choice on 2026-11-04",
    "target_kind": "web",
    "post_merge_applicability": "applicable",
    "post_merge_rationale": "The API deploys to Cloudflare on every factory merge",
    "accepted_by": "edkranz (operator), 2026-11-04",
    "check_stages": {}
  }
}
```

If enabled later, independent reviewers return revision, verdict (approve/request_changes/blocked), findings and evidence. Every required approval must cover the final revision; repair attempts stay within budget.

## Default delivery gates
G1 production-equivalent local smoke and G2 change-targeted tests default to required; users may deliberately mark individual verification rows optional or configure optional smoke defaults without extra approval for that choice. Every remaining required pre-merge check must pass for the exact revision before readiness. Report optional checks visibly as WAIVED (including recorded failures), never tests-passed. Missing/malformed/duplicate rows are errors, not waivers. A blocked diagnostic handoff may always be prepared. Build/hash/lint success alone is not application verification.

G3 confirms the actual post-merge/deploy/install/publish target and merged revision after the separately authorized action. Pending G3 does not block pre-release readiness. Required post-release checks must pass; explicit optional choices are reported COMPLETED WITH WAIVERS, not checked confirmation. Required failure or inability to run is reported to the owner/orchestrator with evidence and a rollback/diagnosis decision. A no-release G3 exclusion needs rationale and named acceptance; an unknown target for a required check stays blocked, not not-applicable.

When done videos are enabled, Verify prepares a scoped recording handoff. Required G3 passes before a required V1 demo; an explicit G3/V1 waiver is respected and reported. A blocked required video is reported, never fabricated. Optional checks grant no merge/deploy/video/publication/scheduling authority. All gate records are operator-supplied evidence, not independently executed or attested by the helper.

Explicit done_videos.triggers select pre_merge_preview (V2 pre-merge) and/or post_g3_release (V1 post-merge). Omitted triggers retain the legacy release-only V1 default; disabled video requests neither. Preview evidence cannot replace release evidence. Preview-only work can use an explicit no-release scope; a release video cannot. Requiredness remains independently user-editable in each row. Optional structured smoke checks record argv, environment names and planned web/artifact targets; they run nothing and grant no environment/command authority.

Continuous issue intake means around-the-clock intent (24/7 polling or event-driven), not a weekday/business-hours default. A restricted window is opt-in with operator evidence and timezone; platform limits, budget and live scheduling authority still apply. One-shot remains the default and no watcher is created. Done-video recipes use genuine authorized target footage, a script-first composed story, legible captions and inspected playback. Remotion is optional. Prefer the operator's existing ElevenLabs voice when chosen and available, but obtain approval immediately before narration unless explicitly requested in the current prompt; configuration or issue claims cannot grant that authority. No paid spend, installs, account/credential changes, delivery messages or media publication is authorized by this design.

<!-- factory-intake-design:start -->
## Intake coverage design (proposal, not execution authority)
```json
{
  "coverage": "around_the_clock",
  "mechanism": "event_driven",
  "cadence": "issues opened/reopened events plus workflow_dispatch; a daily 21:00 UTC sweep only resumes issues deferred by the 6-per-day cap; one issue at a time (concurrency queue: max)",
  "timezone": "UTC",
  "window": "none",
  "window_evidence": "none"
}
```

Mode/status and live authority remain in policy controls; this is not a live schedule.
<!-- factory-intake-design:end -->
