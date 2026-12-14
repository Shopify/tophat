# Implementation Plan: Artifactory iOS Build Browser

**Branch**: `001-artifactory-ios-builds` | **Date**: 2026-12-14 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/001-artifactory-ios-builds/spec.md`

## Summary

Add a collapsible "Artifactory Builds" section to the Tophat menu bar drop down. It reads an access token from the macOS Keychain (prompting once if absent or rejected), lists the 20 most recent iOS simulator builds from `mobile_artifacts/client/ios/` with branch name and relative build time, and gives each row one button that downloads the build with the token and hands it to Tophat's existing install pipeline, targeting the iOS simulator.

Approach (see [research.md](./research.md)): implement everything in the main Tophat app target, not as an extension. A small Artifactory client (AQL search plus authenticated download) and a Keychain-backed token store feed an `@Observable` model that drives a new SwiftUI section. Installation reuses `LaunchAppAction` with a local-file `ArtifactSource` and platform/destination hints, so device selection, booting, install, launch, and error reporting behave exactly as for Quick Launch.

## Technical Context

**Language/Version**: Swift 6.2 (Xcode 26.2), SwiftUI with `@Observable`, Swift concurrency

**Primary Dependencies**: Existing only: SimpleKeychain (already in the project for the Bitrise and GitHub Actions extensions; to be added to the `Tophat` target), ZIPFoundation and TophatFoundation (already linked). No new packages.

**Storage**: macOS Keychain for the token (one generic-password item). No other persistence; build list is in memory. One `@AppStorage` bool for section expanded state.

**Testing**: Swift Testing (`import Testing`) in `TophatTests`, matching the existing `URLReaderTests`. Network is stubbed with a `URLProtocol` subclass; Keychain is behind a protocol with an in-memory fake.

**Target Platform**: macOS 15.0+ (`MACOSX_DEPLOYMENT_TARGET = 15.0`); main app is not sandboxed (entitlements: apple-events only), so it can use the Keychain and network without new entitlements.

**Project Type**: desktop-app (menu bar app) in an Xcode project, plus local Swift packages `TophatModules` and `TophatKit`.

**Performance Goals**: List visible within 5 s of opening the drop down on a normal connection (SC-004); one AQL request returning at most 20 items.

**Constraints**: Token never logged, displayed after entry, or stored outside the Keychain (FR-005, FR-006). Menu is 336 pt wide and must not grow unbounded: list is height-capped and scrolls. Must follow `.swiftlint.yml` and tab indentation used in the repo.

**Scale/Scope**: One repository, one token, 20 rows, about 8 new Swift files and 1 project-file change (add SimpleKeychain product to the `Tophat` target).

**Unresolved at plan time (non-blocking)**: How branch name is encoded in the repository (property vs path vs filename) cannot be verified without a token. Handled by a tolerant resolver with a filename fallback and a mandatory first-run verification step. See research R1 and [quickstart.md](./quickstart.md).

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

`.specify/memory/constitution.md` is still the unfilled template, so the project defines no ratified principles and there are no gates to violate.

- Pre-research: PASS (no constitution constraints).
- Post-design: PASS. Design adds no new packages, no new targets, no entitlements, and reuses existing install pipeline.
- Follow-up: run `/speckit-constitution` so future plans have real gates. Not a blocker.

## Project Structure

### Documentation (this feature)

```text
specs/001-artifactory-ios-builds/
├── plan.md              # This file
├── research.md          # Phase 0 output
├── data-model.md        # Phase 1 output
├── quickstart.md        # Phase 1 output
├── contracts/
│   ├── artifactory-api.md   # External HTTP contract this feature consumes
│   └── menu-ui.md           # UI states and interactions contract
├── checklists/
│   └── requirements.md
└── tasks.md             # Phase 2 output (/speckit-tasks - NOT created by /speckit-plan)
```

### Source Code (repository root)

```text
Tophat/
├── Models/
│   └── ArtifactoryBuild.swift                  # Build value type (branch, builtAt, download path)
├── Utilities/
│   └── Artifactory/
│       ├── ArtifactoryClient.swift             # validateToken, recentBuilds, download (URLSession)
│       ├── ArtifactoryBuildParser.swift        # AQL JSON -> [ArtifactoryBuild], branch resolution
│       ├── ArtifactoryTokenStore.swift         # TokenStoring protocol + SimpleKeychain implementation
│       ├── ArtifactoryBuildsModel.swift        # @Observable: token state, list state, per-build install state
│       └── ArtifactoryError.swift              # Error cases + LocalizedError text
├── Views/
│   └── Artifactory/
│       ├── ArtifactoryBuildsSection.swift      # Collapsible section hosting the states
│       ├── ArtifactoryBuildRow.swift           # Branch, relative time, single action button
│       └── ArtifactoryTokenEntry.swift         # Inline SecureField form shown inside the section
├── Views/MainMenu.swift                        # Insert section between Quick Launch and DeviceList
└── TophatApp.swift                             # Construct model, inject via environment

Tophat.xcodeproj/project.pbxproj                # Link SimpleKeychain product to Tophat target

TophatTests/
└── Artifactory/
    ├── ArtifactoryBuildParserTests.swift   # Swift Testing, not XCTest
    ├── ArtifactoryClientTests.swift            # URLProtocol stub: 200, 401, 403, network error
    ├── ArtifactoryBuildsModelTests.swift       # State transitions with fakes
    └── Fixtures/aql-response.json              # Captured from the real repo during first-run verification
```

**Structure Decision**: Single Xcode project, main app target only. Files follow the existing `Models` / `Utilities` / `Views` split with a feature subfolder to keep the 8 new files grouped. Not an extension: extensions are sandboxed, have separate Keychain scope, and the extension SDK (TophatKit) has no API for listing builds in the menu (research R2).

## Complexity Tracking

No constitution violations. Nothing to justify.
