---

description: "Task list for Artifactory iOS Build Browser"
---

# Tasks: Artifactory iOS Build Browser

**Input**: Design documents from `/specs/001-artifactory-ios-builds/`

**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/](./contracts/), [quickstart.md](./quickstart.md)

**Tests**: Included. The plan lists XCTest files under `TophatTests/Artifactory/`, and the project standard is to prove behavior with tests. Write each test task first and confirm it fails before its implementation task.

**Organization**: Grouped by user story. Foundation first, then US1 (P1, MVP), US2 (P1), US3 (P2), US4 (P3).

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependency on an incomplete task)
- **[Story]**: US1 to US4, matching spec.md
- Paths are relative to the repository root

## Conventions (apply to every task)

- Tabs for indentation, match surrounding Swift style, follow `.swiftlint.yml`. No em dashes in comments or strings.
- `Tophat/` and `TophatTests/` are Xcode synchronized folders: new `.swift` files placed there are compiled automatically. Do not edit `project.pbxproj` for new files. The only project-file edit is T001.
- Never log, print, or interpolate the token into any string, URL, or error (FR-006).
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`), matching the existing `URLReaderTests`, not XCTest.
- Build check command: `xcodebuild -project Tophat.xcodeproj -scheme Tophat -destination 'platform=macOS' build`. Test command: `xcodebuild -project Tophat.xcodeproj -scheme TophatTests -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" test` (the `Tophat` scheme has no test action; append `CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY=""` to builds too when no Mac Development certificate is installed).

---

## Phase 1: Setup

**Purpose**: Project wiring and ground truth about the real repository.

- [X] T001 Link the existing SimpleKeychain package product to the `Tophat` app target in `Tophat.xcodeproj/project.pbxproj`: add a `PBXBuildFile` and a Frameworks build-phase entry for the `Tophat` target, and add a `SimpleKeychain` entry to that target's `packageProductDependencies`, reusing the existing `XCRemoteSwiftPackageReference "SimpleKeychain"` (id `4D94A0BF2F34B4FB00916167`). Mirror how the GitHub Actions extension target references it. Verify with the build command; no other project-file changes.
- [X] T002 [P] Create empty directories `Tophat/Utilities/Artifactory/`, `Tophat/Views/Artifactory/`, `TophatTests/Artifactory/Fixtures/` (add a `.gitkeep` only if needed to commit them; remove it once real files land).
- [X] T003 Capture ground truth from the real repository (**needs the user's Artifactory token; ask for it via a secure prompt, never in chat or files**). Run quickstart step 2. Save a trimmed, redacted AQL response as `TophatTests/Artifactory/Fixtures/aql-response.json`. Record in `specs/001-artifactory-ios-builds/research.md`: R1 (where branch lives, which extensions exist, final filter rules) and R3 (Bearer accepted or Basic needed). If no token is available, write a contract-shaped fixture from `contracts/artifactory-api.md`, mark R1 and R3 "UNVERIFIED" in research.md, and tell the user these must be re-checked before release.

---

## Phase 2: Foundational (blocks all user stories)

**Purpose**: Types, Keychain access, parser, and HTTP client every story depends on.

- [X] T004 [P] Create `Tophat/Utilities/Artifactory/ArtifactoryError.swift`: `ArtifactoryError` enum with cases `unauthorized` (401), `forbidden` (403), `notFound` (404), `server(status: Int)`, `network(String)`, `malformedResponse`, conforming to `LocalizedError` with user-facing text from `contracts/menu-ui.md`. No case or message may carry the token.
- [X] T005 [P] Create `Tophat/Models/ArtifactoryBuild.swift`: `struct ArtifactoryBuild: Identifiable, Equatable, Sendable` with `id`, `branch`, `builtAt`, `fileName`, `downloadPath` per `data-model.md`.
- [X] T006 [P] Create `Tophat/Utilities/Artifactory/ArtifactoryTokenStore.swift`: `protocol TokenStoring { func read() -> String?; func save(_ token: String) throws; func delete() throws }` (Sendable) and `KeychainTokenStore` using `SimpleKeychain` with key `ArtifactoryAccessToken`. Add a doc comment stating the Keychain service name SimpleKeychain uses, so quickstart's `security` commands can be filled in.
- [X] T007 [P] Write `TophatTests/Artifactory/ArtifactoryBuildParserTests.swift` (expect failure until T009): parses the T003 fixture; sorts newest first; trims to 20; drops duplicates by `id`; drops non-simulator extensions (e.g. `.ipa`); branch resolution order from research R1 (property, path segment, file name, raw file name); tolerates missing `properties`; parses ISO 8601 with fractional seconds; malformed JSON throws `malformedResponse`.
- [X] T008 [P] Write `TophatTests/Artifactory/ArtifactoryClientTests.swift` using a `URLProtocol` stub (expect failure until T010): `validateToken` maps 200 to success, 401 to `unauthorized`, 403 to `forbidden`, 5xx to `server`, transport error to `network`; every request carries `Authorization: Bearer <token>`; AQL request is a POST to `/artifactory/api/search/aql` with the query from `contracts/artifactory-api.md`; `download` writes to a unique temp directory using the build's file name, returns 404 as `notFound`; the token never appears in any request URL; a 302 to a different host is followed without the `Authorization` header, and a 302 to the same host keeps it.
- [X] T009 Create `Tophat/Utilities/Artifactory/ArtifactoryBuildParser.swift`: `enum ArtifactoryBuildParser { static func parse(_ data: Data) throws -> [ArtifactoryBuild] }` implementing the rules T007 checks. Make T007 pass. Depends on T003, T005, T007.
- [X] T010 Create `Tophat/Utilities/Artifactory/ArtifactoryClient.swift`: `protocol ArtifactoryAPI: Sendable { validateToken(_:), recentBuilds(token:), download(_:token:) -> URL, cleanUpStaleDownloads() }` and `ArtifactoryClient` implementing it with an injected `URLSession`. Base URL constant `https://taskrabbit.jfrog.io/artifactory`, repo `mobile_artifacts`. Auth header built in exactly one private function (so switching to Basic per research R3 is a one-place change). Map status codes to `ArtifactoryError`. Download to `temporaryDirectory/<UUID>/<fileName>`, using a per-download `URLSessionTaskDelegate` whose `willPerformHTTPRedirection` strips `Authorization` when the redirect host differs (real downloads 302 to S3); `cleanUpStaleDownloads` removes leftover Tophat Artifactory temp directories (use a fixed parent folder name such as `TophatArtifactory`). Make T008 pass. Depends on T004, T005, T008, T009.

**Checkpoint**: `xcodebuild test` passes for parser and client tests. Foundation ready.

---

## Phase 3: User Story 1 - Browse builds and run one on the simulator (P1) 🎯 MVP

**Goal**: With a token already in the Keychain, the menu shows recent builds (branch, relative build time) and one button per row downloads, installs, and launches that build on the simulator.

**Independent Test**: Seed the token with `security add-generic-password` (service name from T006's doc comment, account `ArtifactoryAccessToken`), launch Tophat, open the drop down, click Run on a row, see the app running on the simulator (quickstart steps 5 and 6).

### Tests for User Story 1

- [X] T011 [P] [US1] Write `TophatTests/Artifactory/ArtifactoryBuildsModelTests.swift` with fakes for `ArtifactoryAPI`, `TokenStoring`, and the install closure (expect failure until T013). Cover: token present then `loaded`; zero builds then `empty`; API error then `failed` keeping prior rows; token missing then `needsToken(.missing)` and zero network calls; install transitions `idle -> downloading -> installing -> succeeded -> idle`; install failure then `failed` and temp file removed; second start on a build in progress is ignored (FR-011); recipe passed to the install closure has `.file` source and hints `Platform.iOS` / `DeviceType.simulator`; `cleanUpStaleDownloads` called at init.

### Implementation for User Story 1

- [X] T012 [US1] Add a throwing entry point to `Tophat/Utilities/LaunchAppAction.swift`: `func install(recipes: [InstallRecipe], context: OperationContext? = nil) async throws` that calls `installCoordinator.install`. Change the existing `callAsFunction(recipes:context:)` to call it inside its current `do/catch` so existing behavior (error alert via `ErrorNotifier`) is unchanged. Reason: today `LaunchAppAction` swallows errors, so the model could not show per-row success or failure. Keep the diff minimal.
- [X] T013 [US1] Create `Tophat/Utilities/Artifactory/ArtifactoryBuildsModel.swift`: `@MainActor @Observable final class ArtifactoryBuildsModel` with `tokenState`, `listState`, `installStates` per `data-model.md`; `init(api:tokenStore:install:)` where `install` is `(InstallRecipe, OperationContext) async throws -> Void`; `load()` (reads token, calls `recentBuilds`, sets state); `install(_ build:)` (guard duplicate, download, build recipe with `.file(url:)` and `.hinted(platformHint: .iOS, destinationHint: .simulator)`, call install, always delete the temp directory, set states; also call `OperationContext(applicationDisplayName: build.branch)` so status text reads sensibly); prune stale install states. Calls `api.cleanUpStaleDownloads()` once at init. Make T011 pass. Depends on T010, T012.
- [X] T014 [P] [US1] Create `Tophat/Views/Artifactory/ArtifactoryBuildRow.swift` per `contracts/menu-ui.md`: branch (single line, tail truncation, tooltip with full name), relative build time (tooltip with absolute date), one trailing button reflecting `BuildInstallState` (Run / progress / check / Retry), VoiceOver label "Run <branch> on simulator" and combined element label "branch, built <relative time>". Use `Theme.Size` metrics and existing menu button styles (`InlineButtonStyle` or `.menuItem`), no new colors.
- [X] T015 [US1] Create `Tophat/Views/Artifactory/ArtifactoryBuildsSection.swift`: `CollapsibleSection("Artifactory Builds", expanded:)` with `@AppStorage("ShowArtifactoryBuilds")` default true; renders `loading`, `empty`, `failed` (with Retry), `loaded` (rows in a `ScrollView` height-capped to about 5 rows) and a plain-text `needsToken` placeholder (buttons come in US2); calls `model.load()` when first shown. Depends on T013, T014.
- [X] T016 [US1] Wire up. In `Tophat/TophatApp.swift` add `let artifactoryBuildsModel: ArtifactoryBuildsModel` to `AppDelegate`, created in `init()` after `launchApp` exists, passing `ArtifactoryClient(session: .shared)`, `KeychainTokenStore()`, and `{ recipe, context in try await self.launchApp.install(recipes: [recipe], context: context) }` (adjust to avoid capturing `self` before `super.init()`). Add `.environment(self.artifactoryBuildsModel)` to the `MainMenu()` chain in `applicationDidFinishLaunching`. In `Tophat/Views/MainMenu.swift` insert `ArtifactoryBuildsSection()` between the Quick Launch `if/else` block and `DeviceList()`, with the same horizontal padding and a trailing `Divider` consistent with neighbors. Depends on T015.
- [X] T017 [P] [US1] Create `Tophat/Utilities/Artifactory/ArtifactoryAPIStub.swift`, wrapped in `#if DEBUG`: a stub `ArtifactoryAPI` and in-memory `TokenStoring` returning fixture builds, selected by launch argument `-ArtifactoryStub <missing|rejected|noaccess|loaded|empty|failed|many>` in `TophatApp.swift`. Used for pixel review without a live token (research R12). Must not compile into release builds and must not appear in any user-facing setting.
- [ ] T018 [US1] Verify US1: build and run all tests; run the app with `-ArtifactoryStub loaded` and check layout; then with a real seeded token run quickstart steps 5 and 6 and tick SC-003 and SC-004. Fix defects found.
  - **Status 2026-12-14**: Done: build, 74 tests green, section rendered offscreen in every state (loaded rows, empty, failed, missing, rejected, noaccess; light and dark), app smoke-launched in stub mode, and a real-repository run of the model (list, authenticated download through the S3 redirect, zip contains a simulator `Taskrabbit.app`, simulator hints on the recipe). **Not done**: clicking Run in the real menu and installing on a real simulator (needs a person at the menu; quickstart steps 5 and 6).

**Checkpoint**: MVP works end to end when a token already exists.

---

## Phase 4: User Story 2 - Provide a token on first use (P1)

**Goal**: No token in the Keychain leads to a prompt; a valid token is verified, saved, and the list loads without further setup.

**Independent Test**: Delete the Keychain item, open the drop down, see the missing-token state, enter a bad token (rejected, nothing saved), then a good token (saved, list loads), relaunch (no prompt). Quickstart steps 3 and 4.

### Tests for User Story 2

- [X] T019 [P] [US2] Extend `TophatTests/Artifactory/ArtifactoryBuildsModelTests.swift` (expect failure until T020): `submit(token:)` with valid token saves, sets `present`, loads; 401 result not saved and returns a rejected result; 403 not saved and returns no-access; network error not saved; whitespace-only input rejected without a network call; surrounding whitespace trimmed; cancel path leaves state and Keychain unchanged; no published property or error string contains the token.

### Implementation for User Story 2

- [X] T020 [US2] In `ArtifactoryBuildsModel.swift` add `func submit(token: String) async -> TokenSubmissionResult` (`.saved`, `.rejected`, `.noAccess`, `.failed(message)`): trim, call `api.validateToken`, on success `tokenStore.save`, set `tokenState = .present`, call `load()`. Make T019 pass. Depends on T013.
- [X] T021 [P] [US2] (Revised: now `Tophat/Views/Artifactory/ArtifactoryTokenEntry.swift`, an inline form in the section instead of a floating panel.) Create `Tophat/Views/Artifactory/ArtifactoryTokenPanel.swift` per `contracts/menu-ui.md`: title "Artifactory Token", one `SecureField`, **Save** (default action, disabled when empty or validating, spinner while validating) and **Cancel**, inline error text from `TokenSubmissionResult`, dismiss through `customWindowPresentation`, clear the field on dismiss. Model it on `Tophat/Views/LaunchFromURLPanel.swift`.
- [X] T022 [US2] Update `ArtifactoryBuildsSection.swift`: for `needsToken(.missing)` show "Add an Artifactory token to see builds." and an **Enter Token…** button presenting `ArtifactoryTokenPanel` with `.floatingPanel(isPresented:)` exactly as `Tophat/Views/LaunchFromLocationMenuItem.swift` does, forwarding `.environment(model)` into the panel (panels are a new SwiftUI context). Depends on T020, T021.
- [ ] T023 [US2] Verify US2: quickstart steps 3 and 4 plus step 8 (secrecy: token absent from logs, UI, and process arguments). Also check `-ArtifactoryStub missing` layout. Fix defects found.
  - **Status**: Done: all submit paths covered by tests; real token accepted by the real server and saved through the model. **Not done**: typing a token into the panel in the running app and relaunching to confirm no prompt (quickstart steps 3 and 4, Keychain write by the real app).

**Checkpoint**: A new user can go from zero to a running build.

---

## Phase 5: User Story 3 - Recover when the stored token stops working (P2)

**Goal**: A rejected or under-privileged stored token produces a clear message and a path to replace it.

**Independent Test**: Store an invalid token, open the drop down, see "rejected" with **Enter New Token…**, enter a valid one, list loads and the Keychain holds only the new token. Quickstart step 7, last bullet.

### Tests for User Story 3

- [X] T024 [P] [US3] Extend `ArtifactoryBuildsModelTests.swift` (expect failure until T025): 401 on list sets `tokenState = .rejected` and `listState = .needsToken(.rejected)`; 403 on list sets `needsToken(.noAccess)`; 401 during download marks that build `failed` and sets `.rejected`; a valid `submit(token:)` after rejection replaces the stored token and loads.

### Implementation for User Story 3

- [X] T025 [US3] In `ArtifactoryBuildsModel.swift` add one shared error handler used by `load()` and `install(_:)` that maps `unauthorized` and `forbidden` to the states above. Make T024 pass. Depends on T020.
- [X] T026 [US3] Update `ArtifactoryBuildsSection.swift` for `needsToken(.rejected)` ("Your Artifactory token was rejected.") and `needsToken(.noAccess)` ("This token cannot read mobile_artifacts.") with an **Enter New Token…** button reusing the T022 panel presentation. Depends on T025.
- [ ] T027 [US3] Verify US3 with `-ArtifactoryStub rejected` and `noaccess` for layout, then with a deliberately invalid real token. Fix defects found.
  - **Status**: Done: tests for 401/403 on list and download, stub modes `rejected` and `noaccess` rendered. **Not done**: a real invalid token in the running app.

**Checkpoint**: Expired tokens no longer strand users.

---

## Phase 6: User Story 4 - Refresh and keep the list current (P3)

**Goal**: Manual refresh plus a freshness check on open (60 s), without losing visible rows while reloading.

**Independent Test**: Publish or simulate a new build, click refresh, new build appears at top; open and close the menu repeatedly within 60 s and confirm only one network request. Quickstart steps 5 and 7 (refresh bullets).

### Tests for User Story 4

- [X] T028 [P] [US4] Extend `ArtifactoryBuildsModelTests.swift` with an injected clock (expect failure until T029): `refresh()` always reloads; `refreshIfStale()` reloads when last load is older than 60 s and does nothing when newer; previous rows remain visible while `loading`; overlapping loads coalesce into one request.

### Implementation for User Story 4

- [X] T029 [US4] In `ArtifactoryBuildsModel.swift` add `lastLoadedAt`, an injectable `now: () -> Date`, `refresh()`, and `refreshIfStale()`, with in-flight coalescing. Keep prior builds in `loading` state. Make T028 pass. Depends on T013.
- [X] T030 [US4] Update `ArtifactoryBuildsSection.swift`: refresh button in the section header (disabled while loading, spinner glyph while loading), and call `refreshIfStale()` each time the menu content appears. Depends on T029, T015.
- [ ] T031 [US4] Verify US4 per the independent test. Fix defects found.
  - **Status**: Done: refresh, 60 s staleness, coalescing, and rows kept while loading covered by tests; refresh control rendered. **Not done**: confirming in the running app that reopening the menu triggers `refreshIfStale` (relies on `scenePhase` becoming active, same trigger `DeviceList` uses).

**Checkpoint**: All four stories work independently and together.

---

## Phase 7: Polish & Cross-Cutting

- [ ] T032 [P] Pixel review per quickstart step 9 in light and dark appearance using `-ArtifactoryStub` states (`missing`, `rejected`, `noaccess`, `loaded`, `empty`, `failed`, `many`) and a 60-character branch name. Compare against Quick Launch and Device list sections. Fix anything off, including unrelated issues noticed nearby, and list unrelated ones in the final report.
  - **Status**: Partly done offscreen. SwiftUI's offscreen renderer cannot draw `ScrollView` or the circular spinner, so the scroll cap (200 pt, about 5 rows), the spinner, and real-menu alignment still need a look in the running app.
- [ ] T033 [P] Run `mint run swiftlint` and fix warnings in new files. Report any pre-existing lint warnings or flaky tests seen, without fixing unrelated ones silently.
  - **Status**: SwiftLint and Mint are not installed on this machine, so `mint run swiftlint` was not run. A manual scan of all new and changed Swift files found no trailing whitespace, space indentation, double blank lines, missing final newline, or em dashes. Run `mint run swiftlint` before merging.
- [X] T034 Secrecy audit: search all new files for logging or string interpolation that could include the token (`grep -n "token" Tophat/Utilities/Artifactory Tophat/Views/Artifactory`), confirm `log.*` calls never receive token values or request headers, and run quickstart step 8.
  - No `log.*`, `print`, or string interpolation of the token exists in the new files; the token appears only in the `Authorization` header (one function), the Keychain store, and method parameters. The redirect test proves it is not forwarded to the storage host. Ran with a real token: it was passed to `curl` via stdin config and never placed in process arguments. **Not done**: quickstart step 8's `log show` check against a running app.
- [ ] T035 Run the full `quickstart.md` end to end with a real token and tick SC-001 through SC-007 from `spec.md`. If T003 ran without a real token, resolve the UNVERIFIED notes in `research.md` now and re-run the parser tests against the real fixture.
  - **Status**: Quickstart steps 1, 2 and the non-GUI parts of 5 to 7 are done. GUI steps 3, 4, 6, 7 (menu open, panel entry, real install, failure paths) and 9 (pixel review in the real menu) need a person at the running app.

---

## Dependencies & Execution Order

### Phase dependencies

- Setup (Phase 1): T001 and T002 start immediately; T003 needs the user's token and gates T007 and T009.
- Foundational (Phase 2): needs T001. Blocks all stories.
- US1 (Phase 3): needs Phase 2. MVP.
- US2 (Phase 4): needs US1 model and section (T013, T015).
- US3 (Phase 5): needs US2's `submit` and panel presentation (T020, T022).
- US4 (Phase 6): needs US1 only (T013, T015). Can run in parallel with US2 and US3 except for edits to the same two files (see below).
- Polish (Phase 7): after all desired stories.

### Same-file serialization

`ArtifactoryBuildsModel.swift`, `ArtifactoryBuildsSection.swift`, and `ArtifactoryBuildsModelTests.swift` are touched by several stories. Tasks editing the same file must run one at a time even when they are in different stories.

### Within each story

Tests first (confirm failing), then model, then views, then wiring, then verify.

### Parallel opportunities

- Phase 1: T002 alongside T001.
- Phase 2: T004, T005, T006, T007, T008 together; then T009; then T010.
- US1: T011, T014, T017 together (different files) after T010; T012 independent of them.
- US2: T019 and T021 together.
- Polish: T032 and T033 together.

### Parallel example: Phase 2

```bash
Task: "ArtifactoryError.swift in Tophat/Utilities/Artifactory/"
Task: "ArtifactoryBuild.swift in Tophat/Models/"
Task: "ArtifactoryTokenStore.swift in Tophat/Utilities/Artifactory/"
Task: "ArtifactoryBuildParserTests.swift in TophatTests/Artifactory/"
Task: "ArtifactoryClientTests.swift in TophatTests/Artifactory/"
```

---

## Implementation Strategy

### MVP first (US1 only)

1. Phase 1 and Phase 2.
2. Phase 3 (US1). Stop and validate with a Keychain item seeded by hand.
3. Do not ship without US2, since a new user cannot enter a token. US1 alone is a demoable internal checkpoint.

### Incremental delivery

1. Setup + Foundational.
2. US1 then US2 form the shippable first release (spec lists both as P1).
3. US3 then US4 each add value without changing earlier behavior.

### Notes

- The plan assumed `LaunchAppAction` could report install outcome; it cannot today, hence T012.
- T003 is the main schedule risk: parser rules in T007 and T009 and the auth header in T010 are provisional until the real repository response is seen.
- Commit after each task or logical group, one PR per phase if reviewers prefer smaller diffs.
