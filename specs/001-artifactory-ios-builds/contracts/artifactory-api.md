# Contract: Artifactory HTTP API consumed by Tophat

Base URL: `https://taskrabbit.jfrog.io/artifactory` (Artifactory 7.182.0 observed).
Repository key: `mobile_artifacts`. Folder: `client/ios/`.

Every request carries `Authorization: Bearer <token>`. The token never appears in URLs, logs, or error text.

Status marked **[observed]** was seen on 2026-12-14. Sections 1 (200) and 2 were **verified with a real token**; error statuses other than 401 are **[expected]** from Artifactory documentation.

## 1. Validate token

```text
GET /api/storage/mobile_artifacts/client/ios/
```

| Response | Meaning | App behavior |
|----------|---------|--------------|
| 200 | Token valid with read access | Save token, load builds |
| 401 **[observed anonymously]** | Token missing, invalid, or expired | Do not save; show "token rejected" |
| 403 | Token valid, no permission on repo | Do not save; show "token has no access to mobile_artifacts" |
| Network error / timeout | Unreachable | Do not save; show offline error with retry |
| 5xx | Server problem | Do not save; show server error with retry |

## 2. List recent builds

```text
POST /api/search/aql
Content-Type: text/plain

items.find({
  "repo": "mobile_artifacts",
  "path": {"$match": "client/ios/*"},
  "name": {"$match": "*.zip"},
  "type": "file"
}).include("repo","path","name","created","modified","property.*")
  .sort({"$desc": ["created"]})
  .limit(20)
```

Expected 200 body:

```json
{
  "results": [
    {
      "repo": "mobile_artifacts",
      "path": "client/ios/<branch-slug>",
      "name": "tr-client.staging.7.107.0-902779.40ab786.zip",
      "created": "2026-12-14T18:58:14.472Z",
      "modified": "2026-12-14T18:58:14.472Z",
      "properties": [{"key": "branch", "value": "claude/ios-simulator-preview-build"}, {"key": "built_at", "value": "2026-12-14T18:58:12Z"}]
    }
  ],
  "range": {"start_pos": 0, "end_pos": 1, "total": 1}
}
```

Client rules:
- Parse `created` as ISO 8601 with fractional seconds.
- Keep only `.zip` names, re-sort by build time descending, keep the first 20.
- Build time is property `built_at` (ISO 8601 without fractional seconds), falling back to `created`.
- `properties` may be absent; treat as empty.
- Branch resolution order is defined in research R1.
- 401 -> token state `rejected`. 403 -> `needsToken` with no-permission reason. Other failures -> `failed`.

`include` must list `repo`, `path` and `name` (server returns 400 otherwise). The legacy `*.ipa` files in `client/ios/` itself have no properties and are excluded by the path and name criteria.

## 3. Download a build

```text
GET /<repo>/<path>/<name>
  i.e. /mobile_artifacts/<build.path>/<build.name>
```

(Relative to the Artifactory base, so the full URL is `https://taskrabbit.jfrog.io/artifactory/mobile_artifacts/<path>/<name>`.)

| Response | App behavior |
|----------|--------------|
| 302 (verified) | Artifactory redirects to a pre-signed S3 URL on another host. Follow it, but the redirected request MUST NOT carry the `Authorization` header (different host, token must not leak, and S3 rejects requests that carry both a signature and an Authorization header). |
| 200 (after redirect) | Stream to a temp file named `<fileName>` in a unique temp directory, hand to install pipeline |
| 401 / 403 | Same handling as above; install state `failed` |
| 404 | Build removed since list loaded; state `failed` with "build no longer available", list reloads |
| Network error | State `failed` with retry |

Temp directory is deleted when the install finishes or fails, and on app launch for any leftovers.

Verified 2026-12-14: the zip at `client/ios/claude-ios-simulator-preview-build/` unpacks to `Taskrabbit.app` with `DTPlatformName = iphonesimulator`, which `ArtifactUnpacker` accepts (zip then app bundle).

## Non-goals

No upload, delete, or property-write calls. The app is strictly read-only against Artifactory.
