# Feature Specification: Artifactory iOS Build Browser

**Feature Branch**: `001-artifactory-ios-builds`

**Created**: 2026-12-14

**Status**: Draft

**Input**: User description: "I want to modify this app to have more in the menu bar drop down. It should be able to check if an artifactory token exists on the keychain, if it doesn't prompt for entry. It should pull down iOS builds from this repo in artifactory: https://taskrabbit.jfrog.io/artifactory/mobile_artifacts/client/ios/ Then list them with a simple UI including branch name, when built, and a single button to install and run on the simulator"

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Browse available iOS builds and run one on the simulator (Priority: P1)

A developer or tester opens the Tophat menu bar drop down and sees a list of recent iOS builds published to the team's Artifactory repository. Each row shows the branch the build came from and when it was built. Clicking the single action button on a row downloads that build, installs it on the iOS simulator, and launches it.

**Why this priority**: This is the core value of the feature. Without it, testers must manually find, download, and install builds. Everything else supports this flow.

**Independent Test**: With a valid token already stored, open the menu bar drop down, confirm builds are listed with branch name and build time, click the button on one row, and confirm the app is running on the simulator.

**Acceptance Scenarios**:

1. **Given** a valid Artifactory token is stored and builds exist in the repository, **When** the user opens the menu bar drop down, **Then** a list of iOS builds is shown, each with its branch name and build time.
2. **Given** the build list is shown, **When** the user clicks the install button on a build, **Then** the build is downloaded, installed on the simulator, and launched, with visible progress while it runs.
3. **Given** an install is in progress for a build, **When** the user views the list, **Then** that row shows its in-progress state and cannot be started a second time until it finishes.
4. **Given** an install fails (download error, install error, or no simulator available), **When** the failure occurs, **Then** the user sees a clear message describing what went wrong and can retry.

---

### User Story 2 - Provide an Artifactory token on first use (Priority: P1)

A user who has never set up access opens the menu bar drop down. The app checks the macOS Keychain for an Artifactory token. Finding none, it prompts the user to enter one, stores it securely, and then proceeds to show the build list without further setup.

**Why this priority**: The build list cannot load without credentials, so this is required for the feature to work at all for a new user.

**Independent Test**: Remove any stored token, open the drop down, confirm a token prompt appears, enter a valid token, and confirm the build list loads.

**Acceptance Scenarios**:

1. **Given** no Artifactory token is stored in the Keychain, **When** the user opens the build list, **Then** the user is prompted to enter a token instead of seeing an empty or broken list.
2. **Given** the token prompt is shown, **When** the user enters a token that Artifactory accepts, **Then** the token is saved to the Keychain and the build list loads.
3. **Given** the token prompt is shown, **When** the user enters a token that Artifactory rejects, **Then** the token is not saved, the user sees an explanation, and may try again or cancel.
4. **Given** the token prompt is shown, **When** the user cancels, **Then** nothing is stored and the drop down shows a state that explains a token is needed, with a way to re-open the prompt.
5. **Given** a token is already stored, **When** the user opens the build list, **Then** no prompt appears.

---

### User Story 3 - Recover when the stored token stops working (Priority: P2)

A previously saved token expires or is revoked. The next time the app talks to Artifactory it is rejected. The user is told the token is no longer valid and is offered the chance to enter a new one, which replaces the old one.

**Why this priority**: Tokens expire in practice. Without a recovery path, users would be stuck with a list that never loads and no obvious fix.

**Independent Test**: Store a deliberately invalid token, open the drop down, confirm an authentication-failure message appears with an option to enter a new token, enter a valid one, and confirm the list loads.

**Acceptance Scenarios**:

1. **Given** a stored token that Artifactory rejects, **When** the build list is loaded, **Then** the user sees that authentication failed and is offered a way to enter a new token.
2. **Given** the user enters a new valid token after a failure, **When** it is saved, **Then** it replaces the old token and the list loads.

---

### User Story 4 - Refresh and keep the list current (Priority: P3)

A user wants to see builds that were published after they first opened the list. They can refresh the list on demand, and the list also stays reasonably fresh when the drop down is opened.

**Why this priority**: Useful for convenience, but the feature is usable without it.

**Independent Test**: Publish a new build, open or refresh the list, and confirm the new build appears at the top.

**Acceptance Scenarios**:

1. **Given** the build list is displayed, **When** the user triggers a refresh, **Then** the list reloads and shows any newly published builds.
2. **Given** the list is loading, **When** the user views the drop down, **Then** a loading indicator is shown rather than a blank area.

---

### Edge Cases

- The repository contains no iOS builds: show an explicit empty state, not a blank list.
- No network connection or Artifactory is unreachable: show a clear error with a retry option, and do not discard a previously shown list without saying so.
- The repository contains a very large number of builds: the list shows only the most recent ones so the drop down stays quick and usable.
- Multiple builds exist for the same branch: each build is a separate row, ordered newest first, so the user can pick a specific build.
- A branch name is very long: it is truncated in the row without breaking the layout, and the full name remains discoverable.
- No simulator is available or none is selected: the install button explains why it cannot proceed instead of failing silently.
- The user starts an install while another install is already running: the second request is either queued or blocked with an explanation, never silently dropped.
- The Keychain denies access to the stored token: the user is told, and is offered the token prompt.
- The token is never shown in plain text in the UI, logs, or error messages.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The menu bar drop down MUST include a section that presents iOS builds from the Artifactory repository at `https://taskrabbit.jfrog.io/artifactory/mobile_artifacts/client/ios/`.
- **FR-002**: The system MUST check the macOS Keychain for a stored Artifactory token before attempting to load builds.
- **FR-003**: If no token is stored, the system MUST prompt the user to enter one before any builds are requested.
- **FR-004**: The system MUST verify an entered token against Artifactory before saving it, and MUST NOT save a token that is rejected.
- **FR-005**: The system MUST store an accepted token in the macOS Keychain, and MUST NOT store it anywhere else (such as plain-text preferences or files).
- **FR-006**: The system MUST NOT display the token after entry, and MUST NOT include it in logs or error messages.
- **FR-007**: The system MUST retrieve the list of available iOS builds from the repository using the stored token.
- **FR-008**: Each listed build MUST display its branch name and when it was built.
- **FR-009**: The list MUST be ordered newest build first and MUST be limited to a recent subset so it remains fast and readable.
- **FR-010**: Each listed build MUST offer exactly one primary action that downloads, installs, and launches that build on the iOS simulator.
- **FR-011**: The system MUST show progress for an in-progress install and prevent the same build from being started again until it completes or fails.
- **FR-012**: The system MUST show a clear, actionable message when any step fails (authentication, network, download, install, or launch).
- **FR-013**: If Artifactory rejects the stored token, the system MUST tell the user and offer to replace it with a new token.
- **FR-014**: The system MUST show distinct, understandable states for: needs token, loading, empty, error, and loaded.
- **FR-015**: The user MUST be able to refresh the list on demand.
- **FR-016**: The system MUST reuse the app's existing simulator selection and install behavior so builds from this list install the same way as builds from other sources.

### Key Entities

- **Artifactory Token**: A credential the user supplies to authorize access to the repository. Held only in the macOS Keychain. Can be present, absent, or rejected.
- **Build**: One published iOS build in the repository. Attributes the user sees: branch name, build time. Also carries whatever is needed to download it.
- **Build List**: The ordered set of recent builds shown in the menu bar drop down, with a current state (needs token, loading, empty, error, loaded).
- **Install Request**: A user-initiated action on one build, with a progress state (idle, downloading, installing, launching, succeeded, failed).

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: A new user with a valid token can go from opening the drop down for the first time to seeing the build list in under 1 minute, including entering the token.
- **SC-002**: After the first-time token entry, the user is never asked for the token again until it expires or is revoked.
- **SC-003**: A user can go from opening the drop down to a build running on the simulator with a single click on that build, after the list is displayed.
- **SC-004**: The build list is visible within 5 seconds of opening the drop down on a normal network connection.
- **SC-005**: 100% of failure cases (rejected token, no network, download failure, install failure, no simulator) result in a visible explanation rather than a silent failure or blank area.
- **SC-006**: The token does not appear in plain text anywhere the user or a support engineer can see it (UI, logs, error messages).
- **SC-007**: Testers can pick a specific branch's build and run it without leaving the menu bar or opening Artifactory in a browser.

## Assumptions

- Users are Taskrabbit developers and testers who already have, or can create, an Artifactory token with read access to the `mobile_artifacts` repository.
- Only iOS simulator builds are in scope. Installing on physical devices and Android builds are out of scope for this feature.
- The simulator used is the one the app already selects through its existing device selection; if none is chosen, the app uses its existing default behavior or explains that a simulator is needed.
- Branch name and build time are discoverable from the repository (for example from how builds are organized or labeled there). The exact source will be confirmed with a sample of the repository during planning, since this was not verifiable without a token.
- "Recent subset" defaults to the 20 most recent builds; this can be revisited after real use.
- Only one token is stored at a time, and it applies to this single repository.
- Builds are downloaded on demand when the user clicks the button. Pre-downloading is out of scope.
- The existing Quick Launch, device list, and settings features of Tophat are unchanged by this feature.
