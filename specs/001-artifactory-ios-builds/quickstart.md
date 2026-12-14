# Quickstart: Validating Artifactory iOS Build Browser

Validation guide only. Contracts: [artifactory-api.md](./contracts/artifactory-api.md), [menu-ui.md](./contracts/menu-ui.md). Types: [data-model.md](./data-model.md).

## Prerequisites

- Xcode 26.2, an installed iOS simulator runtime (`xcrun simctl list devices available`).
- An Artifactory access token with read access to `mobile_artifacts` (needed for steps 2 and 5-9).
- Optional: SwiftLint via Mint (`mint run swiftlint`) for the lint check.

## 1. Build and unit tests (no token needed)

```bash
xcodebuild -project Tophat.xcodeproj -scheme Tophat -destination 'platform=macOS' build
xcodebuild -project Tophat.xcodeproj -scheme Tophat -destination 'platform=macOS' test
mint run swiftlint
```

Expected: build succeeds, `TophatTests` pass, no new lint warnings. Parser, client (stubbed 200/401/403/network error), and model state-transition tests all green.

## 2. Verify assumptions against the real repository (token needed, do this first)

Run once with a real token; the token is read from the environment so it is not stored in shell history or files.

```bash
read -rs ART_TOKEN && export ART_TOKEN
curl -s -H "Authorization: Bearer $ART_TOKEN" \
  https://taskrabbit.jfrog.io/artifactory/api/storage/mobile_artifacts/client/ios/ | head -c 600
curl -s -H "Authorization: Bearer $ART_TOKEN" -H 'Content-Type: text/plain' \
  -d 'items.find({"repo":"mobile_artifacts","path":{"$match":"client/ios*"},"type":"file"}).include("name","path","created","modified","property.*").sort({"$desc":["created"]}).limit(5)' \
  https://taskrabbit.jfrog.io/artifactory/api/search/aql
unset ART_TOKEN
```

Expected and what to record:
- First call returns 200 (confirms Bearer works; if 401, switch to Basic per research R3).
- AQL response shows where the branch lives (property key, path segment, or file name) and which file extensions exist. Save a trimmed copy as `TophatTests/Artifactory/Fixtures/aql-response.json` with any sensitive values redacted, and adjust the parser (research R1, R5) until tests pass against it.

## 3. First run, no token

1. Delete any stored item: `security delete-generic-password -s <service> -a ArtifactoryAccessToken` (service name is whatever SimpleKeychain uses for the app; the implementation documents it).
2. Launch Tophat, open the menu bar drop down.
3. Expected: "Artifactory Builds" section shows the missing-token state with **Enter Token…**. No network request to Artifactory was made (check Console or a proxy).

## 4. Token entry

1. Click **Enter Token…**, enter a garbage value, Save. Expected: inline "rejected" message, nothing stored (`security find-generic-password -a ArtifactoryAccessToken` finds nothing).
2. Enter the real token, Save. Expected: panel closes, list loads, item now exists in Keychain.
3. Quit and relaunch. Expected: no prompt, list loads directly (SC-002).

## 5. List content

Expected: up to 20 rows, newest first, each with branch name and relative time, tooltip with absolute date. Compare the top 3 rows against the AQL output from step 2 (same branch, same time).

## 6. Install and run

1. Click **Run** on one row with a booted or shut-down iOS simulator selected.
2. Expected: row shows Downloading then Installing; Tophat's normal status notifications appear; the app launches on the simulator. Temp download directory is removed afterwards.
3. Click **Run** twice rapidly on the same row. Expected: second click ignored, one install only.

## 7. Failure paths

- Disconnect network, click refresh: error state with Retry; previous rows remain.
- Disconnect network mid-download: row shows Retry; existing error alert appears.
- Deselect all simulators and click Run: existing "no device" behavior surfaces, row returns to Retry.
- Revoke or replace the token in Artifactory, click refresh: rejected state with **Enter New Token…**; entering a new one replaces the old.

## 8. Secrecy checks

```bash
log show --last 10m --predicate 'subsystem == "com.shopify.Tophat"' | grep -c "<first 6 chars of token>"
```

Expected: `0`. Also confirm the token is not visible in the entry field after save, in alerts, or in `ps` output during a download.

## 9. Pixel review

Open the drop down in light and dark appearance, with 0, 1, 5, and 20 rows plus each state in the UI contract. Check alignment with Quick Launch and Device list sections, truncation of a 60-character branch name, scroll cap, and button states. Fix anything off, including unrelated issues noticed nearby, and report them.

## Done when

All steps pass, Success Criteria SC-001 through SC-007 in [spec.md](./spec.md) are observed or covered by tests, and the fixture-driven parser tests reflect the real repository.
