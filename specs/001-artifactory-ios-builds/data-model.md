# Data Model: Artifactory iOS Build Browser

All types are in-memory except the token, which lives only in the Keychain. Names are indicative; see [research.md](./research.md) for decisions.

## ArtifactoryBuild

One installable iOS build in the repository.

| Field | Type | Source | Notes |
|-------|------|--------|-------|
| `id` | String | AQL `path` + `name` | Stable identity for list diffing and per-row install state |
| `branch` | String | Resolver (research R1) | Never empty; falls back to file name |
| `builtAt` | Date | AQL `created` | Displayed as relative time ("2 hours ago"), full date on hover |
| `fileName` | String | AQL `name` | Used for the temp file name and the fallback label |
| `downloadPath` | String | AQL `path` + `name` | Appended to the repository base URL to download |

Validation: `fileName` must have a simulator-installable archive extension (`.zip`); otherwise the item is dropped by the parser. Duplicate `id` values are dropped (first wins).

Ordering: newest `builtAt` first. At most 20 retained.

## ArtifactoryTokenState

**As implemented**: there is no separate token-state type. The token condition is `ArtifactoryBuildListState.needsToken(missing | rejected | noAccess)`, and a stored, accepted token is simply any other list state. The table below is the original model and still describes the transitions.

State of the credential, driven by the Keychain and by server responses.

| State | Meaning | Entered when |
|-------|---------|--------------|
| `unknown` | Not yet checked | App start |
| `missing` | No Keychain item | Check finds nothing, or user deletes it |
| `present` | Token stored, not yet rejected | Check finds one, or user saved a validated token |
| `rejected` | Server returned 401 for the stored token | Any request returns 401 |

Transitions:

```text
unknown --check--> missing | present
missing --user enters token, server 200--> present
missing --user enters token, server 401/403--> missing (error shown, nothing saved)
present --any request 401--> rejected
rejected --user enters token, server 200--> present (old token replaced)
```

The token string itself is only held transiently in the entry field and in the Keychain, never in the model's published state.

## ArtifactoryBuildListState

**As implemented**: `ListState` is `idle | needsToken(TokenIssue) | loading | empty | failed(String) | loaded`, and the builds are a separate `builds` array on the model, so previous rows stay visible during `loading` and after `failed`.

What the section renders.

| State | Payload | UI |
|-------|---------|----|
| `needsToken` | optional reason (missing, rejected, no permission) | Message plus "Enter Token…" button |
| `loading` | previous builds, if any | Spinner; previous rows stay visible |
| `empty` | none | "No iOS builds found" |
| `failed` | error, previous builds if any | Error text plus Retry |
| `loaded` | `[ArtifactoryBuild]`, `lastLoadedAt` | Rows |

Transitions: `needsToken` or any state -> `loading` on open, refresh, or successful token save. `loading` -> `loaded` / `empty` / `failed` / `needsToken` (on 401 or 403).

## BuildInstallState

Per build, keyed by `ArtifactoryBuild.id`, held in the model.

```text
idle -> downloading -> installing -> succeeded -> idle
          |               |
          +----> failed <-+      failed -> idle (on retry)
```

- `downloading`: authenticated download to a temp file is running.
- `installing`: handed to `LaunchAppAction` (device prepare, install, launch handled by the existing pipeline).
- `succeeded` clears itself after a short delay; `failed` keeps the row's error until the user retries or the list reloads.
- Rule: a build not in `idle` or `failed` cannot be started again (FR-011).

## Relationships

- `ArtifactoryBuildsModel` owns one `ArtifactoryTokenState`, one `ArtifactoryBuildListState`, and a dictionary of `BuildInstallState`.
- `ArtifactoryBuildListState.loaded` holds many `ArtifactoryBuild`.
- Install state entries are pruned when their build is no longer in the list and not in progress.
