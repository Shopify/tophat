# Research: Artifactory iOS Build Browser

**Date**: 2026-12-14

Evidence sources: the Tophat codebase in this worktree, and one anonymous request each to `/artifactory/api/system/ping` (HTTP 200, Artifactory 7.182.0) and `/artifactory/api/storage/mobile_artifacts/client/ios/` (HTTP 401, `WWW-Authenticate: Basic realm="Artifactory Realm"`). No authenticated request was possible, so repository contents are unverified.

## R1: Where do branch name and build time come from?

**VERIFIED 2026-12-14 with a real token.** Simulator builds are `.zip` files in per-branch subfolders `client/ios/<branch-slug>/` (slashes in the branch become dashes), uploaded with properties `branch`, `built_at` (ISO 8601, no fractional seconds), `sha`, `version`, `build_number`, `pipeline_number`, `bundle_id`, `variant`, `platform`, plus a sibling `*.manifest.json` with the same data. The 42 legacy `*.ipa` files and `*.plist` files directly in `client/ios/` have no properties and are device builds, so they are excluded. Only one simulator zip existed at verification time. Real response saved as `TophatTests/Artifactory/Fixtures/aql-response.json`.

Outcome: branch comes from the `branch` property; build time from `built_at`, falling back to `created`. The original fallback chain below stays as defense for builds missing properties.

- **Decision**: Query with AQL, requesting `name`, `path`, `created`, `modified`, and properties. Build time = `created`. Branch = first match of: (1) a property whose key looks like a branch (`branch`, `vcs.branch`, `git.branch`, `build.branch`, case-insensitive, non-blank), (2) the folder under `client/ios/`, (3) the raw file name as a last resort so a row is never blank. (A step that parsed the branch out of the file name was dropped: real file names carry version, build number and commit, not a branch.)
- **Rationale**: The layout is unknown. One tolerant resolver isolates the uncertainty in a single parser that is easy to test and adjust once a real response is captured.
- **Alternatives considered**: Hard-coding one layout (breaks silently if wrong). Listing via `GET /api/storage/...?list&deep=1` (returns no properties, so a property-based branch would need N extra calls). Using `modified` instead of `created` (changes if a file is re-deployed; `created` matches "when built" better).
- **Risk and mitigation**: If none of the four sources yields a real branch, the row shows the file name and the quickstart's verification step flags it. The first implementation task is to capture a real AQL response as `Fixtures/aql-response.json` and lock the parser to it.

## R2: Extension or main-app implementation?

- **Decision**: Implement in the main app target.
- **Rationale**: Existing extensions (Bitrise, GitHub Actions) store their token with SimpleKeychain inside a sandboxed extension (`com.apple.security.app-sandbox`), so the main app cannot read it. TophatKit's `ArtifactProvider` only retrieves a single artifact from parameters; it has no way to enumerate builds for the menu. The main app is not sandboxed and already owns the menu, device selection, and install pipeline.
- **Alternatives considered**: A new `TophatArtifactoryExtension` with an `artifactory` provider plus a menu-side listing client (duplicates auth in two places, two Keychain scopes, more targets). Rejected on simplicity and maintainability.

## R3: How to authenticate

- **Decision**: Send `Authorization: Bearer <token>` on every request.
- **Rationale**: Artifactory 7 accepts access and identity tokens as Bearer. Legacy API keys (`X-JFrog-Art-Api`) are deprecated by JFrog. The host advertises Basic realm, which also works with Bearer tokens in Artifactory 7.
- **Alternatives considered**: Basic auth with username and token (requires asking for a username too, contradicting the single-token requirement). API key header (deprecated).
- **Verified 2026-12-14**: Bearer returns 200 on `GET /api/storage/mobile_artifacts/client/ios/` with a real token. No Basic fallback needed. Also confirmed: a missing token returns 401 with `WWW-Authenticate: Basic realm="Artifactory Realm"`.

## R4: How to validate a token on entry

- **Decision**: `GET /artifactory/api/storage/mobile_artifacts/client/ios/`. 200 means accepted and saved. 401 means rejected. 403 means valid token without read access, reported distinctly.
- **Rationale**: `/api/system/ping` returns 200 anonymously, so it proves nothing. Hitting the actual folder validates both the token and the permission the feature needs, using the same endpoint family as listing.
- **Alternatives considered**: `/api/security/apiKey` or `/api/system/version` (also succeed or fail for reasons unrelated to repo access).

## R5: How to list builds

- **Decision**: `POST /artifactory/api/search/aql` with `items.find({"repo":"mobile_artifacts","path":{"$match":"client/ios*"},"type":"file"}).include("name","repo","path","created","modified","property.*").sort({"$desc":["created"]}).limit(20)`, filtered client-side to simulator-installable archives.
- **Rationale**: One request returns newest-first, limited, with properties. The server does the sort and limit, which satisfies FR-009 and SC-004.
- **Alternatives considered**: Folder listing plus per-item calls (N+1). Artifactory "latest" virtual paths (does not give a list).
- **Filtering (verified)**: The query itself requires `"name": {"$match": "*.zip"}` and `"path": {"$match": "client/ios/*"}` (subfolders only), which excludes the legacy `.ipa` and `.plist` files, manifests, and `_upload-test` junk, so no over-fetch is needed: `limit(20)` is final. The client still re-sorts by build time descending and drops non-`.zip` names defensively.
- **AQL quirks seen**: `include(...)` must contain `repo`, `path` and `name` or the server returns 400. `sort` only works on included fields. Without a `name` criterion the server returned ascending order despite `$desc`, so the query always has the `name` criterion and the client re-sorts anyway. `include("property.*")` returns a `properties` array of `{key, value}` pairs and omits it when the item has none.

## R6: How to download and install with auth

- **Decision**: Download with `URLSession` (Bearer header) to a temp directory in the app, then call `LaunchAppAction` with `InstallRecipe(source: .file(url:), deviceInfo: .hinted(platformHint: .iOS, destinationHint: .simulator))`. Delete the temp file after the install finishes or fails.
- **Rationale**: The built-in `http` provider cannot send an Authorization header and prompts a host-trust alert. `ArtifactSource.file` is already supported by `ArtifactDownloader`, `ArtifactUnpacker` (zip and app bundle), `InstallationTicketMachine`, and error reporting through `ErrorNotifier`. The hints let the ticket machine pre-boot the right simulator in parallel with install, as with Quick Launch (FR-016).
- **Alternatives considered**: New artifact provider that reads the Keychain (blocked by R2). Shelling out to `curl` (token would appear in process arguments, violating FR-006).
- **Verified**: `Platform.iOS` and `DeviceType.simulator` exist in `TophatFoundation`. `CollapsibleSection(_ title:, expanded: Binding<Bool>, content:)` exists in `Views/Generic`.

## R7: Token storage

- **Decision**: SimpleKeychain, one item keyed `ArtifactoryAccessToken`, via a `TokenStoring` protocol with `read()`, `save(_:)`, `delete()`.
- **Rationale**: Same library and pattern as the existing extension `SecureStorage`, already vetted in the project. Add the SimpleKeychain product to the `Tophat` target (package reference already exists). Protocol allows an in-memory fake for tests.
- **Alternatives considered**: Direct Security framework calls (more code for the same result). `@AppStorage` (violates FR-005).

## R8: Token entry UI

**Revised 2026-12-14 at the user's request: entry is inline in the menu, not a separate panel.** `ArtifactoryTokenEntry` is a `SecureField` with Cancel and Save inside the section, revealed by the **Enter Token…** button. The menu window is a key panel while open, so typing works; it closes when it loses key status, but the entered text lives in the section's view state and is kept until saved or cancelled. Paste and focus behavior inside the non-activating menu panel still needs a manual check. The original decision below is kept for history.

- **Decision**: Floating panel with a `SecureField`, modeled on `LaunchFromURLPanel` and the `.floatingPanel(isPresented:)` modifier used by `LaunchFromLocationMenuItem`.
- **Rationale**: A menu bar popover closes on focus loss, so inline text entry is fragile. The repo already solved this with floating panels. Environment values must be forwarded into the panel, as `LaunchFromLocationMenuItem` does for `launchApp`.
- **Alternatives considered**: Settings window field (poorer first-run flow, contradicts "prompt for entry"). `NSAlert` with an accessory field (works but diverges from existing UI patterns).

## R9: Menu placement and size

- **Decision**: New collapsible section (existing `CollapsibleSection`) between the Quick Launch panel and `DeviceList`, with the list in a scroll view capped at about 5 rows (about 200 pt). Expanded state persisted with `@AppStorage`. Default expanded.
- **Rationale**: 20 rows at roughly 36 pt would add about 720 pt to a menu that already holds devices, so a cap is needed. Collapsibility keeps the menu usable for people who do not need the feature.
- **Alternatives considered**: Submenu (the app uses custom SwiftUI menu content, not `NSMenu`, so native submenus are not available). Separate window (heavier than the request).

## R10: Refresh policy

- **Decision**: Load when the section first appears, reload on explicit refresh, and reload on appear if the last load is older than 60 seconds. Keep the previous list visible during reload.
- **Rationale**: Meets US4 without hammering Artifactory when the user opens and closes the menu repeatedly.
- **Alternatives considered**: Timer-based polling (wasteful for a menu opened a few times a day).

## R11: Concurrency and duplicate installs

- **Decision**: Track install state per build ID in the model. A build in `downloading` or `installing` rejects a second start. Different builds may run concurrently because `InstallCoordinator` already supports concurrent requests.
- **Rationale**: Satisfies FR-011 and the spec edge case without inventing a queue.

## R12: Verifying UI without a real token

- **Decision**: The model takes `ArtifactoryAPI` and `TokenStoring` protocols. A debug-only stub implementation returning fixture builds is used for UI verification and screenshot checks. It is not shipped as a user-visible setting.
- **Rationale**: Pixel-level review of the menu section is required by project standards and cannot depend on a live token.
- **Alternatives considered**: Only testing with a real token (blocks automated checks and CI).

## Resolved clarifications

None were marked in the spec. R1 (layout) and R3 (auth scheme) were verified against the real repository during implementation (T003).
