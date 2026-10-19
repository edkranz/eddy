# Open Issues Batch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close every open issue on `edkranz/eddy` in one branch and one PR:

| Issue | What it asks for |
|---|---|
| #1 - Cloudflare free tier | Nightly snapshots fit Workers Free |
| #16 - Max test reminders | Max-test reminders (GTG part only) |
| #20 - Sticky titles | Large titles stay clear of the top-bar keys |
| #21 - Home protein opens Fuel | Tapping protein on Home opens Fuel |
| #22 - GTG daily set target | GTG shows planned vs still-fit sets |
| #23 - Fuel history | Page back through days in Fuel |
| #24 - Shake to report off by default | Shake to report is off by default; a GTG prompt stays due until answered |
| #25 - Feature suggestions in bug reports | Bug reports can be feature suggestions; GTG days go to Strava |

**Architecture:**
- **Bug reports** gain a `kind`, which runs from the iOS sheet through the backend row to the GitHub labels.
- **GTG day state:**
  - A pure GTG "day state" (due prompt, upcoming prompts, still fit) is added next to the existing on-time schedule on both iOS and the backend.
  - The two implementations are kept in step by the shared fixture `ios/EddyTests/Fixtures/gtg-schedule-cases.json`.
  - Notifications schedule only the due-or-next prompt.
- **Max tests:** a synced `max_test_interval_days` column, plus a due rule on both platforms.
- **GTG days on Strava:** uploaded through a new `strava_gtg_uploads` outbox that shares the existing Strava sender.
- **Fuel** gains day paging, and the protein chart can be tapped.
- **The navigation bar** is opaque paper at the scroll edge.
- **The nightly snapshot** fans out over Cloudflare Queues, one user per invocation.

**Tech Stack:**
- **iOS:** iOS 26, Swift 6 (strict concurrency), SwiftUI, SwiftData, Swift Charts, ActivityKit, Swift Testing + XCTest/XCUITest.
- **Backend:** Cloudflare Workers + Hono + D1 + Queues, zod, Vitest 3 + `@cloudflare/vitest-pool-workers` 0.12.21, `@modelcontextprotocol/sdk`.

**Spec:** [docs/superpowers/specs/2026-10-19-open-issues-batch-design.md](../specs/2026-10-19-open-issues-batch-design.md). **Binding contracts:** [00-contracts.md](./00-contracts.md).

## Global Constraints

- One branch (`claude/open-issues-batch`, already created, spec committed) and **one PR**.
  - The PR body names each issue with its title.
  - It closes #1, #20, #21, #22, #23, #24 and #25.
  - It says "Part of #16 - Max test reminders" rather than closing #16.
- **Issue references in commit messages and the PR body:** the first mention of an issue in each message carries its title or a few describing words, e.g. `(#24 - Shake to report off by default)`. A bare `(#24)` is not allowed. Use the short titles in the Goal table above.
- **iOS tests:** `ios/scripts/test.sh [Target/Suite[/test] ...]`.
  - It runs `ios/scripts/check-design.sh` (Grey Ledger lint), then `xcodegen generate --spec project.yml`, then `xcodebuild test` on **iPhone 17 Pro, iOS 26.2**.
  - The full log goes to `$TMPDIR/eddy-test.log`.
  - New files under `ios/Eddy/`, `ios/Shared/`, `ios/EddyTests/` and `ios/EddyUITests/` are picked up by xcodegen; there are no project edits.
- **Backend tests:** `pnpm -C backend exec vitest run test/<file>`. **Typecheck:** `pnpm -C backend typecheck`.
  - esbuild doesn't type-check, so a missing export fails at runtime as `TypeError: (0 , x) is not a function`.
- **UI test launch arguments:**
  - `-eddy-ui-testing` wipes the `eddy.uitesting` defaults suite.
  - `-eddy-demo-data` seeds demo data.
  - `-eddy-appearance book|light|dark` sets the theme.
  - `-eddy-ui-bug-report` opens the report sheet.
- **Toolbar items** live only in `ios/Eddy/Core/Design/EddyTopBar.swift`. `check-design.sh` must pass.
- **Old app builds keep working.** New request fields are optional with defaults, and new columns have defaults.
- **Migrations:**
  - `0021_bug_report_kind.sql` (A2)
  - `0022_gtg_max_test_interval.sql` (F1)
  - `0023_strava_gtg_uploads.sql` (E1)
  - No migration for J (`idx_recovery_snapshots_user_at` is already UNIQUE).
- **Sync contract version moves 4 → 5** (F4), so a new build re-pulls coach-set `max_test_interval_days`.
- **Values fixed by the spec:**
  - Strava GTG: 60 min grace after the latest window end, 60 s `elapsed_time` per set, `external_id` = `eddy-gtg-YYYY-MM-DD`, `sport_type` "WeightTraining".
  - Max test interval: default 14 days, range 7–60.
  - A past-day food entry is stamped at 12:00 local.
  - Feature reports carry the labels `['enhancement', 'from-app'|'from-mcp']`.
- **Workers Free limits:**
  - 10 ms CPU per invocation
  - 50 D1 queries per invocation (the 15-minute run budgets 48: `QUARTER_HOUR_QUERY_BUDGET`)
  - 50 subrequests
  - 5 cron triggers per account (Eddy uses 2)
  - Queues: 10,000 operations a day, 24 h retention

## Review Focus

1. **A due GTG prompt must be the same on the phone and the server.** Due = the *earliest* delivered unanswered prompt inside the window. Fixture case B ("nothing logged by 10:30") expects `due = 08:00` local. It runs on both sides: C1 (backend) and C2 (iOS).
2. **Ignoring one GTG prompt must not silence the program for good.** Only today goes quiet; each later day still gets its first prompt. Pinned by C3 `aDuePromptHoldsAndOnlyLaterDaysFirstPromptsArePending`.
3. **A GTG window that ends late uploads after local midnight, under the day it ran.** Pinned by E2 `a window that ends late is uploaded after local midnight, under the day it ran` and E5 `waits 60 min after the latest window end, across local midnight`.
4. **Data from before this change must survive.** Pinned by:
   - A2 `rebuilds the issue with the stored kind, and a row from before 0021 is a bug` (a queued report from before 0021)
   - A4 `aDraftFromBeforeKindsStillOpensAsABug` (a saved draft without `kind`)
   - F1 `an omitted column keeps the stored value` (an old build pushing a GTG program without `max_test_interval_days`)
5. **The nightly snapshot must stay idempotent and within budget.** Each snapshot must use the night's slot time, not the consumer's run time, and run at most one engine per invocation. Pinned by:
   - J2 `uses the message's slot time, not the time it runs`
   - J3 `runs one user per invocation and retries the rest`

## Task order

The tracks below are listed in execution order. Within a track, tasks run in sequence.

1. **Bug reports:** A1 → A2 → A3, then A4 → A5 → B1.
2. **GTG day state:**
   - C1, then C2 → C3 → C4 → C5 → C6 (iOS).
   - C7 → C8 → C9 (backend; each one after C1).
3. **Max tests:** F1 → F2 → F3, then F4 → F5 → F6 → F7 → F8. These come after the GTG day-state track, because F2, F3 and F7 extend what C8, C9 and C5 change.
4. **GTG days on Strava:** E1 → E2 → E3 → E4 → E5 → E6 → E7.
5. **Fuel and Home:** G1 → G2 → G3 → G4 → H1. H1 comes after G3, because both write `FuelUITests.swift`.
6. **Sticky titles:** I1 → I2 → I3. This comes after the Fuel and Home track, because I2 may move Fuel's meals row.
7. **Snapshots:** J1, then J2 → J3 → J4 → J5.
8. **Finish:** task Z.

---

## Bug reports (spec §3)

### Task A1: Issue rendering knows the kind and the trigger
**Files:** Modify `backend/src/bug-reports/issue.ts`. Test `backend/test/bug-reports-issue.test.ts`.
**Interfaces:**
- Produces:
  - `export const BUG_REPORT_KINDS = ['bug', 'feature'] as const`
  - `export type BugReportKind = (typeof BUG_REPORT_KINDS)[number]`
  - `ReportForIssue.kind: BugReportKind`
  - `issueLabels(source: 'app' | 'mcp', kind: BugReportKind): string[]`
- `telemetrySummary(source, t)` keeps its signature. Its Source row now comes from `t.trigger`.
- [ ] **Step 1: Write the failing test.** Add `kind: 'bug'` to the `report()` fixture defaults and `trigger: 'shake'` to `appTelemetry`. Then add:
```ts
it('labels a feature suggestion enhancement and names it in the footer', () => {
  const issue = renderIssue(report({ kind: 'feature', telemetry: { trigger: 'settings' } }));
  expect(issue.labels).toEqual(['enhancement', 'from-app']);
  expect(issue.body).toContain('- **Source:** Eddy app (Settings › Report a bug)');
  expect(issue.body).toContain(`<sub>Eddy feature suggestion \`${report().id}\``);
  expect(issue.body).not.toContain('Eddy bug report');
});
it('says how the app report was opened', () => {
  expect(renderIssue(report({ telemetry: { trigger: 'shake' } })).body).toContain('- **Source:** Eddy app (shake to report)');
  expect(renderIssue(report({ telemetry: {} })).body).toContain('- **Source:** Eddy app\n');
  expect(issueLabels('app', 'bug')).toEqual(['bug', 'from-app']);
  expect(issueLabels('mcp', 'feature')).toEqual(['enhancement', 'from-mcp']);
});
```
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/bug-reports-issue.test.ts`. Expected failures:
  - the labels are `['bug','from-app']`
  - the Source line is "(shake to report)" for both `{}` and `settings`
  - the footer still says "Eddy bug report"
- [ ] **Step 3: Implement in `issue.ts`.**
  - `issueLabels(source, kind)` returns `[kind === 'feature' ? 'enhancement' : 'bug', source === 'app' ? 'from-app' : 'from-mcp']`.
  - The Source row reads `t.trigger`:
    - `'shake'` → "Eddy app (shake to report)"
    - `'settings'` → "Eddy app (Settings › Report a bug)"
    - anything else → "Eddy app"
    - MCP is unchanged.
  - The footer reads `Eddy ${kind === 'feature' ? 'feature suggestion' : 'bug report'}`.
  - `renderIssue` passes `report.kind`.
- [ ] **Step 4: Run the test to confirm it passes.** Same command; the whole file passes.
- [ ] **Step 5: Commit.**
  - Files: `backend/src/bug-reports/issue.ts`, `backend/test/bug-reports-issue.test.ts`
  - Message: `feat(backend): render feature suggestions as enhancement issues (#25 - Feature suggestions in bug reports)`

### Task A2: Migration 0021; the route and service store the kind
**Files:**
- Create `backend/migrations/0021_bug_report_kind.sql`.
- Modify `backend/src/bug-reports/service.ts` and `backend/src/bug-reports/routes.ts`.
- Test `backend/test/bug-reports.test.ts`.

**Interfaces:**
- Consumes: `BUG_REPORT_KINDS` and `BugReportKind` (A1).
- Produces:
  - `BugReportInput.kind?: BugReportKind`, defaulting to `'bug'` in `submitBugReport`
  - `Claimed.kind: BugReportKind`
  - `BugReportBody.kind: z.enum(BUG_REPORT_KINDS).default('bug')`
- SQL: `ALTER TABLE bug_reports ADD COLUMN kind TEXT NOT NULL DEFAULT 'bug' CHECK (kind IN ('bug', 'feature'));`. Give the file a header comment saying the cron rebuilds issues from the row.
- [ ] **Step 1: Write the failing tests.** Add `kind: string` to the `Row` interface and `import { uuidv7 } from '../src/lib/ids'`. Then add:
```ts
// in describe('POST /v1/bug-reports')
it('files a feature suggestion with the enhancement label, and stores its kind', async () => {
  const u = await createTestUser();
  const res = await post(ghEnv, u.accessToken, { ...valid, kind: 'feature', telemetry: { trigger: 'settings' } });
  expect(res.status).toBe(201);
  const body = await res.json<{ id: string }>();
  expect(gh.calls[0]!.json.labels).toEqual(['enhancement', 'from-app']);
  expect(gh.calls[0]!.json.body).toContain('- **Source:** Eddy app (Settings › Report a bug)');
  expect(await row(body.id)).toMatchObject({ kind: 'feature' });
});
it('treats a body without kind (older app builds) as a bug, and refuses an unknown kind', async () => {
  const u = await createTestUser();
  const body = await (await post(ghEnv, u.accessToken, valid)).json<{ id: string }>();
  expect(await row(body.id)).toMatchObject({ kind: 'bug' });
  expect(gh.calls[0]!.json.labels).toEqual(['bug', 'from-app']);
  expect((await post(ghEnv, u.accessToken, { ...valid, kind: 'idea' })).status).toBe(400);
});
// in describe('the bug report cron')
it('rebuilds the issue with the stored kind, and a row from before 0021 is a bug', async () => {
  const u = await createTestUser();
  const now = Date.now();
  await submitBugReport(noTokenEnv, u.userId, { source: 'app', kind: 'feature', title: 'Dark chart', description: 'd', telemetry: {} }, now - 60_000);
  const legacy = uuidv7(now - 50_000);
  await env.DB.prepare(
    `INSERT INTO bug_reports (id, user_id, source, title, description, telemetry, status, attempts, next_attempt_at, created_at)
     VALUES (?, ?, 'app', 'Old crash', 'It crashed', '{}', 'queued', 0, ?, ?)`,
  ).bind(legacy, u.userId, now - 50_000, new Date(now - 50_000).toISOString()).run();
  await onlyDue(u.userId);
  expect(await runBugReportCron(ghEnv, now)).toEqual({ posted: 2, failed: 0 });
  expect(gh.calls.map((c) => [c.json.title, c.json.labels])).toEqual([
    ['Dark chart', ['enhancement', 'from-app']], ['Old crash', ['bug', 'from-app']],
  ]);
  expect(gh.calls[1]!.json.body).toContain(`Eddy bug report \`${legacy}\``);
});
```
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/bug-reports.test.ts`. Expected failures:
  - `row.kind` is undefined
  - `kind: 'idea'` returns 201
  - the feature report is labelled `['bug','from-app']`

  The route is a plain `z.object`, so today an unknown key is dropped rather than rejected.
- [ ] **Step 3: Implement.**
  - Add the single `ALTER`.
  - `submitBugReport`: add `kind` to the INSERT (`input.kind ?? 'bug'`) and to `ReportForIssue`.
  - Add `kind` to the cron's `UPDATE … RETURNING` list and to `Claimed`.
  - Add `kind` to `BugReportBody`.
  - Update the route's doc comment to `{title, description, telemetry, kind?}`.
- [ ] **Step 4: Run the tests to confirm they pass.** `pnpm -C backend exec vitest run test/bug-reports.test.ts test/schema.test.ts test/account-data.test.ts && pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Files: the migration, `service.ts`, `routes.ts`, `bug-reports.test.ts`
  - Message: `feat(backend): store a bug report's kind and accept it from the app (#25 - Feature suggestions in bug reports)`

### Task A3: MCP `report_bug` takes `kind`
**Files:** Modify `backend/src/mcp/tools/bug-reports.ts` and `docs/claude-setup.md` (around line 128). Test `backend/test/mcp-bug-report-tools.test.ts`.
**Interfaces:**
- Consumes: `BUG_REPORT_KINDS` (A1) and `BugReportInput.kind` (A2).
- Produces: `ReportBugInput.kind: z.enum(BUG_REPORT_KINDS).optional().describe('"feature" for a suggestion: something Eddy could do but doesn\'t. Default "bug".')`.
- [ ] **Step 1: Write the failing test.**
```ts
it('files a feature suggestion as an enhancement, and refuses an unknown kind', async () => {
  const bodies = fakeGitHub();
  const { userId } = await createTestUser(env);
  const client = await connectDirectWith(userId, ghEnv, createExecutionContext());
  const out = await callJson<{ id: string; status: string }>(client, 'report_bug', {
    title: 'Four-week protein average', description: 'get_protein_summary could return a 28-day average.', kind: 'feature',
  });
  expect(out.status).toBe('posted');
  expect(bodies[0]!.labels).toEqual(['enhancement', 'from-mcp']);
  expect(bodies[0]!.body).toContain('Eddy feature suggestion');
  expect(await env.DB.prepare('SELECT kind FROM bug_reports WHERE id = ?').bind(out.id).first()).toEqual({ kind: 'feature' });
  expect(await callError(client, 'report_bug', { title: 't', description: 'y', kind: 'idea' })).toMatch(/kind/);
  await client.close();
});
```
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/mcp-bug-report-tools.test.ts`. Expected: the strict tool schema rejects `kind`, or the labels come back `['bug','from-mcp']`.
- [ ] **Step 3: Implement.**
  - Add the field and pass `kind: args.kind` to `submitBugReport`.
  - Add one sentence to the tool description: "Also takes feature suggestions: set kind to \"feature\"."
  - Change the docs line to "files a bug or a feature suggestion".
- [ ] **Step 4: Run the test to confirm it passes.** Same command, then `pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Files: the three files above
  - Message: `feat(mcp): report_bug accepts kind "feature" (#25 - Feature suggestions in bug reports)`

### Task A4: iOS request and model carry the kind
**Files:** Modify `ios/Eddy/Core/API/BugReportService.swift` and `ios/Eddy/Features/BugReport/BugReportModel.swift`. Test `ios/EddyTests/BugReportTests.swift`.
**Interfaces:** Produces:
- In BugReportService.swift: `enum BugReportKind: String, Codable, Sendable, CaseIterable { case bug, feature }`.
- `BugReportRequest.kind: BugReportKind = .bug`, declared after `telemetry` so existing memberwise calls still compile.
- `BugReportModel.kind: BugReportKind`.
- `BugReportModel.Draft.kind: BugReportKind`. Draft gets a custom `init(from:)` that uses `decodeIfPresent` and falls back to `.bug`; encoding stays synthesized.
- An `extension BugReportKind` in BugReportModel.swift:

  | Property | `.bug` | `.feature` |
  |---|---|---|
  | `choiceTitle` | "Bug" | "Feature suggestion" |
  | `navigationTitle` | "Report a bug" | "Suggest a feature" |
  | `detailsHeading` | "What happened" | "What would you like?" |
  | `placeholder` | "What went wrong, and what you expected" | "What you'd like Eddy to do, and why" |
- [ ] **Step 1: Write the failing tests.**
```swift
// BugReportRequestTests
@Test func bodyCarriesTheKind() throws {
    let feature = BugReportRequest(title: "Dark chart", description: "d", telemetry: telemetry(), kind: .feature)
    let object = try #require(try JSONSerialization.jsonObject(with: feature.body()) as? [String: Any])
    #expect(object["kind"] as? String == "feature")
    let bug = BugReportRequest(title: "t", description: "d", telemetry: telemetry())
    #expect((try JSONSerialization.jsonObject(with: bug.body()) as? [String: Any])?["kind"] as? String == "bug")
}
// BugReportModelTests
@Test func theKindIsSentAndKeptWithTheDraft() async throws {
    let defaults = makeDefaults()
    let api = MockBugReportAPI(error: APIError.transport("offline"))
    let model = BugReportModel(telemetry: telemetry(), api: api, defaults: defaults)
    #expect(model.kind == .bug)
    model.kind = .feature
    model.details = "Show a four-week protein average"
    model.saveDraft()
    let reopened = BugReportModel(telemetry: telemetry(), api: api, defaults: defaults)
    #expect(reopened.kind == .feature)
    await api.set(error: nil)
    await reopened.send()
    #expect(try #require(await api.sent.last).kind == .feature)
}
@Test func aDraftFromBeforeKindsStillOpensAsABug() {
    let defaults = makeDefaults()
    defaults.set(Data(#"{"title":"Timer","description":"It froze"}"#.utf8), forKey: BugReportModel.draftKey)
    let model = BugReportModel(telemetry: telemetry(), api: MockBugReportAPI(), defaults: defaults)
    #expect(model.title == "Timer")
    #expect(model.details == "It froze")
    #expect(model.kind == .bug)
}
@Test func copyFollowsTheKind() {
    #expect(BugReportKind.allCases.map(\.choiceTitle) == ["Bug", "Feature suggestion"])
    #expect(BugReportKind.bug.navigationTitle == "Report a bug")
    #expect(BugReportKind.feature.navigationTitle == "Suggest a feature")
    #expect(BugReportKind.bug.detailsHeading == "What happened")
    #expect(BugReportKind.feature.detailsHeading == "What would you like?")
}
```
- [ ] **Step 2: Run the tests to confirm they fail.** `ios/scripts/test.sh EddyTests/BugReportRequestTests EddyTests/BugReportModelTests`. Expected: build failure, "cannot find 'BugReportKind' in scope".
- [ ] **Step 3: Implement.**
  - `BugReportModel.init` reads `draft?.kind ?? .bug`.
  - `saveDraft()` writes `kind`.
  - `send()` builds `BugReportRequest(title:description:telemetry:kind: kind)`.
  - Add the copy extension.
- [ ] **Step 4: Run the tests to confirm they pass.** Same command.
- [ ] **Step 5: Commit.**
  - Files: the three files above
  - Message: `feat(ios): bug reports carry a bug or feature kind (#25 - Feature suggestions in bug reports)`

### Task A5: Kind picker on the sheet, and the UI-test fake
**Files:** Modify `ios/Eddy/Features/BugReport/BugReportView.swift` and `ios/Eddy/Core/API/BugReportService.swift` (`UITestBugReportService`). Create and test `ios/EddyUITests/BugReportUITests.swift`.
**Interfaces:**
- Consumes: the A4 names.
- Produces:
  - `UITestBugReportService` answers a `.feature` request with issue #43 (`…/issues/43`); `.bug` still gets #42.
  - A first form section: `EddyChips(options: BugReportKind.allCases, selection: $model.kind) { $0.choiceTitle }`.
- [ ] **Step 1: Write the failing test.**
```swift
@MainActor
final class BugReportUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testFeatureSuggestionChangesTheSheetAndSendsAsAFeature() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-ui-bug-report"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Report a bug"].waitForExistence(timeout: 10))
        app.buttons["Feature suggestion"].tap()
        XCTAssertTrue(app.navigationBars["Suggest a feature"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["What would you like?"].exists)
        let details = app.descendants(matching: .any).matching(identifier: "bugReportDescription").firstMatch
        details.tap()
        details.typeText("A four-week protein average")
        app.buttons["sendBugReport"].tap()
        XCTAssertTrue(app.staticTexts["Issue #43"].waitForExistence(timeout: 5))
    }
}
```
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyUITests/BugReportUITests`. Expected: there is no "Feature suggestion" button.
- [ ] **Step 3: Implement.**
  - Put the chips section first.
  - Use `.navigationTitle(model.kind.navigationTitle)`, `EddyListSection(model.kind.detailsHeading)` and the placeholder `model.kind.placeholder`.
  - Add `.onChange(of: model.kind) { model.saveDraft() }`.
  - The telemetry footer and "What's sent" stay for both kinds.
  - Branch the fake on `request.kind`.
- [ ] **Step 4: Run the test to confirm it passes.** Same command, then `bash ios/scripts/check-design.sh`.
- [ ] **Step 5: Commit.**
  - Files: the three files above
  - Message: `feat(ios): choose Bug or Feature suggestion on the report sheet (#25 - Feature suggestions in bug reports)`

### Task B1: Shake to report is off by default
**Files:**
- Modify `ios/Eddy/Core/Diagnostics/BugReporter.swift` (doc comment near line 5; lines 16–18).
- Modify `ios/Eddy/Features/Settings/SettingsView.swift` (lines 17–18).
- Test `ios/EddyTests/BugReportTests.swift` and `ios/EddyUITests/BugReportUITests.swift`.

**Interfaces:** `BugReporter.shakeEnabled(_ defaults: UserDefaults) -> Bool` keeps its signature but returns `false` when the key is unset.
- [ ] **Step 1: Write the failing tests.** In `TelemetryCaptureTests.capturesTheLiveWorkoutAndSync`, change line 298 to `#expect(!captured.settings.shakeToReport)`. Then add:
```swift
@MainActor
struct ShakeSettingTests {
    @Test func shakeIsOffUntilTurnedOnAndAStoredChoiceStays() {
        let defaults = makeDefaults()
        #expect(BugReporter.shakeEnabled(defaults) == false)
        defaults.set(true, forKey: BugReporter.shakeKey)
        #expect(BugReporter.shakeEnabled(defaults) == true)
        defaults.set(false, forKey: BugReporter.shakeKey)
        #expect(BugReporter.shakeEnabled(defaults) == false)
    }
}
// BugReportUITests
func testShakeToReportIsOffOnAFreshInstall() {
    let app = XCUIApplication()
    app.launchArguments = ["-eddy-ui-testing"]
    app.launch()
    let settings = app.buttons["openSettings"].firstMatch
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
    settings.tap()
    let toggle = app.switches["shakeToReport"].firstMatch
    for _ in 0..<8 where !toggle.isHittable { app.swipeUp() }
    XCTAssertEqual(toggle.value as? String, "0")
}
```
- [ ] **Step 2: Run the tests to confirm they fail.** `ios/scripts/test.sh EddyTests/ShakeSettingTests EddyTests/TelemetryCaptureTests EddyUITests/BugReportUITests/testShakeToReportIsOffOnAFreshInstall`. Expected: `shakeEnabled` returns true, and the toggle reads "1".
- [ ] **Step 3: Implement.**
  - Change `?? true` to `?? false`.
  - Change `@AppStorage(BugReporter.shakeKey) private var shakeToReport = false`.
  - Change both doc comments to "off by default".
- [ ] **Step 4: Run the tests to confirm they pass.** Same command.
- [ ] **Step 5: Commit.**
  - Files: the four files above
  - Message: `fix(ios): shake to report is off by default (#24 - Shake to report off by default)`

---

## GTG: planned vs still fit, and a due prompt that holds (spec §4)

Time anchors:
- **Fixture day:** Wed 2026-10-07, Sydney AEDT (+11). 08:00 local is `2026-10-06T21:00Z`.
- **Existing iOS and engine tests:** Fri 2026-10-02, AEST (+10). 09:00 local is `2026-10-01T23:00Z`.

The fixture's `prompts`/`day` keys stay the **on-time projection**, so `NotificationScheduler.prompts` and `gtgPromptTimes` don't change.

**Decisions this track makes (each one is pinned by a test):**
1. **Which prompt is due.** Due = the **earliest** delivered projected prompt in (latest answer, now], and only while now ≤ window end.
2. **stillFit.**
   - While a prompt is due: re-anchor with a synthetic *done* answer at `now`. stillFit = 1 + the re-anchored prompts after now.
   - Otherwise: stillFit = the projection's prompts after now.
   - Both are capped at `max(0, planned − done)`.
   - Holds and pauses don't lower stillFit.
3. **Notifications.** At most one prompt per program per local day.
   - Today gets none while a prompt is due.
   - Each later day in the horizon gets its first deliverable prompt.
   - Snooze follows the same rule.
4. **Holds and workouts.** A hold that starts *after* a prompt was delivered doesn't clear it. An open workout makes today's prompts undelivered.
5. **MCP `next_prompt_at`** is unchanged.

### Task C1: Backend GTG day state, and the shared fixture cases
**Files:**
- Modify `backend/src/engine/gtg-schedule.ts` (add after `gtgDaySchedule`, around line 125).
- Modify `ios/EddyTests/Fixtures/gtg-schedule-cases.json` (append 6 cases).
- Test `backend/test/gtg-schedule.test.ts` (the fixture `describe`, lines 12–56).

**Interfaces:**
- Consumes: `gtgDaySchedule`, `GtgAnswer`, `GtgScheduleProgram`, `planStartEpoch`.
- Produces:
```ts
export interface GtgDayState {
  schedule: GtgDaySchedule;   // on-time projection, unchanged
  due: number | null;         // held prompt
  upcoming: number[];         // > now; re-anchored at now while due
  planned: number; done: number; stillFit: number;
  short: number;              // re-anchored short while due
}
export function gtgDeliveredOutsidePause(pausedUntil: number | null | undefined): (t: number) => boolean;
export function gtgDayState(program: GtgScheduleProgram, date: string, tz: string, answers: readonly GtgAnswer[],
  now: number, isDelivered?: (t: number) => boolean): GtgDayState;   // default: () => true
```
- [ ] **Step 1: Write the failing test.** Append the 6 cases below. Each uses:
  - timezone `Australia/Sydney`
  - program `{window_start:"08:00", window_end:"16:00", interval_min:60, weekdays:[1..7], min_spacing_min:30}`, in the mode noted
  - `from "2026-10-06T13:00:00.000Z"`, `to "2026-10-07T13:00:00.000Z"`, `day.date "2026-10-07"`
  - a new `states: [{now, due, upcoming, planned, done, still_fit, short}]`

  Instants are on 2026-10-07 (Z) unless prefixed `10-06`.

  | Case | Setup | `prompts` | `day` (target/done/short) | `states` |
  |---|---|---|---|---|
  | **A.** "rest: a late first set at 10:30 (the issue's example): 9 planned, 5 still fit" | sets `[{at:"2026-10-06T23:30:00.000Z",status:"done"}]` | `00:30, 01:30, 02:30, 03:30, 04:30` | 9/1/0 | **now `10-06T23:31`:** due null, upcoming = the 5 prompts, planned 9, done 1, still_fit **5**, short 0.<br>**now `00:45`:** due `00:30`, upcoming `01:45, 02:45, 03:45, 04:45`, still_fit 5. |
  | **B.** "rest: nothing logged by 10:30, the 08:00 prompt is still due and the rest re-anchors to now" | sets [] | grid `10-06T21:00 … 05:00` (9) | 9/0/0 | **now `10-06T20:30`:** due null, upcoming all 9, still_fit 9.<br>**now `10-06T23:30`:** due `10-06T21:00`, upcoming `00:30, 01:30, 02:30, 03:30, 04:30`, still_fit **6**. |
  | **C.** "rest: a due prompt at the window end closes with the window" | sets `[{at:"2026-10-07T03:00:00.000Z",status:"done"}]` | `04:00, 05:00` | 9/1/0 | **now `04:59`:** due `04:00`, upcoming [], still_fit 1.<br>**now `05:01`:** due null, upcoming [], still_fit 0. |
  | **D.** "rest: a prompt skipped by a pause is never due, the first delivered one is" | `program.paused_until "2026-10-06T22:30:00.000Z"`, sets [] | `10-06T23:00, 00:00 … 05:00` (7) | 9/0/0 | **now `10-06T22:15`:** due null, upcoming the 7, still_fit 7.<br>**now `10-06T23:30`:** due `10-06T23:00`, upcoming `00:30 … 04:30` (5), still_fit 6. |
  | **E.** "fit_window: a due prompt late in the day, still fit = planned − done − short" | mode fit_window, sets `[{at:"2026-10-06T21:00:00.000Z",status:"done"}]` | `10-06T22:00, 10-06T23:00, 00:00, 01:00, 02:00, 03:00, 04:00, 05:00` | 9/1/0 | **now `10-06T21:30`:** due null, upcoming the 8, still_fit 8, short 0.<br>**now `03:10`:** due `10-06T22:00`, upcoming `03:40, 04:10, 04:40`, still_fit **4**, short **4**. |
  | **F.** "rest: sets bunched early, still fit never passes planned − done" | sets done at `10-06T21:00`, `21:01`, `21:02` | `10-06T22:02, 10-06T23:02, 00:02, 01:02, 02:02, 03:02, 04:02` | 9/3/0 | **now `10-06T21:03`:** due null, upcoming the 7, still_fit **6**. |

  In the backend runner, extend `Case` with `states?`. For each state, strip `now` before comparing:
```ts
const now = Date.parse(s.now); const date = localDateOf(now, c.timezone);
const st = gtgDayState(engineProgram(c), date, c.timezone,
  engineSets(c).filter(x => x.programId === 'p1' && x.at <= now && localDateOf(x.at, c.timezone) === date),
  now, gtgDeliveredOutsidePause(engineProgram(c).pausedUntil));
expect({ due: st.due === null ? null : iso(st.due), upcoming: st.upcoming.map(iso), planned: st.planned,
  done: st.done, still_fit: st.stillFit, short: st.short }).toEqual({ ...s, now: undefined });
```
  Add `'due'`, `'still fit'` and `'10:30'` to the coverage-words list.
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/gtg-schedule.test.ts`. Expected: the 6 new cases fail with `TypeError: (0 , gtgDayState) is not a function`, and the existing cases pass.
- [ ] **Step 3: Implement `gtgDayState` and `gtgDeliveredOutsidePause`.** Compose `gtgDaySchedule` twice; there's no new spacing algorithm:
```ts
const schedule = gtgDaySchedule(program, date, tz, answers);
if (schedule.target === 0) return EMPTY_STATE;
const close = planStartEpoch(date, program.windowEnd, tz);
const latest = answers.length ? Math.max(...answers.map(a => a.at)) : -Infinity;
const due = now <= close ? schedule.prompts.find(p => p <= now && p > latest && isDelivered(p)) ?? null : null;
const re = due === null ? schedule : gtgDaySchedule(program, date, tz, [...answers, { at: now, status: 'done' }]);
const upcoming = re.prompts.filter(p => p > now);
const stillFit = Math.min((due === null ? 0 : 1) + upcoming.length, Math.max(0, schedule.target - schedule.done));
return { schedule, due, upcoming, planned: schedule.target, done: schedule.done, stillFit, short: re.short };
```
  Add a line to the file's header comment saying the day state (due, still fit) is shared too.
- [ ] **Step 4: Run the tests to confirm they pass.** Run the same command. Then run `ios/scripts/test.sh EddyTests/GTGScheduleTests`, which still passes because iOS ignores `states` until C2.
- [ ] **Step 5: Commit.**
  - Files: `backend/src/engine/gtg-schedule.ts`, `backend/test/gtg-schedule.test.ts`, `ios/EddyTests/Fixtures/gtg-schedule-cases.json`
  - Message: `feat(backend): GTG day state: a due prompt holds, and how many sets still fit (#22 - GTG daily set target)`

### Task C2: iOS GTG day state, run against the shared fixture
**Files:**
- Modify `ios/Eddy/Core/GTG/GTGSchedule.swift`: a new struct after `GTGDaySchedule` (line 24) and a new function after `day(...)` (line 107).
- Modify `ios/Eddy/Core/GTG/GTGStats.swift`: after `daySchedule` (line 112).
- Modify `ios/Eddy/Core/GTG/NotificationScheduler.swift`: in the `isHeld` extension (line 134).
- Test `ios/EddyTests/GTGScheduleTests.swift`.

**Interfaces:**
- Consumes: `GTGSchedule.day`, `NotificationScheduler.isHeld`, `PlanTime.instant`.
- Produces:
```swift
struct GTGDayState: Equatable, Sendable {
    var schedule: GTGDaySchedule; var due: Date?; var upcoming: [Date]; var stillFit: Int; var short: Int
    var planned: Int { schedule.target }; var done: Int { schedule.done }
    static let empty: GTGDayState
}
static func GTGSchedule.dayState(_ program: GTGProgramSnapshot, day: Date, calendar: Calendar, answers: [GTGSetSnapshot],
                                 now: Date, isDelivered: (Date) -> Bool = { _ in true }) -> GTGDayState
static func NotificationScheduler.isDelivered(_ program: GTGProgramSnapshot, at fire: Date,
                                              holds: [UUID: [DateInterval]], suppressUntil: Date?) -> Bool
static func GTGStats.dayState(_ program: GTGProgramSnapshot, sets: [GTGSetSnapshot], now: Date, timeZone: TimeZone,
                              holds: [UUID: [DateInterval]] = [:], suppressUntil: Date? = nil) -> GTGDayState
```
`isDelivered` is `(suppressUntil.map { fire >= $0 } ?? true) && !isHeld(...)`, the same filter `prompts` already applies.
- [ ] **Step 1: Write the failing test.**
  - Add to `Case`: `struct State: Decodable { let now: String; let due: String?; let upcoming: [String]; let planned, done, still_fit, short: Int }` and `let states: [State]?`.
  - In `matchesTheServerFixtures`, check each state:
```swift
let s = GTGStats.dayState(Self.snapshot(c), sets: try Self.sets(c).filter { $0.at <= now }, now: now, timeZone: tz)
#expect(s.due.map(ISO8601.string(from:)) == state.due, "\(c.name)")
#expect(s.upcoming.map(ISO8601.string(from:)) == state.upcoming, "\(c.name)")
#expect([s.planned, s.done, s.stillFit, s.short] == [state.planned, state.done, state.still_fit, state.short], "\(c.name)")
```
  - Add a new test, `@Test func dueSkipsHeldAndSuppressedPrompts()`: program Fri 09:00–17:00 every 60 min, rest mode, Sydney, no sets.
    - With `holds: [id: [DateInterval(start: utc("2026-10-01T22:30:00Z"), end: utc("2026-10-01T23:30:00Z"))]]` and now `utc("2026-10-01T23:45:00Z")`: `due == nil`, `upcoming.count == 8`, `stillFit == 8`.
    - With `suppressUntil: utc("2026-10-02T14:00:00Z")` and now `utc("2026-10-02T00:30:00Z")`: `due == nil`, `stillFit == 7`.
    - With no holds and the same now: `due == utc("2026-10-01T23:00:00Z")`, `stillFit == 7`.
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyTests/GTGScheduleTests`. Expected: `type 'GTGStats' has no member 'dayState'`.
- [ ] **Step 3: Implement `GTGSchedule.dayState`.** Follow the same steps as C1 Step 3:
  - `close` is `PlanTime.instant(date:startTime: windowEnd, timeZone:)`. If it is nil, nothing is due.
  - The synthetic answer is `GTGSetSnapshot(programId: program.id, reps: 0, status: .done, at: now)`.
  - Add the `GTGStats.dayState` wrapper. It filters to `program.id` and today's local date, as `daySchedule` does.
  - Add `NotificationScheduler.isDelivered`, and make `prompts(...)` (lines 106–107) call it. There's no behaviour change.
- [ ] **Step 4: Run the test to confirm it passes.** Same command.
- [ ] **Step 5: Commit.**
  - Files: the four files above
  - Message: `feat(ios): GTG day state: a due prompt holds, and how many sets still fit (#22 - GTG daily set target)`

### Task C3: iOS notifications schedule only the due-or-next prompt
**Files:**
- Modify `ios/Eddy/Core/GTG/NotificationScheduler.swift`: a new `deliverable` next to `prompts`, and `snoozeFireDate` (line 143) uses it.
- Modify `ios/Eddy/Core/GTG/GTGNotificationService.swift`: lines 189–192 use `deliverable`.
- Tests:
  - `ios/EddyTests/Notifications/GTGAdaptiveRescheduleTests.swift`
  - `ios/EddyTests/Notifications/GTGHoldPlannerTests.swift` (`GTGSnoozeTests`)
  - `ios/EddyTests/GTGScheduleInputTests.swift`
  - `ios/EddyTests/Notifications/GTGRestDayTests.swift`
  - `ios/EddyTests/NotificationSchedulerTests.swift`

**Interfaces:**
- Consumes: `GTGSchedule.dayState`, `NotificationScheduler.isDelivered`.
- Produces: `static func NotificationScheduler.deliverable(for programs: [GTGProgramSnapshot], from now: Date, timeZone: TimeZone, horizon: TimeInterval = horizon, limit: Int = maxGTGRequests, suppressUntil: Date? = nil, holds: [UUID: [DateInterval]] = [:], sets: [GTGSetSnapshot] = []) -> [GTGPrompt]`.
  - It returns one prompt per program per local day: the first `upcoming` prompt where `isDelivered` holds and that is before `now + horizon`.
  - It returns nothing for a day where `dayState.due != nil`.
  - Prompts are merged per instant, with the same early exit as `prompts`.
  - `prompts` stays the full projection.
- [ ] **Step 1: Write the failing test.**
  - New `GTGAdaptiveRescheduleTests.aDuePromptHoldsAndOnlyLaterDaysFirstPromptsArePending` (setUp: rest mode, no sets):
    - `reschedule(now: minutes(after: wedNine, 31))` gives `fireDates(center) == [utc("2026-10-07T22:00:00Z"), utc("2026-10-08T22:00:00Z"), utc("2026-10-09T22:00:00Z")]`.
    - Insert a done set at `+40`, then `reschedule(now: +41)` gives `[utc("2026-10-06T23:40:00Z"), utc("2026-10-07T22:00:00Z"), utc("2026-10-08T22:00:00Z"), utc("2026-10-09T22:00:00Z")]`.
  - Update `aSetLoggedLateMovesTheNextPromptAndItsPromptAt`:
    - The first reschedule, at `minutes(after: wedNine, -1)`, gives `fireDates.first == wedNine`.
    - After the 09:30 set, at 09:31, `dates == [utc("2026-10-06T23:30:00Z"), utc("2026-10-07T22:00:00Z"), utc("2026-10-08T22:00:00Z"), utc("2026-10-09T22:00:00Z")]`.
    - Keep the `promptAt` check.
  - Update `aSetPulledBySyncRespacesAFitTheWindowProgram` to `today == [utc("2026-10-06T23:04:00Z")]`.
  - New `NotificationSchedulerTests.deliverableMergesAndHonoursHolds`: programs A and B, both 09:00–17:00 every 60 min, Sydney, now `utc("2026-10-06T21:00:00Z")`, horizon 86_400.
    - With no holds: `[GTGPrompt(fireDate: utc("2026-10-06T22:00:00Z"), programIDs: [A, B].sorted { $0.uuidString < $1.uuidString })]`.
    - With A held over `[2026-10-06T21:30Z, 22:30Z)`: `[(22:00Z, [B]), (23:00Z, [A])]`.
  - New `GTGSnoozeTests.aDuePromptsSnoozeIsNotBlockedByTheOnTimeProjection`: now `utc("2026-10-04T23:45:00Z")`, no sets, gives `== now.addingTimeInterval(900)`.
  - Update `skippedWhenARegularPromptComesWithinSnoozePlusFive`: pass `sets: [done at utc("2026-10-04T23:00:00Z")]`. It is still `== nil`.
  - Update the budget test: insert **20** programs with `windowStart` "06:00" through "06:19", end "22:00", interval 15. It gives `gtgIDs.count == NotificationScheduler.budget(otherPending: 10)`, which is 50.
  - Update `GTGRestDayTests`: `now` becomes `utc("2026-10-01T22:30:00Z")`, and the literals at lines 46 and 67 become `utc("2026-10-01T23:00:00Z")`.
- [ ] **Step 2: Run the tests to confirm they fail.** `ios/scripts/test.sh EddyTests/NotificationSchedulerTests EddyTests/GTGAdaptiveRescheduleTests EddyTests/GTGSnoozeTests EddyTests/GTGScheduleInputTests EddyTests/GTGRestDayTests`. Expected: `no member 'deliverable'`.
- [ ] **Step 3: Implement `deliverable`.**
  - Loop over days as `prompts` does. For each program, call `GTGSchedule.dayState(..., now: now, isDelivered: { isDelivered(program, at: $0, holds:, suppressUntil:) })`.
  - Switch `GTGNotificationService.performReschedule` and `snoozeFireDate` over to `deliverable`.
  - Update their doc comments: "no new countdown while a prompt is due".
- [ ] **Step 4: Run the tests to confirm they pass.** Same command.
- [ ] **Step 5: Commit.**
  - Files: the seven files above
  - Message: `fix(ios): a GTG prompt you haven't answered stays the only one pending (#24 - GTG prompt stays due)`

### Task C4: iOS today status knows "due" and "nothing more fits"
**Files:**
- Modify `ios/Eddy/Core/GTG/GTGStats.swift`:
  - `GTGTodayStatus` (lines 23–32)
  - `nextPrompt` (63–68)
  - `today` (75–88)
  - the `GTGScheduleInput` extension (135–156)
  - Delete `isDone(_:now:)` (92–94).
- Test `ios/EddyTests/GTGTodayStatusTests.swift` and `ios/EddyTests/GTGTodayCardTests.swift`.

**Interfaces:**
- Consumes: `deliverable`, `GTGStats.dayState`.
- Produces:
  - `GTGTodayStatus.dueSince: Date? = nil`, declared right after `nextPrompt`.
  - `isDone` is true when every running program has `stillFit == 0`.
  - `nextPrompt` is `deliverable(limit: 1)` up to the end of today.
  - `GTGStats.nextPrompt` is `deliverable` with an 8-day lookahead.
  - `func GTGScheduleInput.dayStates(now: Date, programIds: Set<UUID>? = nil) -> [UUID: GTGDayState]`, with the same holds and workout suppression as `today`.
- [ ] **Step 1: Write the failing test.** In `GTGTodayStatusTests`, the program is Fri 09:00–17:00 every 60 min.
  - New `aDuePromptHoldsUntilAnswered`:
    - At `utc("2026-10-02T00:30:00Z")` with no sets: `dueSince == utc("2026-10-01T23:00:00Z")`, `nextPrompt == nil`, and `!isDone`.
    - At `01:59Z`: the same `dueSince`.
    - With a set at `02:00Z` and now `02:01Z`: `== GTGTodayStatus(nextPrompt: utc("2026-10-02T03:00:00Z"), isDone: false)`.
  - New `aDuePromptClosesWithTheWindow`, with a set at `05:00Z`:
    - Now `06:30Z`: `== GTGTodayStatus(nextPrompt: nil, dueSince: utc("2026-10-02T06:00:00Z"), isDone: false)`.
    - Now `07:01Z`: `== GTGTodayStatus(nextPrompt: nil, isDone: true, targetMet: false)`.
  - New `aPromptInsideAHoldIsNeverDue`, with a hold over `[2026-10-01T22:30Z, 23:30Z)`:
    - Now `23:45Z`: `== GTGTodayStatus(nextPrompt: utc("2026-10-02T00:00:00Z"), isDone: false)`.
    - Now `00:15Z`: `dueSince == utc("2026-10-02T00:00:00Z")`.
  - Update existing `GTGTodayStatusTests`:
    - Rename `midWindowTheCountdownIsTodaysNextPrompt` to `midWindowAnUnansweredPromptIsDue`. It expects `dueSince == utc("2026-10-02T00:10:00Z")` and `nextPrompt == nil`.
    - `oneProgramDoneAnotherStillGoing` expects `GTGTodayStatus(nextPrompt: nil, dueSince: utc("2026-10-01T23:00:00Z"), isDone: false)`.
    - In `aHoldOrAWorkoutToTheEndOfTheDayIsNoCountdownButNotDone`, the hold case expects `dueSince: utc("2026-10-01T23:00:00Z")`. The suppress and workout cases are unchanged.
    - In `todayFollowsTheSettingsTimeZoneAcrossDST`, the `instant` line expects `.dueSince == utc("2026-10-01T23:00:00Z")`.
  - Update existing `GTGTodayCardTests`:
    - `nextPromptHonoursHoldsPausesAndAnOpenWorkout`: add `sets: [done at 00:29Z]`. It expects `01:29Z` with no hold, `04:29Z` with the hold, `06:29Z` with the pause, and `2026-10-02T23:00Z` with an open workout.
    - `scheduleInputNextPromptSkipsAHoldBeforeAPlannedSession`: add `recentSets: [done at 03:09Z]`. The afternoon value is `utc("2026-10-02T23:00:00Z")` and `off` is `04:09Z`. Drop the 10:30 line.
    - `theCardLooksUpTheScheduleOncePerMinuteAndInput`: expect `input.today(now: now, programIds: ids).dueSince == utc("2026-10-01T23:00:00Z")`.
- [ ] **Step 2: Run the tests to confirm they fail.** `ios/scripts/test.sh EddyTests/GTGTodayStatusTests EddyTests/GTGTodayCardTests EddyTests/GTGRestDayTests`. Expected: `extra argument 'dueSince'`.
- [ ] **Step 3: Implement.**
  - `dueSince` is the minimum `due` across running programs.
  - Add `dayStates`.
  - Remove `isDone(_:now:)`.
- [ ] **Step 4: Run the tests to confirm they pass.** Same command.
- [ ] **Step 5: Commit.**
  - Files: the three files above
  - Message: `fix(ios): GTG status holds a due prompt and ends the day only when nothing more fits (#22 - GTG daily set target)`

### Task C5: The Today card shows "Due", done · still fit · planned, and a calm end-of-day line
**Files:**
- Create `ios/Shared/Format/GTGProgressText.swift`.
- Modify `ios/Eddy/Features/GTG/GTGTodayCard.swift`: header (lines 92–130), row (140–200) and `GTGTodayLookups` (278–316). Delete `GTGPromptClock` (247–276).
- Modify `ios/Eddy/Features/GTG/GTGProgramDetailView.swift` (32–35) and `GTGProgramListView.swift` (30) to show `dueText` when a prompt is due.
- Test `ios/EddyTests/GTGTodayCardTests.swift` and `ios/EddyTests/GTGTodayStatusTests.swift`.

**Interfaces:**
- Consumes: `GTGTodayStatus.dueSince`, `GTGScheduleInput.dayStates`.
- Produces:
```swift
enum GTGProgressText { static func sets(done: Int, stillFit: Int?, planned: Int?) -> String }   // Shared: app + widget
enum GTGTodayHeader: Equatable { case countdown(to: Date), due(since: Date), over(String), none }
static func GTGTodayCard.headerState(prompt: Date?, now: Date, dayOver: String?) -> GTGTodayHeader
static func GTGTodayCard.dueText(since: Date, timeZone: TimeZone) -> String
static func GTGTodayCard.dayOver(isDone: Bool, done: Int, planned: Int) -> String?   // replaces dayOver(done:targetMet:)
static func GTGTodayCard.shortProgress(_ today: GTGDaySummary, target: Int, stillFit: Int? = nil) -> String
GTGTodayLookups.Values: var dueSince: Date?; var dayStates: [UUID: GTGDayState]; var setsDone: Int { get }; var setsPlanned: Int { get }
private func row(_:name:snapshot:sets:holds:day: GTGDayState?, next: Date?, restDay:)
```
- The header's TimelineView uses `.explicit([start] + [prompt].compactMap { $0 }.filter { $0 > start })`, with `prompt = lookups.dueSince ?? lookups.next`.
- [ ] **Step 1: Write the failing test** (in `GTGTodayCardTests`).
  - New `progressTextShowsWhatStillFits`:

    | `sets(done:stillFit:planned:)` arguments | Expected text |
    |---|---|
    | `(3, 3, 9)` | `"3 done · 3 more fit · 9 planned"` |
    | `(0, 6, 9)` | `"0 done · 6 more fit · 9 planned"` |
    | `(4, 5, 9)` | `"4/9 sets"` |
    | `(6, 0, 9)` | `"6/9 sets"` |
    | `(4, nil, 9)` | `"4/9 sets"` |
    | `(4, nil, nil)` | `"4 sets"` |
    | `(1, nil, nil)` | `"1 set"` |
    | `(4, 2, 0)` | `"4 sets"` |

    Also `shortProgress(GTGDaySummary(date: "2026-10-02", sets: 3, reps: 15, skipped: 0), target: 9, stillFit: 3) == "3 done · 3 more fit · 9 planned"`.
  - New `headerHoldsADuePrompt`, at now `00:30Z`:
    - `headerState(prompt: utc("2026-10-01T23:00:00Z"), now:, dayOver: nil) == .due(since: utc("2026-10-01T23:00:00Z"))`
    - With prompt `01:00Z`: `== .countdown(to: …01:00Z)`.
    - `(nil, now, "Done for today · 6 of 9 planned") == .over("Done for today · 6 of 9 planned")`
    - `(nil, now, nil) == .none`
    - `dueText(since: utc("2026-10-01T23:00:00Z"), timeZone: tz) == "Due since 09:00"`
  - New `dayOverSaysDoneOutOfPlanned`:
    - `dayOver(isDone: true, done: 9, planned: 9) == "Done for today"`
    - `(true, 6, 9) == "Done for today · 6 of 9 planned"`
    - `(false, 3, 9) == nil`
  - New `lookupsCarryDueAndStillFit`: `GTGTodayLookups.compute(input: program 09:00–17:00 with no sets, now: 00:30Z, programIds: [id], perProgram: true)` gives:
    - `dueSince == utc("2026-10-01T23:00:00Z")` and `next == nil`
    - `dayStates[id]?.stillFit == 7` and `dayStates[id]?.planned == 9`
  - Update `GTGTodayStatusTests`:
    - `theTodayCardShowsDoneAndNoCountdown` uses `dayOver(isDone: done.done, done: done.setsDone, planned: done.setsPlanned) == "Done for today"`.
    - Rename `theTodayCardSaysNoMorePromptsWhenTheWindowClosesShort` to `…SaysDoneOutOfPlanned…`. It expects `setsDone == 3`, `setsPlanned == 9` and `"Done for today · 3 of 9 planned"`.
  - Delete `thePromptClockLooksUpEachNextPromptOnce`.
- [ ] **Step 2: Run the tests to confirm they fail.** `ios/scripts/test.sh EddyTests/GTGTodayCardTests EddyTests/GTGTodayStatusTests`. Expected: `cannot find 'GTGProgressText'` and `no member 'headerState'`.
- [ ] **Step 3: Implement.**
  - `GTGProgressText.sets` uses the three-part form only when `stillFit > 0 && planned > 0 && done + stillFit < planned`.
  - The header switches over `headerState`: a countdown shows "Next" and the timer, a due prompt shows `dueText`, and an ended day shows `dayOver`. VoiceOver reads "Prompt due since 09:00".
  - The row uses `day?.stillFit` and shows "Due since …" while a prompt is due. The gauge stays `today.sets / target`.
  - `compute` fills in `dueSince` and `dayStates`.
- [ ] **Step 4: Run the tests to confirm they pass.** Same command.
- [ ] **Step 5: Commit.**
  - Files: the six files above
  - Message: `feat(ios): GTG card says what's due, what still fits and what was planned (#22 - GTG daily set target, #24 - GTG prompt stays due)`

### Task C6: The GTG day Live Activity holds "Due" and shows still fit
**Files:**
- Modify `ios/Shared/GTGDayAttributes.swift`.
- Modify `ios/Eddy/Core/LiveWorkout/GTGDayActivityController.swift`: `state` (39–58), the staleDate (86–87) and `finish` (151–160).
- Modify `ios/Shared/LiveActivityNow.swift`: `GTGDayActivityNow.make` and `progress` (196–221).
- Tests:
  - `ios/EddyTests/Notifications/LiveActivityNowTests.swift`
  - `ios/EddyTests/GTGTodayStatusTests.swift`
  - `ios/EddyTests/GTGTodayCardTests.swift`
  - `ios/EddyWidgetsTests/LiveActivityLayoutTests.swift`

**Interfaces:**
- Consumes: `dayStates`, `dueSince`, `GTGProgressText.sets`.
- Produces:
  - `GTGDayAttributes.Program.stillFit: Int? = nil` and `GTGDayAttributes.ContentState.dueSince: Date? = nil`. Both are optional, so older encoded states still decode.
  - `make` checks in this order: finished → held (`until > now`) → `dueSince != nil` gives `.due` → the existing next/stale logic.
  - `finish(targetMet:)`, when the target wasn't met: `"Done for today · \(sets) of \(planned) planned · \(reps) reps"`, where `planned` is Σ `targetSets`. When planned is 0: `"Done for today · \(sets) sets · \(reps) reps"`.
  - The staleDate is nil while `dueSince != nil`.
- [ ] **Step 1: Write the failing test.**
  - New `LiveActivityNowTests.gtgADuePromptStaysDue`: a state with `program("a", sets: 0, reps: 0, target: 9)`, `stillFit 7`, `nextPromptAt: nil` and `dueSince: t0.addingTimeInterval(-5_400)`.
    - `make(state, isStale: false, now: t0).status == .due`
    - `rows.map(\.progress) == ["0 done · 7 more fit · 9 planned · 0 reps"]`
    - `showsTicks`
    - With `heldUntil = t0 + 3600`: `.held(until:reason:)`.
  - Update `gtgHeldAndFinishedStates`: a short day gives `.outOfPrompts("Done for today · 2 of 9 planned · 10 reps")`.
  - New `GTGTodayStatusTests.theLiveActivityKeepsADuePromptDue`: Fri, no sets. For now in `[00:30Z, 01:59Z]`:
    - `state.dueSince == utc("2026-10-01T23:00:00Z")` and `state.nextPromptAt == nil`
    - `state.programs[0].stillFit == 7` at 10:30
    - `make(...).status == .due`
  - Update `theLiveActivityDoesNotCallAShortDayDone` to expect `"Done for today · 3 of 9 planned · 15 reps"`.
  - Update `GTGTodayCardTests.dayActivityStateCarriesTheTargetAndTheHeldNextPrompt`: add `state.dueSince == utc("2026-10-02T00:30:00Z")`, and the progress text becomes `"1 done · 4 more fit · 9 planned · 5 reps"`.
  - In the widget layout tests, `gtg(programs:)` gives each program `stillFit: 3`. `gtgFits` stays within the limit for 1–3 programs.
- [ ] **Step 2: Run the tests to confirm they fail.** `ios/scripts/test.sh EddyTests/LiveActivityNowTests EddyTests/GTGTodayStatusTests EddyTests/GTGTodayCardTests EddyWidgetsTests`. Expected: `extra argument 'dueSince'` / `'stillFit'`.
- [ ] **Step 3: Implement.**
  - The controller fills in `stillFit` from `input.dayStates(now:)` and `dueSince` from `today.dueSince`.
  - `make` and `progress` use `GTGProgressText.sets` + `" · \(reps) rep(s)"`.
  - Update the `Status.due` doc to "held until an answer arrives".
- [ ] **Step 4: Run the tests to confirm they pass.** Same command.
- [ ] **Step 5: Commit.**
  - Files: the seven files above
  - Message: `feat(ios): the GTG Live Activity stays "Due" until you log, and shows what still fits (#24 - GTG prompt stays due)`

### Task C7: Engine pre-session warnings use the re-anchored projection
**Files:** Modify `backend/src/engine/gtg.ts` (new helpers after `gtgPromptTimes`, around line 167; `gtgSessionWarnings` around line 210). Test `backend/test/engine-gtg-state.test.ts` and `backend/test/gtg-schedule.test.ts`.
**Interfaces:**
- Consumes: `gtgDayState`, `gtgDeliveredOutsidePause`, `gtgPromptTimes`, `planStartEpoch`.
- Produces:
```ts
export function gtgTodayState(program: EngineGtgProgram, now: number, tz: string,
  sets: readonly Pick<EngineGtgSet, 'programId' | 'at' | 'status'>[]): GtgDayState;   // inactive → planned 0
export function gtgRemainingPromptTimes(program: EngineGtgProgram, now: number, toMs: number, tz: string,
  sets: readonly Pick<EngineGtgSet, 'programId' | 'at' | 'status'>[]): number[];
```
- `gtgTodayState` uses the program's answers on `localDateOf(now)` with `at ≤ now`.
- `gtgRemainingPromptTimes` builds today from `(due ? [now] : []).concat(upcoming)`. It keeps the first `stillFit` entries, then those `< toMs` and outside the pause. After today it appends `gtgPromptTimes(program, startOfTomorrow − 1, toMs, tz, sets)`.
- [ ] **Step 1: Write the failing test.** New `describe('gtgRemainingPromptTimes')`:
  - Rest mode, `program()`, no sets, `now = T0` (Fri 09:00, so a prompt is due at now), up to `pullSession.at`. `.map(iso)` equals the 9 entries `'2026-10-01T23:00:00.000Z'`, `'2026-10-02T00:00:00.000Z'`, … `'2026-10-02T07:00:00.000Z'`.
  - Fit-window mode: `program({ scheduleMode: 'fit_window' })`, sets `[done(T0 - HOUR)]`, `now = T0 + 310 * 60_000`. The result is `04:10, 04:40, 05:10, 05:40, 06:10, 06:40`, all on `2026-10-02T…:00.000Z`.
  - Update `'warns when GTG work leaves a main-session muscle under 85%'` to `projectedSets: 9`.
  - `gtg-schedule.test.ts` 'gtg_fatigue counts the prompts left…' stays at 8 / 7.
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/engine-gtg-state.test.ts test/gtg-schedule.test.ts`. Expected: `TypeError: (0 , gtgRemainingPromptTimes) is not a function`, and 8 ≠ 9.
- [ ] **Step 3: Implement both helpers.** Switch `gtgSessionWarnings` to `gtgRemainingPromptTimes` and update its doc comment.
- [ ] **Step 4: Run the tests to confirm they pass.** Same command, then `pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Files: `backend/src/engine/gtg.ts`, `backend/test/engine-gtg-state.test.ts`
  - Message: `fix(backend): GTG fatigue warnings count a due prompt and re-anchor the rest (#24 - GTG prompt stays due)`

### Task C8: Training-state `gtg[]` gains `sets_planned` and `sets_still_fit`
**Files:**
- Modify `backend/src/shared/training-state.ts` (lines 57–63).
- Modify `backend/src/engine/gtg.ts` (`gtgState`, lines 246–270).
- Modify `docs/superpowers/plans/00-contracts.md` (the M8 `gtg[]` line, around line 343).
- Test `backend/test/engine-gtg-state.test.ts` and `backend/test/gtg-training-state.test.ts`.

**Interfaces:**
- Consumes: `gtgTodayState`.
- Produces: `GtgStateEntry` gains `sets_planned: z.number().int()` and `sets_still_fit: z.number().int()`.
- Old iOS builds ignore unknown keys, so these fields need no contract bump.
- [ ] **Step 1: Write the failing test.**
  - In `'counts only done sets…'`:
    - p1 becomes `{ …, sets_today: 2, reps_today: 11, sets_planned: 9, sets_still_fit: 7, warning: null }`.
    - p2 becomes `{ …, sets_today: 1, reps_today: 8, sets_planned: 9, sets_still_fit: 8, warning: null }`.
  - In `'is what computeTrainingState returns…'`: `{ …, sets_today: 1, reps_today: 5, sets_planned: 9, sets_still_fit: 8, warning: null }`.
  - Add a case for `program({ weekdays: [1] })`: `sets_planned: 0, sets_still_fit: 0`.
  - In `gtg-training-state.test.ts`: expect `sets_planned: expect.any(Number), sets_still_fit: expect.any(Number)`.
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/engine-gtg-state.test.ts test/gtg-training-state.test.ts`. Expected: a diff showing the missing fields.
- [ ] **Step 3: Implement.**
  - `const day = gtgTodayState(p, input.now, input.timezone, input.gtgSets)`.
  - Add `sets_planned: day.planned` and `sets_still_fit: day.stillFit`.
  - Extend the zod schema and update the contracts line.
- [ ] **Step 4: Run the tests to confirm they pass.** Same command, then `pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Files: the five files above
  - Message: `feat(backend): training state reports GTG sets planned and still fitting today (#22 - GTG daily set target)`

### Task C9: MCP `get_gtg_summary` reports `planned`, `still_fit` and `due_since`
**Files:**
- Modify `backend/src/gtg/summary.ts` (`GtgProgramSummary` 13–26, `buildGtgSummary` 70–83).
- Modify `backend/src/mcp/tools/gtg.ts` (the `get_gtg_summary` description, 199–203).
- Modify `docs/superpowers/plans/00-contracts.md` (around line 704).
- Test `backend/test/gtg-summary.test.ts` and `backend/test/gtg-schedule.test.ts` (the MCP case, around line 174).

**Interfaces:**
- Consumes: `gtgTodayState`, `toEngineProgram`, `toEngineGtgSet`.
- Produces: `GtgProgramSummary` gains `planned: number; still_fit: number; due_since: string | null`.
  - An inactive program, or a day the program doesn't run, gives `0, 0, null`.
  - `next_prompt_at` is unchanged.
- [ ] **Step 1: Write the failing test.** New `it('reports planned, still fit and a due prompt')`. `NOW` is Fri 09:00, and the program runs on weekdays 1–5.

  | Setup | Expected |
  |---|---|
  | No sets | `{ planned: 9, still_fit: 9, due_since: '2026-10-01T23:00:00.000Z', next_prompt_at: '2026-10-02T00:00:00.000Z' }` |
  | `now: NOW + 90 * 60_000`, no sets | `still_fit: 7`, the same `due_since`, `next_prompt_at: '2026-10-02T01:00:00.000Z'` |
  | `now: NOW + 40 * 60_000`, `set('a', '2026-10-01T23:30:00.000Z')` | `planned: 9, still_fit: 7, due_since: null` |
  | `paused_until: '2026-10-01T23:45:00.000Z'`, `now: NOW + 90 * 60_000` | `due_since: '2026-10-02T00:00:00.000Z'`, `still_fit: 7` |
  | Inactive program | `{ planned: 0, still_fit: 0, due_since: null }` |
  | Saturday, `now: Date.parse('2026-10-03T00:00:00.000Z')` | `{ planned: 0, still_fit: 0, due_since: null }` |

  In the MCP case: each program's `planned` and `still_fit` are integers, and `due_since` is null or parses as a date.
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/gtg-summary.test.ts test/gtg-schedule.test.ts`. Expected: `expected undefined to be 9`.
- [ ] **Step 3: Implement.** Compute `gtgTodayState` once per program. Append to the tool description: "planned (prompts today's window gives), still_fit (how many more sets fit today at the current timing, counting a due prompt as answerable now), due_since (the prompt still waiting for an answer, or null). The server has no session holds, so it treats every prompt outside a pause as delivered; due_since is an approximation". Update the contracts line.
- [ ] **Step 4: Run the tests to confirm they pass.** Run the same command. Then cross-check the fixture on both sides with `pnpm -C backend exec vitest run && pnpm -C backend typecheck && ios/scripts/test.sh EddyTests EddyWidgetsTests`.
- [ ] **Step 5: Commit.**
  - Files: the five files above
  - Message: `feat(backend): get_gtg_summary reports planned, still_fit and due_since (#22 - GTG daily set target)`

---

## GTG max-test reminders (spec §6)

Facts this track relies on:
- **Sync behaviour.** A column a pushed row leaves out keeps its stored value. Validators live in `sync/service.ts` `ROW_VALIDATORS`, and import goes through the same validators.
- **Keeping commits green.** iOS `SyncContractTests` require that `toRow()` keys equal the fixture's columns. List the new backend column in `IOS_PENDING_COLUMNS` until F4, so every commit stays green.
- **Two due rules.** MCP `log_workout` with `is_max_test` doesn't update `gtg_programs.max_tested_at`, so the backend due rule uses the later of the program's test and any workout max test (56-day window). iOS uses `program.maxTestedAt`, which `applyWorkoutMaxTests` keeps current. This is a documented divergence.
- **Programs with no test yet.** Programs with `max_tested_at` null are due as soon as this ships, which is the spec's rule. The demo `pullups` program (max 12, no date) shows the row.

### Task F1: `gtg_programs.max_test_interval_days`: column, sync and validation
**Files:**
- Create `backend/migrations/0022_gtg_max_test_interval.sql`.
- Modify `backend/src/db/sync-tables.ts`, `backend/src/sync/service.ts`, `backend/src/engine/gtg.ts`, `backend/src/engine/types.ts` and `backend/src/gtg/repo.ts`.
- Test `backend/test/gtg-sync.test.ts`.

**Interfaces:** Produces:
- In `engine/gtg.ts`:
  - `GTG_MAX_TEST_INTERVAL = { min: 7, max: 60, default: 14 } as const`
  - `maxTestIntervalOf(p: { maxTestIntervalDays?: number | null }): number`, which clamps the value and falls back to the default when it's missing
- `EngineGtgProgram.maxTestIntervalDays?: number | null`
- `GtgProgramRow.max_test_interval_days: number`
- `PROGRAM_COLUMNS` and `toEngineProgram` carry the new column.
- A new sync rejection reason, `invalid_max_test_interval`.
- `IOS_PENDING_COLUMNS = { gtg_programs: ['max_test_interval_days'] }`
- [ ] **Step 1: Write the failing test.** `it('syncs max_test_interval_days: 14 by default, 7..60, an omitted column keeps the stored value')`:
```ts
const { accessToken } = await createTestUser(env);
const first = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram() }]);
expect(first.changes.find((c) => c.table === 'gtg_programs')?.row).toMatchObject({ max_test_interval_days: 14 });
expect((await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ max_test_interval_days: 30, updated_at: '2026-10-02T01:00:00.000Z' }) }])).rejected).toEqual([]);
await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ reps_per_set: 6, updated_at: '2026-10-02T02:00:00.000Z' }) }]); // an older build: no column
expect(await env.DB.prepare('SELECT max_test_interval_days FROM gtg_programs WHERE id = ?').bind(PROGRAM_ID).first()).toEqual({ max_test_interval_days: 30 });
for (const bad of [6, 61, 14.5, null, '14']) {
  const res = await syncRows(accessToken, [{ table: 'gtg_programs', row: wireProgram({ max_test_interval_days: bad, updated_at: '2026-10-02T03:00:00.000Z' }) }]);
  expect(res.rejected.map((r) => r.reason)).toEqual(['invalid_max_test_interval']);
}
```
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/gtg-sync.test.ts`. Expected: the column is missing from the pulled row.
- [ ] **Step 3: Implement.**
  - The migration is `ALTER TABLE gtg_programs ADD COLUMN max_test_interval_days INTEGER NOT NULL DEFAULT 14;`, with a comment.
  - Add the column to `SYNC_TABLES.gtg_programs.columns` and `IOS_PENDING_COLUMNS`.
  - Add `validGtgMaxTestInterval(row)` to the validator chain: when the field is present, it must be an integer within range.
  - Update the repo columns, `toEngineProgram` and the constant and helper.
- [ ] **Step 4: Run the tests to confirm they pass.** `pnpm -C backend exec vitest run test/gtg-sync.test.ts test/sync-contract.test.ts test/gtg-schedule.test.ts && pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Files: the paths above
  - Message: `feat(gtg): add max_test_interval_days to gtg_programs, 7-60, default 14 (#16 - Max test reminders)`

### Task F2: Engine due rule, and the training-state `gtg[]` fields
**Files:** Modify `backend/src/engine/gtg.ts` and `backend/src/shared/training-state.ts` (both extend what C8 changed). Test `backend/test/engine-gtg-state.test.ts`.
**Interfaces:**
- Consumes: `maxTestIntervalOf`, and `EngineInput.sets` (`isMaxTest`).
- Produces:
  - `gtgLatestMaxTestAt(input: EngineInput, program: EngineGtgProgram): number | null`. It returns the later of `program.maxTestedAt` and the workout sets with `isMaxTest && exerciseId === program.exerciseId && reps > 0 && at <= input.now`.
  - `gtgMaxTestDue(program: Pick<EngineGtgProgram, 'active' | 'pausedUntil' | 'maxTestIntervalDays'>, latestTestAt: number | null, now: number): boolean`, equal to `active && !(pausedUntil != null && pausedUntil > now) && (latestTestAt === null || now - latestTestAt >= maxTestIntervalOf(program) * 86_400_000)`.
  - `GtgStateEntry` gains `max_test_due: z.boolean()` and `max_tested_at: z.string().nullable()`.
- [ ] **Step 1: Write the failing test.**
```ts
const DAY = 86_400_000;
const maxSet = (at: number): EngineSet => ({ id: 'ms1', workoutId: 'w1', workoutStartedAt: at, exerciseId: 'pullups', at, sort: 0, type: 'normal', side: null,
  weightKg: null, addedKg: null, assistKg: null, reps: 12, holdS: null, durationS: null, distanceM: null, rir: 0, rirEstimated: false, isMaxTest: true });
const state = (p: Partial<EngineGtgProgram>, sets: EngineSet[] = []) => gtgState(makeInput({ gtgPrograms: [program(p)], sets }), [])[0]!;
it('is due with no max test, or once the interval has passed since the latest one (program or workout)', () => {
  expect(state({})).toMatchObject({ max_test_due: true, max_tested_at: null });
  expect(state({ currentMax: 10, maxTestedAt: T0 - 14 * DAY })).toMatchObject({ max_test_due: true, max_tested_at: new Date(T0 - 14 * DAY).toISOString() });
  expect(state({ currentMax: 10, maxTestedAt: T0 - 14 * DAY + 60_000 }).max_test_due).toBe(false);
  expect(state({ currentMax: 10, maxTestedAt: T0 - 20 * DAY, maxTestIntervalDays: 30 }).max_test_due).toBe(false);
  expect(state({ currentMax: 10, maxTestedAt: T0 - 20 * DAY }, [maxSet(T0 - 2 * DAY)])).toMatchObject({ max_test_due: false, max_tested_at: new Date(T0 - 2 * DAY).toISOString() });
});
it('is never due while paused or inactive; intervals are clamped to 7..60', () => {
  expect(state({ pausedUntil: T0 + 3_600_000 }).max_test_due).toBe(false);
  expect(state({ pausedUntil: T0 - 1 }).max_test_due).toBe(true);
  expect(gtgMaxTestDue({ active: false }, null, T0)).toBe(false);
  expect(gtgMaxTestDue({ active: true, maxTestIntervalDays: 3 }, T0 - 7 * DAY, T0)).toBe(true);
  expect(gtgMaxTestDue({ active: true, maxTestIntervalDays: 90 }, T0 - 59 * DAY, T0)).toBe(false);
  expect(GtgStateEntry.safeParse(state({})).success).toBe(true);
});
```
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/engine-gtg-state.test.ts`. Expected: `gtgMaxTestDue` isn't exported.
- [ ] **Step 3: Implement** both helpers. `gtgState` adds the two fields to each entry, and the zod schema is extended.
- [ ] **Step 4: Run the tests to confirm they pass.** `pnpm -C backend exec vitest run test/engine-gtg-state.test.ts test/gtg-training-state.test.ts && pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Message: `feat(engine): training-state gtg[] reports max_test_due and max_tested_at (#16 - Max test reminders)`

### Task F3: MCP create, update and summary
**Files:** Modify `backend/src/mcp/tools/gtg.ts` and `backend/src/gtg/summary.ts`. Test `backend/test/gtg-summary.test.ts` and `backend/test/mcp-gtg.test.ts`.
**Interfaces:**
- `create_gtg_program` takes `max_test_interval_days: z.number().int().min(7).max(60).default(14)`. `update_gtg_program` takes the same field as `.optional()`.
- `GtgProgramSummary` gains `max_test_interval_days: number` and `max_test_due: boolean`.
  - `max_test_due` is `gtgMaxTestDue(toEngineProgram(p), latestAtMs, now)`.
  - `latestAtMs` is the later of `p.max_tested_at` and `latest_max_test.at`.
- [ ] **Step 1: Write the failing tests.** Add `max_test_interval_days: 14` to the `program` fixture, then:
```ts
it('reports max_test_due from the interval and the latest max test (program or workout)', () => {
  const base = { now: NOW, timezone: 'Australia/Sydney', days: 1, sets: [], exerciseNames: new Map<string, string>() };
  const due = (p: Partial<GtgProgramRow>, maxTests: MaxTestRow[] = []) => buildGtgSummary({ ...base, programs: [{ ...program, ...p }], maxTests }).programs[0]!;
  expect(due({})).toMatchObject({ max_test_due: false, max_test_interval_days: 14 }); // tested 2026-09-20, ~12 days
  expect(due({ max_test_interval_days: 7 }).max_test_due).toBe(true);
  expect(due({ max_test_interval_days: 7 }, [{ exercise_id: 'pullups', reps: 13, at: '2026-09-28T00:00:00.000Z' }]).max_test_due).toBe(false);
  expect(due({ current_max: null, max_tested_at: null }).max_test_due).toBe(true);
  expect(due({ max_tested_at: null, paused_until: '2026-10-03T00:00:00.000Z' }).max_test_due).toBe(false);
  expect(due({ max_tested_at: null, active: false }).max_test_due).toBe(false);
});
```
  In `mcp-gtg.test.ts`, add `it('create/update take max_test_interval_days (7..60, default 14); the summary shows it and max_test_due')`:
  - `create_gtg_program { exercise_id: 'pullups', reps_per_set: 5 }` gives `program.max_test_interval_days === 14`.
  - `update_gtg_program { program_id, max_test_interval_days: 30 }` gives `30`.
  - `callError` with `6` and with `61` both match `/max_test_interval_days/`.
  - `get_gtg_summary` gives a `programs[0]` matching `{ max_test_interval_days: 30, max_test_due: true }`.
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/gtg-summary.test.ts test/mcp-gtg.test.ts`.
- [ ] **Step 3: Implement.**
  - Add the zod fields, the saved rows and the summary fields.
  - Add to the descriptions: "max_test_interval_days: days between max tests (7–60, default 14); get_gtg_summary.max_test_due is true when none was logged in that time and the program is active and not paused".
- [ ] **Step 4: Run the tests to confirm they pass.** Run the same command plus `test/gtg-schedule.test.ts`, then `pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Message: `feat(mcp): GTG max test interval on create/update and max_test_due in get_gtg_summary (#16 - Max test reminders)`

### Task F4: iOS `GTGProgram.maxTestIntervalDays`, sync, and contract 5
**Files:**
- Modify:
  - `ios/Eddy/Core/Models/GTGProgram.swift`
  - `ios/Eddy/Core/GTG/GTGMath.swift`
  - `ios/Eddy/Core/Sync/SyncEngine.swift`
  - `backend/src/db/sync-tables.ts`: empty `IOS_PENDING_COLUMNS`
  - `backend/src/sync/protocol.ts`: doc comment "5 = re-pull for `max_test_interval_days`"
- Regenerate `ios/EddyTests/Fixtures/sync-tables.json`.
- Test `ios/EddyTests/GTGModelSyncTests.swift` and `ios/EddyTests/PlanKindTests.swift`.

**Interfaces:**
- `var maxTestIntervalDays: Int = 14`. The default lets SwiftData add the column.
- An init parameter `maxTestIntervalDays: Int = GTGMath.defaultMaxTestIntervalDays`.
- In `GTGMath`: `maxTestIntervalRange = 7...60`, `defaultMaxTestIntervalDays = 14` and `clampedMaxTestInterval(_ days: Int) -> Int`.
- `toRow` sends the clamped value as `"max_test_interval_days"`. `apply` uses `RowField.int(row, "max_test_interval_days") ?? target.maxTestIntervalDays`.
- `SyncEngine.contractVersion = 5`.
- [ ] **Step 1: Write the failing tests.**
```swift
@Test func maxTestIntervalRoundTripsAndAnOlderRowKeepsTheLocalValue() throws {
    let target = try GTGTestSupport.container()
    let t = GTGTestSupport.utc("2026-10-02T00:00:00Z")
    let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5, now: t)
    #expect(program.maxTestIntervalDays == 14)
    program.maxTestIntervalDays = 30
    var row = program.toRow()
    #expect(row["max_test_interval_days"] == .number(30))
    try GTGProgram.apply(row: row, in: target.mainContext)
    let copy = try #require(try target.mainContext.fetch(FetchDescriptor<GTGProgram>()).first)
    #expect(copy.maxTestIntervalDays == 30)
    row["max_test_interval_days"] = nil
    row["updated_at"] = .string("2026-10-03T00:00:00.000Z")
    try GTGProgram.apply(row: row, in: target.mainContext)
    #expect(copy.maxTestIntervalDays == 30)
    program.maxTestIntervalDays = 100
    #expect(program.toRow()["max_test_interval_days"] == .number(60))
}
```
  Rename the existing `PlanKindTests` contract test to `theSyncContractIsVersionFiveAndTravelsInTheRequest`. It expects `SyncEngine.contractVersion == 5`, `request.contract == 5`, and a body containing `#""contract":5"#`.
- [ ] **Step 2: Run the tests to confirm they fail.** `ios/scripts/test.sh EddyTests/GTGModelSyncTests EddyTests/PlanKindTests`. Expected: a compile error.
- [ ] **Step 3: Implement.**
  - Add the model property, `toRow`/`apply`, and the constants.
  - Bump the contract version.
  - Empty `IOS_PENDING_COLUMNS`, then run `pnpm -C backend sync-tables:export`.
- [ ] **Step 4: Run the tests to confirm they pass.** `ios/scripts/test.sh EddyTests/GTGModelSyncTests EddyTests/PlanKindTests EddyTests/SyncContractTests && pnpm -C backend exec vitest run test/sync-contract.test.ts`.
- [ ] **Step 5: Commit.**
  - Message: `feat(ios): sync GTGProgram.maxTestIntervalDays; contract 5 re-pulls programs (#16 - Max test reminders)`

### Task F5: iOS due rule
**Files:** Modify `ios/Eddy/Core/GTG/GTGMath.swift` and `ios/Eddy/Core/Models/GTGProgram.swift`. Test `ios/EddyTests/GTGMathTests.swift`.
**Interfaces:**
- `GTGMath.maxTestDue(maxTestedAt: Date?, intervalDays: Int, active: Bool, pausedUntil: Date?, now: Date) -> Bool`. Same rule as F2, with the interval clamped.
- `extension GTGProgram { func maxTestDue(now: Date = .now) -> Bool }`, which also requires `deletedAt == nil`.
- [ ] **Step 1: Write the failing test.**
```swift
@Test func maxTestDueRules() {
    let now = Date(timeIntervalSince1970: 1_792_000_000), day: TimeInterval = 86_400
    #expect(GTGMath.maxTestDue(maxTestedAt: nil, intervalDays: 14, active: true, pausedUntil: nil, now: now))
    #expect(GTGMath.maxTestDue(maxTestedAt: now - 14 * day, intervalDays: 14, active: true, pausedUntil: nil, now: now))
    #expect(!GTGMath.maxTestDue(maxTestedAt: now - 14 * day + 60, intervalDays: 14, active: true, pausedUntil: nil, now: now))
    #expect(!GTGMath.maxTestDue(maxTestedAt: nil, intervalDays: 14, active: false, pausedUntil: nil, now: now))
    #expect(!GTGMath.maxTestDue(maxTestedAt: nil, intervalDays: 14, active: true, pausedUntil: now + 3600, now: now))
    #expect(GTGMath.maxTestDue(maxTestedAt: nil, intervalDays: 14, active: true, pausedUntil: now - 1, now: now))
    #expect(GTGMath.maxTestDue(maxTestedAt: now - 7 * day, intervalDays: 3, active: true, pausedUntil: nil, now: now))
    #expect(!GTGMath.maxTestDue(maxTestedAt: now - 59 * day, intervalDays: 90, active: true, pausedUntil: nil, now: now))
}
```
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyTests/GTGMathTests`.
- [ ] **Step 3: Implement** the function and the convenience method.
- [ ] **Step 4: Run the test to confirm it passes.** Same command.
- [ ] **Step 5: Commit.**
  - Message: `feat(ios): GTG max test due rule (#16 - Max test reminders)`

### Task F6: Interval in the program editor
**Files:** Modify `ios/Eddy/Features/GTG/GTGProgramDraft.swift` and `ios/Eddy/Features/GTG/GTGProgramEditorView.swift`. Test `ios/EddyTests/GTGProgramDraftTests.swift`.
**Interfaces:**
- `GTGProgramDraft.maxTestIntervalDays = 14`, set in `init(program:)`, `apply(to:)` and `makeProgram()`.
- The validation message is `"Max test interval must be 7–60 days."`.
- The editor gets a "Max test" section containing `Stepper("Test max every \(n) days", value: $draft.maxTestIntervalDays, in: 7...60)`.
- [ ] **Step 1: Write the failing test.**
```swift
@Test func maxTestIntervalDefaultsTo14ValidatesAndRoundTrips() throws {
    var draft = valid()
    #expect(draft.maxTestIntervalDays == 14)
    draft.maxTestIntervalDays = 6
    #expect(draft.validationMessage == "Max test interval must be 7–60 days.")
    draft.maxTestIntervalDays = 30
    #expect(draft.validationMessage == nil)
    let program = try #require(draft.makeProgram())
    #expect(program.maxTestIntervalDays == 30)
    #expect(GTGProgramDraft(program: program).maxTestIntervalDays == 30)
}
```
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyTests/GTGProgramDraftTests`.
- [ ] **Step 3: Implement** the draft field, its validation and the stepper.
- [ ] **Step 4: Run the test to confirm it passes.** Same command.
- [ ] **Step 5: Commit.**
  - Message: `feat(ios): edit the GTG max test interval (#16 - Max test reminders)`

### Task F7: "Max test due" rows on the Today card and the program screen
**Files:**
- Create `ios/Eddy/Features/GTG/GTGMaxTestDueRow.swift`.
- Modify `ios/Eddy/Features/GTG/GTGTodayCard.swift` (after C5) and `ios/Eddy/Features/GTG/GTGProgramDetailView.swift`.
- Test `ios/EddyUITests/GTGUITests.swift`.

**Interfaces:**
- `struct GTGMaxTestDueRow: View { let exerciseName: String; let intervalDays: Int; let action: () -> Void }`
  - Text: "Max test due".
  - Link style: `.eddyLink()`, "›".
  - `accessibilityIdentifier("gtgMaxTestDue-\(exerciseName)")`.
- Today card:
  - Add `@State private var testingMax: GTGProgram?`.
  - The row goes inside each program's VStack, next to `GTGMaxSuggestionRow`, when `program.maxTestDue()`.
  - Present with `.eddySheet(item: $testingMax) { NavigationStack { GTGMaxTestSheet(program: $0, exerciseName: …) } }`.
- Detail screen, "Max" section: `LabeledContent("Test every", value: "\(n) days")`. When a test is due, add the row, which opens the existing max-test sheet.
- [ ] **Step 1: Write the failing test.**
```swift
func testTodayShowsMaxTestDueAndOpensTheMaxTestSheet() {
    let app = XCUIApplication()
    app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]   // demo Pullups: max 12, never dated → due
    app.launch()
    let row = app.buttons["gtgMaxTestDue-Pullups"].firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    row.tap()
    XCTAssertTrue(app.buttons["Save max test"].waitForExistence(timeout: 5))
}
```
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyUITests/GTGUITests/testTodayShowsMaxTestDueAndOpensTheMaxTestSheet`. Expected: the row doesn't exist.
- [ ] **Step 3: Implement** the row view and wire it into both screens.
- [ ] **Step 4: Run the tests to confirm they pass.** `ios/scripts/test.sh EddyUITests/GTGUITests EddyTests/GTGTodayCardTests`.
- [ ] **Step 5: Commit.**
  - Message: `feat(ios): Max test due row on the GTG Today card and program screen (#16 - Max test reminders)`

### Task F8: Coach instructions, skill and contract docs
**Files:**
- Modify:
  - `backend/src/mcp/instructions.ts`
  - `skills/eddy-coach/SKILL.md`
  - `docs/superpowers/plans/00-contracts.md`: a new §20 "Open issues batch (2026-10-19)" covering 0021, 0022, contract 5, the `gtg[]` fields and the summary fields
  - `docs/export-format.md`: a file without `max_test_interval_days` imports with 14
- Test `backend/test/mcp-core.test.ts`.
- [ ] **Step 1: Write the failing test.** In `it('announces itself with instructions')`, add `expect(instructions).toContain('max_test_due');`.
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/mcp-core.test.ts`.
- [ ] **Step 3: Add one sentence** to the GTG line in `instructions.ts` and in SKILL.md §5. It should say:
  - When `get_training_state.gtg[].max_test_due` (or `get_gtg_summary.max_test_due`) is true, schedule one all-out max-reps set of that exercise into a weekend plan. Make it its own item with the note "Max test".
  - When the athlete reports the result, record it with `update_gtg_program(current_max)`, or the athlete taps Test max in the app. Then confirm the suggested reps_per_set.
  - `max_test_interval_days` (7–60, default 14) sets how often a test comes due.
- [ ] **Step 4: Run the test to confirm it passes.** Same command, plus `pnpm -C backend typecheck`, which checks the embedded docs.
- [ ] **Step 5: Commit.**
  - Message: `docs(coach): schedule GTG max tests when max_test_due (#16 - Max test reminders)`

---

## GTG days on Strava (spec §5)

**Constraints:**
- **Budgets.** The Strava sweep's budget is `CRON_QUERY_BUDGET = 44`, inside `QUARTER_HOUR_QUERY_BUDGET = 48`. Today it spends 1 claim + `CRON_BATCH` (4) × `D1_QUERIES_PER_ROW` (9) = 37, and each row allows `EXTERNAL_CALLS_PER_ROW` (6) external calls.
- **Shared slots.** GTG rows share the `CRON_BATCH` slots: a GTG enqueue (≤ 2 queries) + 2 claims + 4 × 9 = 40 ≤ 44.
- **Separate outbox table.** A separate `strava_gtg_uploads` table avoids a risky rebuild of the live `strava_uploads` outbox, and avoids a fake `workout_id` key.
- **Test isolation.** Tests share D1 within a file, and the sweep claims anyone's due rows. So each GTG integration test uses its own local date, a week apart from the others, and starts with a `quiet()` helper that marks leftover pending rows in both tables as skipped.

### Task E1: The `strava_gtg_uploads` outbox table
**Files:** Create `backend/migrations/0023_strava_gtg_uploads.sql`. Modify `backend/src/account/tables.ts`. Test `backend/test/schema.test.ts`.
**Interfaces:**
- The table `strava_gtg_uploads` has these columns:

  | Column | Type / constraint |
  |---|---|
  | `id`, `user_id` | |
  | `gtg_day` | `TEXT NOT NULL`, the local `YYYY-MM-DD` |
  | `status` | `CHECK (pending\|done\|failed\|skipped)` |
  | `strava_activity_id`, `attempts`, `next_attempt_at`, `claim_id`, `sent_at`, `dedupe_check`, `last_error`, `strava_upload_id` | |
  | `sent_as` | `CHECK (file\|manual)` |
  | `file_error`, `created_at`, `updated_at` | |

- Add `UNIQUE(user_id, gtg_day)` and an index `idx_strava_gtg_uploads_due ON (next_attempt_at) WHERE status = 'pending'`.
- Add `'strava_gtg_uploads'` to `SERVER_ONLY_USER_TABLES`.
- [ ] **Step 1: Write the failing test.**
  - Add `'strava_gtg_uploads'` to the expected tables, under "Strava".
  - Add `it('strava_gtg_uploads keeps one row per user and local day')`:
    - Inserting `('u1', '2026-10-19')` a second time rejects with `/UNIQUE/`.
    - Inserting `('u1', '2026-10-20')` succeeds.
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/schema.test.ts`.
- [ ] **Step 3: Implement** the migration and the tables entry. The migration's header comment explains why this is a separate table, and that it has the same semantics as the 0017/0019 outbox.
- [ ] **Step 4: Run the tests to confirm they pass.** `pnpm -C backend exec vitest run test/schema.test.ts test/account-delete.test.ts`.
- [ ] **Step 5: Commit.**
  - Message: `feat(strava): strava_gtg_uploads outbox keyed by user and local day (#25 - GTG days on Strava)`

### Task E2: Work out which GTG days are due (pure)
**Files:** Create `backend/src/strava/gtg-days.ts`. Test `backend/test/strava-gtg-days.test.ts`.
**Interfaces:**
- `GTG_UPLOAD_GRACE_MS = 60 * 60_000` and `GTG_LOOKBACK_DAYS = 2`.
- `interface GtgDayProgram { id: string; windowStart: string; windowEnd: string; intervalMin: number; weekdays: number[]; active: boolean }`
- `gtgDayEnd(programs: GtgDayProgram[], doneSetsAt: { programId: string; at: number }[], date: string, tz: string): number | null`
- `dueGtgDays(input: { now: number; timeZone: string; connectedAt: number; programs: GtgDayProgram[]; doneSetsAt: { programId: string; at: number }[]; existingDays: ReadonlySet<string> }): string[]`, ascending.
- For each date from `localDateOf(now) − GTG_LOOKBACK_DAYS` to today:
  - Take the sets with `localDateOf(at) === date`. If there are none, skip the date.
  - The programs that ran are the active ones with `gtgGrid(p, date, tz).length > 0`, plus any program that has a set that day.
  - `end` is the latest of `planStartEpoch(date, p.windowEnd, tz)` over those programs and the last set's `at`.
  - The date is due when `now >= end + GRACE`, `end >= connectedAt` and `!existingDays.has(date)`.
- [ ] **Step 1: Write the failing tests.** All cases use Australia/Sydney (AEDT, +11) on Mon 2026-10-19. The base setup is `connectedAt 2026-10-01T00:00Z` and program `a`, 08:00–16:00 every day.

  | Test | Setup | Expected |
  |---|---|---|
  | `a day is due at the first run 60 min after the latest window end` | a set at `2026-10-18T22:00Z` | now `2026-10-19T05:59:59Z` → `[]`; `06:00:00Z` → `['2026-10-19']` |
  | `waits for the program that ends last, even one with no sets that day; an inactive one does not count` | add `b`, 10:00–20:00, no sets | `09:59Z` → `[]`; `10:00Z` → `['2026-10-19']`. With `b.active = false`, `06:00Z` → `['2026-10-19']` |
  | `a window that ends late is uploaded after local midnight, under the day it ran` | window 21:00–23:30, a set at `2026-10-19T11:00Z` | `13:15Z` → `[]`; `13:30Z` → `['2026-10-19']` |
  | `a set logged after the window end pushes the day back` | sets at 09:00 local and `2026-10-19T07:30Z` | `06:00Z` → `[]`; `08:30Z` → `['2026-10-19']` |
  | `a set on a day the program does not run still makes the day` | weekdays `[2..7]`, a set Monday 09:00 | `06:00Z` → `['2026-10-19']` |
  | `nothing for a day without done sets, one already queued, or one that ended before the user connected` | three variants: no sets; `existingDays` = `{'2026-10-19'}`; `connectedAt 2026-10-19T05:30Z` | `[]` each time |
  | `looks back two days` | sets on 16, 17 and 18 Oct at 09:00 local, now `2026-10-19T06:00Z` | `['2026-10-17', '2026-10-18']` |
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/strava-gtg-days.test.ts`. Expected: the module isn't found.
- [ ] **Step 3: Implement** `gtgDayEnd` and `dueGtgDays`, reusing `gtgGrid`, `planStartEpoch`, `localDateOf` and `addDays`.
- [ ] **Step 4: Run the tests to confirm they pass.** Same command.
- [ ] **Step 5: Commit.**
  - Message: `feat(strava): work out which GTG days have ended (#25 - GTG days on Strava)`

### Task E3: Build a GTG day's activity
**Files:**
- Create `backend/src/strava/gtg-activity.ts`.
- Modify `backend/src/strava/activity.ts` (export `muscleList`) and `backend/test/strava-helpers.ts`.
- Test `backend/test/strava-gtg-activity.test.ts`.

**Interfaces:**
- `buildGtgDayActivity(db: D1Database, userId: string, day: string): Promise<PreparedWorkout | null>`.
  - It makes one `db.batch` read (1 query): `user_settings` (units, timezone) and done `gtg_sets` with `reps > 0` that aren't deleted, LEFT JOIN `exercises`, over a ±14 h padded UTC range. It then filters in JS to the local `day`.
  - Sets are grouped by exercise, in first-set order.
  - `name` is `'Grease the Groove: ' + exercises.map(n + ' ' + describeSets).join(', ')`, sliced to 120 characters.
  - `description` is `describeWorkout(...)`.
  - `sport_type` is `'WeightTraining'` and `trainer` is `true`.
  - `elapsed_time` is 60 × sets.
  - `start_date_local` is the first set's time.
  - `file` is `strengthFile(...)`.
- `gtgExternalId(day: string): string` returns `` `eddy-gtg-${day}` ``.
- Helpers:
  - `insertGtgProgram(userId, p: { id: string; exerciseId: string; windowStart?: string; windowEnd?: string; weekdays?: number[]; active?: boolean }): Promise<void>`
  - `insertGtgSets(userId, programId, exerciseId, sets: { at: string; reps?: number; status?: 'done' | 'skipped'; deleted?: boolean }[]): Promise<void>`
- [ ] **Step 1: Write the failing tests.**
  - `builds one activity for the local day: every done set with reps, by exercise in first-set order, 60 s per set`:
    - **Setup:**
      - A Sydney user with custom exercises `Pull-up` and `Push-up` (bodyweight_reps).
      - Pull-up: 6 done sets × 5 reps at `2026-10-18T22:00Z` + 0–5 h, plus one skipped set, one 0-rep set and one deleted set.
      - Push-up: 4 done sets × 10 reps, starting `2026-10-18T23:30Z`, hourly.
      - Excluded sets: one at `2026-10-18T12:59Z` (23:59 local on the 18th) and one at `2026-10-19T13:00Z` (00:00 local on the 20th).
    - **Expected `activity`:** `{ name: 'Grease the Groove: Pull-up 6×5, Push-up 4×10', sport_type: 'WeightTraining', start_date_local: '2026-10-19T09:00:00Z', elapsed_time: 600, description: 'Pull-up 6×5\nPush-up 4×10\n\nLogged with Eddy', trainer: true }`
    - **Also expected:**
      - `startedAtMs` is `Date.parse('2026-10-18T22:00:00Z')`.
      - `file` matches `{ start_time: '2026-10-18T22:00:00Z', utc_offset: 39600, elapsed_time: 600 }`.
      - `file.sets.map(s => s.repetitions)` is `[5,5,5,5,5,5,10,10,10,10]`.
  - `null for a day without a done set with reps`: only a skipped set and a 0-rep set → `null`.
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/strava-gtg-activity.test.ts`.
- [ ] **Step 3: Implement** both functions, reusing `describeSets`, `describeWorkout`, `strengthFile`, `startDateLocal`, `stravaExerciseType`, `parseEquipment` and `muscleList`.
- [ ] **Step 4: Run the tests to confirm they pass.** `pnpm -C backend exec vitest run test/strava-gtg-activity.test.ts test/strava-upload-file.test.ts`.
- [ ] **Step 5: Commit.**
  - Message: `feat(strava): build a GTG day as one WeightTraining activity (#25 - GTG days on Strava)`

### Task E4: Queue the GTG days that have ended
**Files:** Modify `backend/src/strava/gtg-days.ts` and `backend/test/strava-helpers.ts`. Test `backend/test/strava-gtg-uploads.test.ts` (new).
**Interfaces:**
- `GTG_ENQUEUE_QUERIES = 2`.
- `enqueueEndedGtgDays(db: D1Database, now: number): Promise<number>` returns how many rows it newly queued.
  - It makes one `db.batch` read with four statements:
    - connections with `needs_reconnect IS NULL`, LEFT JOIN `user_settings.timezone`
    - those users' live programs
    - their done sets with `reps > 0` since `now − (GTG_LOOKBACK_DAYS + 2)` days
    - their `strava_gtg_uploads` days since the same date
  - It runs `dueGtgDays` per user.
  - It then makes at most one `db.batch` of `INSERT … ON CONFLICT(user_id, gtg_day) DO NOTHING`, with `status 'pending'`, `next_attempt_at = now` and `created_at`/`updated_at = new Date(now).toISOString()`. It stamps the cron's `now`, not `nowIso()`, so `MAX_AGE_MS` works in tests.
  - Whether to auto-upload is decided at send time, as it is for workouts.
- Helpers:
  - `gtgUser(fake, opts?: { sets?: …; connectedAt?: string; window?: [string, string] })`. By default the user is connected at 2026-10-01, in Sydney, with a `Pull-up` exercise.
  - `gtgUploadRows(userId): Promise<GtgUploadRow[]>`.
- [ ] **Step 1: Write the failing tests.** All use day 2026-11-02, a Monday, with a window of 08:00–16:00 local (16:00 is 05:00Z).
  - `queues each ended GTG day once per user, only for connected users with done sets`:
    - At `2026-11-02T05:59:00Z`: `[]`.
    - At `06:00:00Z`: `[expect.objectContaining({ gtg_day: '2026-11-02', status: 'pending', attempts: 0 })]`.
    - A user who never connected (with the same sets), and a connected user with a program but no sets, both get `[]`.
    - At `06:15Z`: still 1 row.
  - `spends at most GTG_ENQUEUE_QUERIES queries however many users are due`:
    - With three due users, counted through `countQueries(env.DB)`: at most `2` queries.
    - A second run with nothing new: exactly 1 query.
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/strava-gtg-uploads.test.ts`.
- [ ] **Step 3: Implement** `enqueueEndedGtgDays`.
- [ ] **Step 4: Run the tests to confirm they pass.** Same command.
- [ ] **Step 5: Commit.**
  - Message: `feat(strava): queue ended GTG days for upload (#25 - GTG days on Strava)`

### Task E5: Send GTG days through the shared outbox from the 15-minute cron
**Files:**
- Modify `backend/src/strava/uploads.ts` and `backend/src/strava/connection.ts`.
- Tests:
  - `backend/test/strava-gtg-uploads.test.ts`
  - `backend/test/strava-routes.test.ts`
  - `backend/test/strava-uploads.test.ts` (existing; must stay green)

**Interfaces:**
- `interface Outbox { table: 'strava_uploads' | 'strava_gtg_uploads'; key: 'workout_id' | 'gtg_day'; build(db: D1Database, userId: string, key: string): Promise<PreparedWorkout | null>; externalId(key: string): string }`
- Two outboxes:
  - `WORKOUT_OUTBOX` uses `buildWorkoutActivity` and `externalId`.
  - `GTG_OUTBOX` uses `buildGtgDayActivity` and `gtgExternalId`.
- `Claimed` gains `key: string` (with `workout_id` selected `AS key`) and `outbox: Outbox`.
  - `claim`, `finish`, `retryLater`, `markSent`, `fallBack`, `sendFile`, `settle` and `sendOne` use `row.outbox.table`, `row.outbox.build` and `row.outbox.externalId(row.key)`.
- In cron scope, claim workouts first, then fill the remaining slots with GTG rows:
```ts
const rows = await claim(db, now, id, scope, WORKOUT_OUTBOX);
if (!('userId' in scope) && rows.length < CRON_BATCH) rows.push(...await claim(db, now, id, { limit: CRON_BATCH - rows.length }, GTG_OUTBOX));
```
- `runStravaCron(env, now)` runs `enqueueEndedGtgDays(env.DB, now)` first, only when `gatewayConfig(env)` is set, inside a try/catch that logs.
- `forgetConnection`'s batch also marks pending `strava_gtg_uploads` rows skipped.
- [ ] **Step 1: Write the failing tests.** Each test uses its own date and starts with `quiet()`.
  - `uploads one WeightTraining strength file per user per local day, 60 s per set` (2026-11-02). Sets as in E3, shifted to this date:
    - `runCron(STRAVA_CRON, Date.parse('2026-11-02T05:59:00Z'))` → 0 uploads.
    - At `06:00Z`, exactly 1 upload. Its `fields` are `{ data_type: 'json', name: 'Grease the Groove: Pull-up 6×5, Push-up 4×10', sport_type: 'WeightTraining', description: 'Pull-up 6×5\nPush-up 4×10\n\nLogged with Eddy', trainer: '1', external_id: 'eddy-gtg-2026-11-02' }`, its `filename` is `'eddy-gtg-2026-11-02.json'`, and `file.elapsed_time` is `600`.
    - The row is `{ status: 'done', sent_as: 'file', attempts: 1 }`.
    - Add a set at 18:00 local, then run crons at `06:15Z` and `08:00Z` → still 1 upload.
  - `waits 60 min after the latest window end, across local midnight` (2026-11-09). Window 21:00–23:30, a set at `11:00Z`:
    - Cron at `13:15Z` → 0.
    - Cron at `13:30Z` → 1, with `external_id: 'eddy-gtg-2026-11-09'`.
  - `auto-upload off records the day as skipped; turning it on later does not upload it` (2026-11-16):
    - `setAutoUpload(false)`, cron at `06:00Z` → `{ status: 'skipped', last_error: 'auto_upload_off' }`, 0 uploads.
    - `setAutoUpload(true)`, cron at `06:30Z` → still 0.
  - `no backfill, no row without a connection, no gateway call for a user without GTG sets` (2026-11-23):
    - A user connected at `05:30Z` gets no row from the `06:00Z` cron. A set on 24 Nov means only `'2026-11-24'` is queued, and it uploads at `2026-11-24T06:00Z`.
    - A never-connected user with sets gets no row and no `/v1/token` call.
  - `falls back to a manual activity when Strava cannot process the file` (2026-11-30). Push `fake.fileErrors.push('Unknown exercise_type NOT_A_TYPE')`:
    - `Object.fromEntries(fake.creates[0]!.form!)` matches `{ name: 'Grease the Groove: Pull-up 6×5', sport_type: 'WeightTraining', start_date_local: '2026-11-30T09:00:00Z', elapsed_time: '360', trainer: '1' }`.
    - The row is `{ status: 'done', sent_as: 'manual' }`.
  - In `strava-routes.test.ts`, `DELETE /v1/strava/link` turns a pending GTG row for `'2026-10-19'` into `{ status: 'skipped', last_error: 'disconnected' }`.
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/strava-gtg-uploads.test.ts test/strava-routes.test.ts`.
- [ ] **Step 3: Implement** the `Outbox` generalisation, the claim fill, the cron enqueue and the `forgetConnection` change. Workout behaviour must not change.
- [ ] **Step 4: Run the tests to confirm they pass.** Run the same command, plus `pnpm -C backend exec vitest run test/strava-uploads.test.ts test/strava-upload-file.test.ts && pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Message: `feat(strava): upload each ended GTG day from the 15-minute cron (#25 - GTG days on Strava)`

### Task E6: Query and subrequest budgets with GTG
**Files:** Modify `backend/src/strava/uploads.ts`. Test `backend/test/strava-uploads.test.ts` and `backend/test/strava-gtg-uploads.test.ts`.
**Interfaces:**
- `CLAIM_QUERIES = 2`.
- `CRON_BATCH = Math.min(Math.floor(SUBREQUEST_BUDGET / EXTERNAL_CALLS_PER_ROW), Math.floor((CRON_QUERY_BUDGET - CLAIM_QUERIES - GTG_ENQUEUE_QUERIES) / D1_QUERIES_PER_ROW))`, which is still 4.
- The doc comments say a GTG row costs at most 8 queries.
- [ ] **Step 1: Write the failing tests.**
  - In the constants test, expect `GTG_ENQUEUE_QUERIES + CLAIM_QUERIES + CRON_BATCH * D1_QUERIES_PER_ROW` to be `≤ CRON_QUERY_BUDGET`.
  - New `the 15-minute run stays within QUARTER_HOUR_QUERY_BUDGET with a GTG enqueue, a full sweep and the purges` (2026-12-07):
    - **Setup:**
      - `CRON_BATCH + 1` users, each with an ended day.
      - `fake.processingPolls = POLLS_AFTER_UPLOAD - 1`.
      - One file error per user.
      - `PURGES_PER_CRON` due purges.
    - Run with `countQueries`.
    - **Expected:**
      - queries ≤ `QUARTER_HOUR_QUERY_BUDGET`
      - `fake.external.length` ≤ `SUBREQUEST_BUDGET`
      - `fake.creates.length` is `CRON_BATCH`
      - exactly 1 GTG row is still pending with `claim_id IS NULL`
      - the purges are gone
  - New `no GTG row path costs more than D1_QUERIES_PER_ROW`: the refused-then-manual path with `sent_at = 1` costs exactly `8` queries beyond the claims.
- [ ] **Step 2: Run the tests to confirm they fail.** `pnpm -C backend exec vitest run test/strava-uploads.test.ts test/strava-gtg-uploads.test.ts`. Expected: `CLAIM_QUERIES` isn't exported.
- [ ] **Step 3: Implement** the export, the derived `CRON_BATCH`, and comment updates in `uploads.ts` and `cron.ts`.
- [ ] **Step 4: Run the tests to confirm they pass.** Run the same command, plus `test/bug-reports.test.ts`, which checks the run's subrequest sum.
- [ ] **Step 5: Commit.**
  - Message: `test(strava): GTG uploads stay within the quarter-hour D1 and subrequest budgets (#25 - GTG days on Strava)`

### Task E7: Contracts for GTG Strava uploads
**Files:** Modify `docs/superpowers/plans/00-contracts.md` (§20) and the header comment in `backend/src/strava/uploads.ts`.
- [ ] **Step 1: Write the §20 bullets.**
  - Migration 0023 and `strava_gtg_uploads`.
  - When a day uploads: 60 min after the latest window end.
  - What it contains: done sets with reps > 0, 60 s each, `eddy-gtg-<day>`.
  - Sets logged after the upload are never added.
  - `GTG_OUTBOX` and `GTG_ENQUEUE_QUERIES`.
- [ ] **Step 2: Update the `uploads.ts` header comment** to say that GTG days share the outbox.
- [ ] **Step 3: Run the checks.** `pnpm -C backend typecheck && pnpm -C backend exec vitest run test/strava-gtg-uploads.test.ts`.
- [ ] **Step 4: Confirm** that every number in §20 matches the constants in `uploads.ts` and `gtg-days.ts`.
- [ ] **Step 5: Commit.**
  - Message: `docs: contracts for GTG Strava uploads and the max-test interval (#25 - GTG days on Strava)`

---

## Fuel history and the Home protein link (spec §7)

Facts this track depends on:
- **Live list.** `FuelView`'s `@Query` can't change its predicate, so the selected day's list lives in a child view whose `init` builds the `@Query`. That keeps the list live when old days are edited.
- **Chart bins.** Swift Charts bins `BarMark(unit: .day)` by `Calendar.current`, not by the time zone in settings, so a tap maps to the nearest `DailyProtein`.
- **Logging time.** `FoodSearchView` (line 55) and `ScanFoodView` (line 61) log with no `at:`, so they need a time parameter.
- **Demo data.** Today has "Protein shake" (now − 3 h) and "Chicken breast" (now − 6 h). Yesterday has "Meals" (119 g).
- **List rows.** Rows are combined buttons, so tests match them with `label BEGINSWITH`.

### Task G1: `FuelDay` helpers (pure)
**Files:** Create `ios/Eddy/Features/Fuel/Model/FuelDay.swift`. Test `ios/EddyTests/Fuel/FuelDayTests.swift`.
**Interfaces:** `enum FuelDay`. Days are `DayKey` "YYYY-MM-DD" strings.
- `static func interval(of day: String, timeZone: TimeZone) -> DateInterval?`
- `static func shift(_ day: String, by days: Int) -> String?`
- `static func entryTime(on day: String, now: Date, timeZone: TimeZone) -> Date`. Returns `now` when `day` is today; otherwise 12:00 local on `day`.
- `static func title(_ day: String, today: String, timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String`. Returns "Today", otherwise `eddyWeekdayDate`.
- [ ] **Step 1: Write the failing test.**
```swift
struct FuelDayTests {
    private let sydney = TimeZone(identifier: "Australia/Sydney")!
    private let london = TimeZone(identifier: "Europe/London")!
    private let gb = Locale(identifier: "en_GB")
    private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func intervalIsTheLocalDay() {
        #expect(FuelDay.interval(of: "2026-10-18", timeZone: sydney) == DateInterval(start: at("2026-10-17T13:00:00Z"), end: at("2026-10-18T13:00:00Z")))
        let dst = FuelDay.interval(of: "2026-10-04", timeZone: sydney)
        #expect(dst?.start == at("2026-10-03T14:00:00Z"))
        #expect(dst?.duration == 82_800)   // 23 h: clocks go forward
        #expect(FuelDay.interval(of: "2026-13-01", timeZone: sydney) == nil)
        #expect(FuelDay.interval(of: "nope", timeZone: sydney) == nil)
    }
    @Test func shiftCrossesMonthsAndYears() {
        #expect(FuelDay.shift("2026-10-01", by: -1) == "2026-09-30")
        #expect(FuelDay.shift("2026-01-01", by: -1) == "2025-12-31")
        #expect(FuelDay.shift("2026-10-18", by: 1) == "2026-10-19")
    }
    @Test func pastDayEntriesAreNoonLocalAcrossDSTAndAZoneChange() {
        let now = at("2026-10-19T03:15:00Z")   // 14:15 Mon 19 Oct in Sydney
        #expect(FuelDay.entryTime(on: "2026-10-19", now: now, timeZone: sydney) == now)
        let past = FuelDay.entryTime(on: "2026-10-10", now: now, timeZone: sydney)
        #expect(past == at("2026-10-10T01:00:00Z"))
        #expect(FuelDay.entryTime(on: "2026-10-04", now: now, timeZone: sydney) == at("2026-10-04T01:00:00Z"))
        #expect(DayKey.string(past, timeZone: london) == "2026-10-10")
    }
    @Test func titleIsTodayOrTheDate() {
        #expect(FuelDay.title("2026-10-19", today: "2026-10-19", timeZone: sydney, locale: gb) == "Today")
        #expect(FuelDay.title("2026-10-18", today: "2026-10-19", timeZone: sydney, locale: gb) == "Sun 18 Oct")
    }
}
```
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyTests/FuelDayTests`. Expected: "cannot find 'FuelDay' in scope".
- [ ] **Step 3: Implement.**
  - Parse with a Gregorian calendar in `timeZone`, with a round-trip check against `DayKey.string`.
  - `interval` runs from `startOfDay` to the next day's `startOfDay`.
  - `shift` uses a UTC Gregorian calendar.
  - Get noon via `date(bySettingHour: 12…)` on `interval.start`.
- [ ] **Step 4: Run the test to confirm it passes.** Same command.
- [ ] **Step 5: Commit.**
  - Message: `feat(ios): Fuel day keys, intervals and past-day entry time (#23 - Fuel history)`

### Task G2: `FuelStore.logs(on:)`
**Files:** Modify `ios/Eddy/Features/Fuel/Model/FuelStore.swift`. Test `ios/EddyTests/Fuel/FuelStoreTests.swift`.
**Interfaces:**
- Consumes: `FuelDay.interval`.
- Produces: `func logs(on day: String, timeZone: TimeZone) throws -> [FoodLog]`, which returns the undeleted logs for that local day, newest first. It replaces `todayLogs(now:timeZone:)`, which is removed.
- [ ] **Step 1: Write the failing test.** Change line 62 to `#expect(try store.logs(on: DayKey.string(.now, timeZone: sydney), timeZone: sydney).isEmpty)`, then add:
```swift
@Test func logsOnADayAreThatLocalDayNewestFirst() throws {
    let (container, store, _) = try makeStore()
    _ = container
    let sydney = TimeZone(identifier: "Australia/Sydney")!
    let at = { (iso: String) in ISO8601DateFormatter().date(from: iso)! }
    try store.quickAdd(proteinG: 10, note: "Late", at: at("2026-10-17T12:59:00Z"))      // 23:59 Sat 17
    try store.quickAdd(proteinG: 20, note: "Breakfast", at: at("2026-10-17T20:00:00Z")) // 07:00 Sun 18
    try store.quickAdd(proteinG: 30, note: "Dinner", at: at("2026-10-18T08:00:00Z"))    // 19:00 Sun 18
    try store.quickAdd(proteinG: 40, note: "Midnight", at: at("2026-10-18T13:00:00Z"))  // 00:00 Mon 19
    try store.delete(try store.quickAdd(proteinG: 50, note: "Deleted", at: at("2026-10-18T01:00:00Z")))
    #expect(try store.logs(on: "2026-10-18", timeZone: sydney).map(\.note) == ["Dinner", "Breakfast"])
    #expect(try store.logs(on: "bad", timeZone: sydney).isEmpty)
}
```
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyTests/FuelStoreTests`.
- [ ] **Step 3: Implement.**
  - Use a `FetchDescriptor` over the `FuelDay.interval` bounds, with `SortDescriptor(\.at, order: .reverse)`.
  - An invalid key returns `[]`.
- [ ] **Step 4: Run the test to confirm it passes.** Same command.
- [ ] **Step 5: Commit.**
  - Message: `feat(ios): fetch Fuel logs for any local day (#23 - Fuel history)`

### Task G3: Day paging, and logging on a past day
**Files:**
- Modify `ios/Eddy/Core/Design/EddyChrome.swift` (`EddyPeriodHeader`), `ios/Eddy/Features/Fuel/Views/FuelView.swift`, `ios/Eddy/Features/Fuel/Views/FoodSearchView.swift` and `ios/Eddy/Features/Fuel/Scan/ScanFoodView.swift`.
- Create and test `ios/EddyUITests/FuelUITests.swift`.

**Interfaces:**
- Consumes: G1 and G2.
- Produces:
  - `EddyPeriodHeader.init(…, isNextEnabled: Bool = true, onPrevious:onNext:)`. When disabled, "›" is `.disabled` and drawn in `.ink2`. History's call sites don't change.
  - `FuelView`: `@State private var selectedDay: String?`, where nil means today (so the view rolls over at midnight).
  - A private child view, `FuelDayContent(day: String, isToday: Bool, timeZone: TimeZone, targetG: Double?, onEdit: (FoodLog) -> Void, onDelete: (FoodLog) -> Void, onSaveMeal: () -> Void, onSelectDay: (String) -> Void)`. Its `init` builds a `@Query` over `[FuelDay.interval(shift(day, -6)).start, FuelDay.interval(day).end)`, and it renders the log section and the chart section.
  - `FoodSearchView.logTime: () -> Date` and `ScanFoodView.logTime: () -> Date`, both defaulting to `{ .now }`.
  - Header identifiers `fuelDayTitle`, `fuelPreviousDay` and `fuelNextDay`, labelled "Previous day" / "Next day".
- [ ] **Step 1: Write the failing test.**
```swift
@MainActor
final class FuelUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing", "-eddy-demo-data"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 10))
        return app
    }
    private func row(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    func testPagingBackShowsThatDayAndLogsThere() {
        let app = launch()
        app.buttons["tab-fuel"].tap()
        let title = app.staticTexts["fuelDayTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Today")
        XCTAssertFalse(app.buttons["fuelNextDay"].isEnabled)
        XCTAssertTrue(row(app, "Protein shake").exists)

        app.buttons["fuelPreviousDay"].tap()
        XCTAssertNotEqual(title.label, "Today")
        XCTAssertTrue(app.buttons["fuelNextDay"].isEnabled)
        XCTAssertTrue(row(app, "Meals").waitForExistence(timeout: 5))
        XCTAssertFalse(row(app, "Protein shake").exists)

        app.buttons["fuel-quick-add"].tap()
        let protein = app.textFields["quick-add-protein"]
        XCTAssertTrue(protein.waitForExistence(timeout: 5))
        protein.tap()
        protein.typeText("25")
        app.buttons["quick-add-confirm"].tap()
        XCTAssertTrue(row(app, "Quick add").waitForExistence(timeout: 5))

        app.buttons["fuelNextDay"].tap()
        XCTAssertEqual(title.label, "Today")
        XCTAssertFalse(row(app, "Quick add").exists)
    }
}
```
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyUITests/FuelUITests`. Expected: `fuelDayTitle` never appears.
- [ ] **Step 3: Implement.**
  - `FuelView` keeps its 9-day `@Query` for today's ring. The ring stays on today.
  - Put `EddyPeriodHeader(FuelDay.title(day, today:…), previousLabel: "Previous day", nextLabel: "Next day", …, isNextEnabled: day < today)` above the log list.
  - `onNext` sets `selectedDay = nil` when the next day is today.
  - Pass `FuelDay.entryTime(on: day, now: .now, timeZone:)` to `quickAdd(…at:)` and `logMeal(_:at:)`, and give Search and Scan a `logTime` closure.
  - "Save as meal" uses `(try? store.logs(on: day, timeZone:)) ?? []`.
  - The empty-day text is "Nothing logged today" for today and "Nothing logged" for other days.
  - Delete `FuelView.todayLogs`.
- [ ] **Step 4: Run the tests to confirm they pass.** `ios/scripts/test.sh EddyUITests/FuelUITests EddyUITests/HistoryCalendarUITests`. History is there to catch regressions in the header.
- [ ] **Step 5: Commit.**
  - Message: `feat(ios): page back through Fuel days and log on a past day (#23 - Fuel history)`

### Task G4: Tapping the chart selects a day
**Files:** Modify `ios/Eddy/Features/Fuel/Views/ProteinWeekChart.swift` and `FuelView.swift` (the chart in `FuelDayContent`). Test `ios/EddyTests/Fuel/ProteinMathTests.swift` and `ios/EddyUITests/FuelUITests.swift`.
**Interfaces:**
- Consumes: `DailyProtein` and `ProteinMath.lastDays(_:entries:now:timeZone:)`. Pass `now: FuelDay.entryTime(on: day, …)` so the chart shows the 7 days ending on the selected day.
- Produces:
  - `ProteinWeekChart(days:targetG:selectedDay: String? = nil, onSelect: ((String) -> Void)? = nil)`
  - `static func day(nearest date: Date, in days: [DailyProtein]) -> DailyProtein?`. Returns the day whose midpoint (`date + 12 h`) is within 13 h; otherwise nil.
  - The selected day gets an ink `RuleMark` annotated "\(Int(totalG.rounded())) g".
- [ ] **Step 1: Write the failing tests.**
```swift
// ProteinMathTests
@Test func aChartTapPicksTheNearestDay() {
    let days = ProteinMath.lastDays(3, entries: [], now: at("2026-09-30T02:00:00Z"), timeZone: sydney)
    #expect(ProteinWeekChart.day(nearest: at("2026-09-28T20:00:00Z"), in: days)?.day == "2026-09-29")
    #expect(ProteinWeekChart.day(nearest: at("2026-09-27T15:00:00Z"), in: days)?.day == "2026-09-28")
    #expect(ProteinWeekChart.day(nearest: at("2026-10-05T00:00:00Z"), in: days) == nil)
}
// FuelUITests
func testTappingAChartBarSelectsThatDay() {
    let app = launch()
    app.buttons["tab-fuel"].tap()
    let chart = app.descendants(matching: .any).matching(identifier: "protein-week-chart").firstMatch
    XCTAssertTrue(chart.waitForExistence(timeout: 10))
    for _ in 0..<4 where !chart.isHittable { app.swipeUp() }
    chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()   // two or three days back
    XCTAssertNotEqual(app.staticTexts["fuelDayTitle"].label, "Today")
    XCTAssertTrue(app.buttons["fuelNextDay"].isEnabled)
}
```
- [ ] **Step 2: Run the tests to confirm they fail.** `ios/scripts/test.sh EddyTests/ProteinMathTests EddyUITests/FuelUITests/testTappingAChartBarSelectsThatDay`.
- [ ] **Step 3: Implement.**
  - Add `@State var rawSelection: Date?` with `.chartXSelection(value: $rawSelection)`.
  - In `.onChange`, map the selection through `day(nearest:in:)` and call `onSelect(day.day)`.
  - Draw the selection's `RuleMark` and annotation in `palette.ink`.
  - In `FuelDayContent`, `onSelect` sets `selectedDay`, or nil when the selected day is today.
- [ ] **Step 4: Run the tests to confirm they pass.** Same command, then `bash ios/scripts/check-design.sh`.
- [ ] **Step 5: Commit.**
  - Message: `feat(ios): tap a protein bar to see and open that day (#23 - Fuel history)`

### Task H1: Home protein opens Fuel
**Files:**
- Modify:
  - `ios/Eddy/Core/Notifications/EddyNotificationDelegate.swift` (`AppRoute`)
  - `ios/Eddy/App/RootView.swift` (`follow`)
  - `ios/Eddy/Features/Today/MiniHeatmapCard.swift` (the protein item, around line 97)
  - `ios/Eddy/Features/Today/TodayView.swift` (line 119)
- Test `ios/EddyUITests/FuelUITests.swift`.

**Interfaces:**
- Consumes: `AppModel.open(_ route: AppRoute)` (`AppModel+LiveWorkout.swift:146`).
- Produces:
  - `AppRoute.fuel`, which `follow` maps to `tab = .fuel`.
  - The summary item `EddySummaryItem(key: "Protein", …, identifier: "summaryProtein") { app.open(.fuel) }`.
  - In TodayView: `Button { app.open(.fuel) } label: { ProteinRingCard(size: 110) }.buttonStyle(.eddyLink()).accessibilityIdentifier("todayProtein")`.
- [ ] **Step 1: Write the failing test.**
```swift
func testHomeProteinOpensFuel() {
    let app = launch()
    let tile = app.buttons["summaryProtein"]
    for _ in 0..<5 where !tile.isHittable { app.swipeUp() }
    XCTAssertTrue(tile.waitForExistence(timeout: 5))
    tile.tap()
    XCTAssertTrue(app.buttons["fuel-quick-add"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["tab-fuel"].isSelected)

    app.buttons["tab-today"].tap()
    let card = app.buttons["todayProtein"]
    for _ in 0..<5 where !card.isHittable { app.swipeUp() }
    card.tap()
    XCTAssertTrue(app.buttons["tab-fuel"].isSelected)
}
```
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyUITests/FuelUITests/testHomeProteinOpensFuel`. Expected: `summaryProtein` isn't a button.
- [ ] **Step 3: Implement.** Add the route case, map it in `follow`, add the tile action, and wrap the ring card in the link button.
- [ ] **Step 4: Run the tests to confirm they pass.** `ios/scripts/test.sh EddyUITests/FuelUITests EddyUITests/TabBarUITests EddyTests/LiveWorkoutIntentTests`.
- [ ] **Step 5: Commit.**
  - Message: `feat(ios): tapping protein on Home opens Fuel (#21 - Home protein opens Fuel)`

---

## Sticky titles (spec §8)

XCUITest element frames ignore occlusion, so "no content frame intersects a key" can't be asserted. Two things can:
1. The bar collapsed: its frame shrinks, and the title stays hittable.
2. The bar's pixels, outside the keys and the title, match its colour at rest.

### Task I1: Opaque paper bar at the scroll edge
**Files:** Modify `ios/Eddy/Core/Design/EddyTheme.swift` (`navigationAppearance` around :241, `apply` :209–211, `visit` :316–318). Test `ios/EddyTests/UIKitAppearanceTests.swift`.
**Interfaces:**
- Produces: `static func navigationAppearance(_ palette: EddyPalette, typeSize: DynamicTypeSize, atScrollEdge: Bool) -> UINavigationBarAppearance`, which replaces the `transparent:` label.
- Consumes: `palette.tokens.paper.uiColor` and `palette.resolved(.hairline).uiColor`.
- [ ] **Step 1: Write the failing test.** Add `@Test func theBarIsOpaquePaperAtTheScrollEdge()`, and change the two existing `transparent: false` calls to `atScrollEdge: false`:
```swift
for palette in [EddyPalette.book, .light, .dark] {
    let edge = EddyUIKitAppearance.navigationAppearance(palette, typeSize: .large, atScrollEdge: true)
    #expect(edge.backgroundColor == palette.tokens.paper.uiColor)
    #expect(edge.backgroundEffect == nil)
    #expect(edge.shadowColor == .clear)
    let scrolled = EddyUIKitAppearance.navigationAppearance(palette, typeSize: .large, atScrollEdge: false)
    #expect(scrolled.backgroundColor == palette.tokens.paper.uiColor)
    #expect(scrolled.shadowColor == palette.resolved(.hairline).uiColor)
    EddyUIKitAppearance.apply(palette, typeSize: .large)
    #expect(UINavigationBar.appearance().scrollEdgeAppearance?.backgroundColor == palette.tokens.paper.uiColor)
    #expect(UINavigationBar.appearance().compactScrollEdgeAppearance?.backgroundColor == palette.tokens.paper.uiColor)
}
EddyUIKitAppearance.apply(.book, typeSize: .large)
```
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyTests/UIKitAppearanceTests`. Expected: there's no `atScrollEdge:` argument.
- [ ] **Step 3: Implement.**
  - Both states use `configureWithOpaqueBackground()` with `backgroundColor = paper`.
  - `shadowColor` is `.clear` at the scroll edge and the hairline otherwise.
  - The scroll-edge and compact-scroll-edge appearances pass `atScrollEdge: true` in both `apply` and `visit`.
- [ ] **Step 4: Run the test to confirm it passes.** Same command.
- [ ] **Step 5: Commit.**
  - Message: `fix(ios): the navigation bar is opaque paper at the scroll edge too (#20 - Sticky titles)`

### Task I2: UI test: every tab's title collapses into an opaque bar, in all three themes
**Files:**
- Create `ios/EddyUITests/BarPixels.swift`.
- Modify `ios/EddyUITests/TabBarUITests.swift`.
- Modify only for tabs that fail in Step 4: `ios/Eddy/Features/Train/TrainView.swift`, `ios/Eddy/Features/Body/BodyView.swift`, `ios/Eddy/Features/Fuel/Views/FuelView.swift` and `ios/Eddy/Features/History/Views/HistoryView.swift`.

**Interfaces:**
- Produces:
  - `struct BarPixels { init(_ shot: XCUIScreenshot, pointWidth: CGFloat); func rgba(at p: CGPoint) -> SIMD4<Double>; static func samples(in bar: CGRect, excluding: [CGRect], step: CGFloat) -> [CGPoint] }`
  - `private func assertStickyTitles(theme: String)`
- Consumes:
  - the identifiers `tab-today|train|body|history|fuel` and `openSettings`, and the Train chip `Mobility`
  - the launch arguments `-eddy-ui-testing -eddy-demo-data -eddy-appearance <theme>`
- [ ] **Step 1: Write the failing test.** Add `testTitlesCollapseIntoAnOpaqueBarInBook`, `…InLight` and `…InDark`, each calling `assertStickyTitles(theme:)`. For each of `[("today","Today"),("train","Train"),("body","Body"),("history","History"),("fuel","Fuel")]`:
  1. On Train, tap `Mobility` first.
  2. Record the bar at rest: `let rest = app.navigationBars[title].frame` and `let ref = BarPixels(XCUIScreen.main.screenshot(), pointWidth: app.windows.firstMatch.frame.width).rgba(at: CGPoint(x: rest.minX + 2, y: rest.minY + 2))`.
  3. Drag `app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))`, then call `Thread.sleep(forTimeInterval: 1)`.
  4. Assert:
```swift
let bar = app.navigationBars[title]
XCTAssertLessThan(bar.frame.height, rest.height - 20, "\(title)/\(theme): the large title did not collapse")
XCTAssertTrue(bar.staticTexts[title].isHittable, "\(title)/\(theme): the title left the bar")
let keys = bar.buttons.allElementsBoundByIndex.map { $0.frame.insetBy(dx: -6, dy: -6) }   // key + print shadow
let texts = bar.staticTexts.allElementsBoundByIndex.map { $0.frame.insetBy(dx: -4, dy: -4) }
let pixels = BarPixels(XCUIScreen.main.screenshot(), pointWidth: app.windows.firstMatch.frame.width)
for p in BarPixels.samples(in: bar.frame.insetBy(dx: 0, dy: 1), excluding: keys + texts, step: 4) {
    let d = abs(pixels.rgba(at: p) - ref)
    XCTAssertLessThanOrEqual(d.max(), 0.03, "\(title)/\(theme): content shows in the bar at \(p)")
}
```
  5. Swipe down to restore the screen before moving to the next tab.
- [ ] **Step 2: Run the test to confirm it fails.** `ios/scripts/test.sh EddyUITests/TabBarUITests/testTitlesCollapseIntoAnOpaqueBarInBook`. Expected:
  - Before I1, at least one of Train, Body, Fuel and History fails.
  - After I1, any tab that still fails is one whose bar doesn't follow its scroll view.
- [ ] **Step 3: Fix each failing tab.** Try these in order, and stop at the first that passes:
  1. Remove `.scrollEdgeEffectHidden(true, for: .top)` on Train and Body.
  2. Train only: replace the chips' horizontal `ScrollView` in `.safeAreaBar` with the plain `EddyChips` row Body uses, wrapped in `ViewThatFits(in: .horizontal)` with a two-line fallback.
  3. Fuel only: move `mealsRow`'s horizontal `ScrollView` below the first section.

  `EddyTopBar.swift` stays the only file with toolbar items.
- [ ] **Step 4: Run the tests to confirm they pass.** `ios/scripts/test.sh EddyUITests/TabBarUITests`. This includes the existing `testReselectAtTheRootScrollsToTheTop`.
- [ ] **Step 5: Commit.**
  - Message: `test(ios): every tab's title collapses into an opaque paper bar in Book, Light and Dark (#20 - Sticky titles)`

### Task I3: Check screenshots in the simulator
**Files:** Modify `ios/EddyUITests/ScreenshotTour.swift`.
**Interfaces:** Produces `func testStickyTitles()`. Like `testTour`, it's skipped without `EDDY_SCREENSHOT_DIR`. It writes `sticky-<tab>-rest<suffix>.png` and `sticky-<tab>-scrolled<suffix>.png` for each of the 5 tabs, using the same partial drag as I2.
- [ ] **Step 1: Write the capture.** Launch the app. For each tab, call `tab(name)`, `snap("sticky-\(name)-rest")`, do the drag, call `snap("sticky-\(name)-scrolled")`, then `app.swipeDown()`.
- [ ] **Step 2: Run it in all three themes.** Expected: 30 PNGs in `$TMPDIR/eddy-sticky`.
```bash
cd ios && xcodegen generate --spec project.yml --quiet && for t in book light dark; do TEST_RUNNER_EDDY_SCREENSHOT_DIR="$TMPDIR/eddy-sticky" TEST_RUNNER_EDDY_SCREENSHOT_THEME=$t xcodebuild test -project Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' -only-testing:EddyUITests/ScreenshotTour/testStickyTitles; done
```
- [ ] **Step 3: Inspect each PNG with the Read tool.** If any screenshot fails these checks, go back to I2 Step 3.
  - **At rest:** a large title on paper, with no hairline.
  - **Scrolled:** an inline title in a paper bar with a hairline, and no text, card edge or chart behind the gear, + or Edit keys.
- [ ] **Step 4: Run the checks.** `bash ios/scripts/check-design.sh && ios/scripts/test.sh EddyTests EddyUITests/TabBarUITests`.
- [ ] **Step 5: Commit.**
  - Message: `test(ios): screenshot each tab at rest and scrolled for the sticky bar check (#20 - Sticky titles)`

---

## Nightly snapshots on Workers Free (spec §9)

**Facts:**
- **The mechanism is Cloudflare Queues** (on Workers Free since 2026-02-04). One message per user, consumed with `max_batch_size: 1`.
- **Testing the consumer:** `@cloudflare/vitest-pool-workers` 0.12.21 exports `createMessageBatch(queueName, messages)` and `getQueueResult(batch, ctx)` for this.
- **Testing the producer:** use a recording fake `Queue`. No test may send on the real binding, because with `singleWorker` Miniflare would deliver the message in the background.
- **Deleted users:** account deletion runs `DELETE FROM users`, so the consumer checks that the user still exists before writing.

### Task J1: The loader reads only the exercises it needs
**Files:** Test `backend/test/engine-load.test.ts`.
**Interfaces:** Consumes `loadEngineInput(db: D1Database, userId: string, now: number): Promise<EngineInput>`.
- [ ] **Step 1: Write the test.** `it('reads only the reference exercises the sets name, and none for a user with no history')`:
```ts
const ref = await env.DB.prepare('SELECT id FROM exercises WHERE user_id IS NULL ORDER BY id LIMIT 1').first<{ id: string }>();
const total = await env.DB.prepare('SELECT COUNT(*) AS n FROM exercises WHERE user_id IS NULL').first<{ n: number }>();
expect(total!.n).toBeGreaterThan(100);
const { userId } = await createTestUser(env); const now = Date.now();
await insertWorkout(userId, { startedAt: hoursAgo(5, now), exerciseId: ref!.id, sets: [{ weightKg: 60, reps: 8, rir: 2 }] });
expect([...(await loadEngineInput(env.DB, userId, now)).exercises.keys()]).toEqual([ref!.id]);
const empty = await createTestUser(env);
expect((await loadEngineInput(env.DB, empty.userId, now)).exercises.size).toBe(0);
```
- [ ] **Step 2: Run the test.** `pnpm -C backend exec vitest run test/engine-load.test.ts`. Expected: PASS, because spec §9 says this already works. If it fails, fix `loadEngineExercises`.
- [ ] **Step 3: Implement.** No code change is needed. This is a characterization test.
- [ ] **Step 4: Run the test again.** Same command; it passes.
- [ ] **Step 5: Commit.**
  - Message: `test(backend): the engine loader reads only the exercises it needs (#1 - Cloudflare free tier)`

### Task J2: One user's snapshot at the message's slot time
**Files:** Modify `backend/src/cron/snapshots.ts`. Test `backend/test/snapshots.test.ts`.
**Interfaces:**
- Produces:
  - `export interface SnapshotMessage { user_id: string; at: string }`
  - `export function isSnapshotMessage(body: unknown): body is SnapshotMessage`
  - `export const SNAPSHOT_QUERY_BUDGET = 40`
  - `export async function writeRecoverySnapshot(db: D1Database, msg: SnapshotMessage): Promise<'written' | 'exists' | 'no_user'>`
- Consumes: `loadEngineInput`, `computeTrainingState`, `uuidv7`.
- [ ] **Step 1: Write the failing test.** `describe('writeRecoverySnapshot')`:
  - `it("uses the message's slot time, not the time it runs")`:
    - Seed a workout. Set `at = new Date(Date.now() - 3 * 3_600_000).toISOString()`.
    - The result is `'written'`.
    - The row's `at` equals `at`, `TrainingState.parse(JSON.parse(row.state)).as_of` equals `at`, and `params_version` equals `ENGINE_PARAMS_VERSION`.
  - `it('a redelivered message is a no-op that runs no engine')`: with `countQueries`, the result is `'exists'`, `counted.queries` is `1`, and there is exactly 1 row.
  - `it('a deleted user is skipped, not retried')`: `{ user_id: crypto.randomUUID(), at }` gives `'no_user'` and writes no row.
  - `it('fits the D1 budget of one invocation')`: `counted.queries ≤ SNAPSHOT_QUERY_BUDGET`, and `SNAPSHOT_QUERY_BUDGET < 50`.
  - `it('rejects malformed bodies')`:
    - `isSnapshotMessage({ user_id: 'u', at: 'nope' })` is false.
    - `isSnapshotMessage(null)` is false.
    - `isSnapshotMessage({ user_id: 'u', at: '2026-10-19T17:00:00.000Z' })` is true.
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/snapshots.test.ts`.
- [ ] **Step 3: Implement `writeRecoverySnapshot`.**
  - Check both conditions in one query: `SELECT (SELECT 1 FROM users WHERE id = ?1) AS user, (SELECT 1 FROM recovery_snapshots WHERE user_id = ?1 AND at = ?2) AS done`.
  - Run the engine with `now = Date.parse(msg.at)`.
  - Write with `INSERT OR IGNORE`, using `at = msg.at`.
  - The old `writeRecoverySnapshots` loop stays until J4.
- [ ] **Step 4: Run the test to confirm it passes.** Same command.
- [ ] **Step 5: Commit.**
  - Message: `feat(backend): write one user's recovery snapshot at the night's slot time (#1 - Cloudflare free tier)`

### Task J3: Queue consumer, one engine run per invocation
**Files:**
- Modify `backend/src/cron/snapshots.ts`, `backend/src/index.ts` (add `queue`), `backend/src/env.ts`, `backend/wrangler.jsonc` and `backend/scripts/deploy.sh`.
- Test `backend/test/snapshots.test.ts`.

**Interfaces:**
- `export const SNAPSHOT_QUEUE = 'eddy-snapshots'`
- `export const SNAPSHOT_RETRY_DELAY_S = 300`
- `export async function consumeSnapshotBatch(batch: MessageBatch<unknown>, env: Env): Promise<{ ran: number }>`
- In `index.ts`: `queue: (batch, env) => consumeSnapshotBatch(batch, env).then(() => undefined)`.
- In `Env`: `SNAPSHOT_QUEUE: Queue<SnapshotMessage>`.
- In `wrangler.jsonc`: `"queues": { "producers": [{ "binding": "SNAPSHOT_QUEUE", "queue": "eddy-snapshots" }], "consumers": [{ "queue": "eddy-snapshots", "max_batch_size": 1, "max_retries": 3, "retry_delay": 300 }] }`.
- [ ] **Step 1: Write the failing test.** Add `describe('snapshot queue consumer')`, with `msg = (id, body) => ({ id, timestamp: new Date(), attempts: 1, body })`:
  - `it('runs one user per invocation and retries the rest')`:
    - Three new users A, B and C, all with the same `at`. Build the batch with `createMessageBatch(SNAPSHOT_QUEUE, [msg('a',…), msg('b',…), msg('c',…)])`, call `worker.queue(batch, env, ctx)`, then `getQueueResult(batch, ctx)`.
    - `explicitAcks` is `['a']`.
    - `retryMessages` is `[{ msgId: 'b', delaySeconds: 0 }, { msgId: 'c', delaySeconds: 0 }]`.
    - Exactly 1 row exists for A, B and C at that `at`.
  - `it('a failure is retried later and does not ack')`: with `{ ...env, DB: failingDb }`, `retryMessages` is `[{ msgId: 'a', delaySeconds: SNAPSHOT_RETRY_DELAY_S }]` and `explicitAcks` is `[]`.
  - `it('acks a malformed message without running')`: the body `{ nope: 1 }` gives `explicitAcks` `['a']`, and the function returns `{ ran: 0 }`.
  - `it('the consumer takes one message at a time')`: `import config from '../wrangler.jsonc?raw'`. `config` must match `/"max_batch_size":\s*1\b/` and `/"binding":\s*"SNAPSHOT_QUEUE"/`.
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/snapshots.test.ts`.
- [ ] **Step 3: Implement.**
  - Handle only `batch.messages[0]`:
    - Ack a malformed message and log it.
    - Otherwise call `writeRecoverySnapshot`, then `ack()`.
    - If that throws, `retry({ delaySeconds: SNAPSHOT_RETRY_DELAY_S })` and log it.
  - Every other message in the batch gets `retry({ delaySeconds: 0 })`.
  - Wire up `index.ts`, `Env` and `wrangler.jsonc`, with a comment.
  - In `deploy.sh`, before `wr deploy`, add `wr queues list | grep -q eddy-snapshots || wr queues create eddy-snapshots`, plus a matching `--check` line.
- [ ] **Step 4: Run the test to confirm it passes.** `pnpm -C backend exec vitest run test/snapshots.test.ts && pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Message: `feat(backend): snapshot queue consumer runs one user per invocation (#1 - Cloudflare free tier)`

### Task J4: The nightly cron queues one message per user
**Files:** Modify `backend/src/cron/snapshots.ts` (remove `writeRecoverySnapshots`) and `backend/src/cron.ts`. Test `backend/test/snapshots.test.ts`, replacing the two existing `runCron` tests.
**Interfaces:**
- `export const SNAPSHOT_SEND_BATCH = 100`
- `export async function enqueueRecoverySnapshots(env: Env, scheduledTime: number): Promise<{ enqueued: number }>`
- The non-`STRAVA_CRON` branch in `cron.ts` calls `ctx.waitUntil(enqueueRecoverySnapshots(env, controller.scheduledTime))`.
- [ ] **Step 1: Write the failing test.** Use a fake producer that records into `sent: SnapshotMessage[]` and `calls: number[]` (the `sendBatch` lengths). `runCron(t, fakeEnv)` calls `worker.scheduled(createScheduledController({ scheduledTime: new Date(t), cron: '0 17 * * *' }), fakeEnv, ctx)`.
  - `it("enqueues one message per user, all with the night's slot time, in one D1 query and no engine run")`, with 3 users and `countQueries`:
    - `queries` is `1`.
    - The set of `at` values is `{new Date(t).toISOString()}`.
    - All 3 ids are present, and `sent.length` equals `COUNT(*) FROM users`.
    - Every value in `calls` is at most `SNAPSHOT_SEND_BATCH`.
    - There are 0 rows at `t`.
  - `it('each enqueued message, delivered and redelivered, leaves one row per user')`: consume each message twice through `worker.queue(createMessageBatch(...))`. There is 1 row per user.
  - `it('a later night adds a second row')`: run `t`, then `t + 86_400_000`. There are 2 rows.
- [ ] **Step 2: Run the test to confirm it fails.** `pnpm -C backend exec vitest run test/snapshots.test.ts`.
- [ ] **Step 3: Implement.**
  - Run `SELECT id FROM users ORDER BY id`.
  - Compute `at = new Date(scheduledTime).toISOString()` once.
  - Call `sendBatch` in chunks of `SNAPSHOT_SEND_BATCH`.
  - Delete `writeRecoverySnapshots` and point `scheduled` at the new function.
- [ ] **Step 4: Run the tests to confirm they pass.** `pnpm -C backend exec vitest run test/snapshots.test.ts test/bug-reports.test.ts && pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Message: `feat(backend): the nightly cron fans snapshots out on Cloudflare Queues, one message per user (#1 - Cloudflare free tier)`

### Task J5: Free-tier limits note
**Files:** Create `docs/cloudflare-free-tier.md`.
- [ ] **Step 1: Write the note.**
  - **Limits table.** Each row cites its URL and the check date, 2026-10-19:

    | Limit (Workers Free) | Value | Source |
    |---|---|---|
    | CPU | 10 ms per invocation | developers.cloudflare.com/workers/platform/pricing |
    | Subrequests | 50 per invocation | workers/platform/limits |
    | Requests | 100k a day, reset at 00:00 UTC | workers/platform/limits |
    | Cron triggers | 5 per account, shared with strava-gateway | workers/platform/limits |
    | D1 queries | 50 per invocation | d1/platform/limits |
    | D1 rows | 5M read and 100k written a day | d1/platform/pricing |
    | D1 storage | 500 MB per database, 5 GB per account | d1/platform/limits |
    | KV | 1,000 writes a day | workers/platform/pricing |
    | R2 | 10 GB-month | r2/pricing |
    | Queues | 10,000 operations a day, 24 h retention | changelog 2026-02-04, queues/platform/pricing |

  - **How Eddy fits:**
    - The 15-minute run spends at most 48 D1 queries.
    - Each snapshot invocation handles one user, with a budget of 40 queries and about 5 ms of CPU.
    - A night costs about 3 queue operations per user, so 10,000 a day covers roughly 3,000 users.
  - **When to move to Workers Paid ($5 a month):** any of these is a signal.
    - "exceeded CPU" errors appear in observability
    - more than 50k requests a day
    - more than 2.5M D1 rows read a day
    - more than 500 KV writes a day
    - a database over 400 MB
    - more than 10 GB of R2
    - snapshot messages expiring past the 24 h retention
- [ ] **Step 2: Check the note against the code.** `grep -n "QUERY_BUDGET\|SNAPSHOT_" backend/src/cron.ts backend/src/cron/snapshots.ts`. Every number in the note must match.
- [ ] **Step 3: Correct any number that doesn't match.**
- [ ] **Step 4: Run the full backend suite.** `pnpm -C backend exec vitest run && pnpm -C backend typecheck`.
- [ ] **Step 5: Commit.**
  - Message: `docs: Cloudflare free-tier limits Eddy depends on, and when to move to Workers Paid (#1 - Cloudflare free tier)`

---

## Finish

### Task Z: Full verification and the PR
- [ ] **Step 1: Run everything.** `pnpm test && pnpm typecheck && ios/scripts/test.sh`. Every suite must pass, including EddyUITests and EddyWidgetsTests. Paste the summary lines into the PR body.
- [ ] **Step 2: Check the design rules.** `bash ios/scripts/check-design.sh`. It must exit 0.
- [ ] **Step 3: Check the migrations.**
  - `ls backend/migrations | tail -3` lists `0021_bug_report_kind.sql`, `0022_gtg_max_test_interval.sql` and `0023_strava_gtg_uploads.sql`.
  - `grep -n '"queues"' backend/wrangler.jsonc` shows the snapshot queue.
- [ ] **Step 4: Push the branch.** Get approval to push first; this is an outward-facing step.
  - Push with `git push -u origin claude/open-issues-batch`, using the `edkranz` account (`GH_TOKEN=$(gh auth token --user edkranz)`). Do not switch the active gh account.
- [ ] **Step 5: Open the PR.** Use `gh pr create` with that token.
  - The body lists one section per issue, each headed by the issue number with its title.
  - It includes `Closes #1, #20, #21, #22, #23, #24, #25` and `Part of #16 - Max test reminders`.
  - It states two deploy notes:
    - `scripts/deploy.sh` now creates the `eddy-snapshots` queue.
    - The app's sync contract moves to 5.

---

## Skills (spec §13, added mid-build)

### Task K1: A ladder step opens its exercise
**Files:** Modify `ios/Eddy/Features/Body/Skills/SkillDetailView.swift` (`ladderSection`, about :180–200) and `SkillStepRow.swift`. Test `ios/EddyUITests/SkillsUITests.swift` (new).
**Interfaces:**
- A step with an `exerciseId` is a `NavigationLink { ExercisePageView(exerciseId:) }`, styled like `PlanCardView`'s exercise rows (`EddyChevron`, `.eddyRowTapArea()`).
- "Make current step" (the existing `pendingStep` confirmation) moves to `.swipeActions` and `.contextMenu` on the row.
- [ ] Write the UI test (Train → Skills → a goal → tap a step → the exercise page appears). Compile it. Implement. Compile. Commit: `feat(ios): tapping a skill step opens its exercise (skills: step opens exercise)`.

### Task K2: Variant exercises count for a step
**Files:** `backend/src/shared/skills.ts` (`alt_exercise_ids` on reps/hold/negatives), `backend/src/engine/skills.ts` (`stepExerciseIds`, used by `evaluateGoal`), `data/src/skills.ts` (validate alternates), `data/skills/{pistol-shrimp,dips,push-up,nordic-curl}.json` (curated), regenerated `backend/seed/reference.sql`, `ios/Eddy/Resources/reference.json`, `data/version.json`; `ios/Eddy/Core/Models/SkillCriterion.swift` (`altExerciseIds`, `countingExerciseIds`). Tests: `backend/test/engine-skills-evaluate.test.ts`, `data/test/skills.test.ts`, `data/test/skills-data.test.ts`.

### Task K3: The backend starts a new goal where the athlete already is
**Files:** `backend/src/engine/skills.ts` (`stepAchieved`, `inferStartStepId`), `backend/src/skills/goals.ts` (`setSkillGoals` uses it for a new goal with no `current_step_id`), `backend/src/mcp/tools/skills.ts` (description). Tests: `backend/test/engine-skills-scoring.test.ts`, `backend/test/skills-goals.test.ts`.
- `inferStartStepId(steps: EngineSkillStep[], sets: SkillSet[], bodyweightKg: number | null): string | null`: the first step in ladder order that is not achieved and whose prerequisites (within the skill) are all achieved; the last step when all are; `firstStepId` when none is.
- Achieved = `scoreSession(criterion, sessionSets).met` for at least one workout's sets of `stepExerciseIds(step)`. Measurement and self-assessed steps are never achieved.

### Task K4: The app starts a new goal where the athlete already is
**Files:** `ios/Eddy/Features/Body/Skills/SkillHistoryInference.swift` (new: Swift port of `qualifies`/`scoreSession` and `inferStartStepId`), `SkillGoalActions.swift` (`addGoal` uses it on add and on resuming a goal without a step), `AddSkillGoalSheet.swift` (says where it started), `ios/Eddy/Features/History/Data/HistoryStore.swift` (sets with `side` and `durationS`). Tests: `ios/EddyTests/SkillHistoryInferenceTests.swift`, `ios/EddyTests/SkillTreeLogicTests.swift`.
