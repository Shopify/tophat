# Azure DevOps artifact provider for Tophat

**Status:** Implemented against REST 7.1. A private Azure run with a read-only PAT is still needed to verify the signed download and archive layout in a signed Tophat build.

## Goal and scope

A tester with access to a private Azure DevOps project can click **Install with Tophat** for a specific Azure Pipelines run and install its mobile build without downloading or unpacking it manually. The same provider works in Quick Launch and `tophatctl`. This is a **Tophat extension** bundled with the macOS app, not an Azure DevOps Marketplace extension.

V1 supports Azure DevOps **Services**, named **Pipeline Artifacts** (`PublishPipelineArtifact@1` or `publish:`), and an explicit run ID. Links for different runs stay distinct. A fresh download requires Azure to still retain the published artifact. Azure DevOps Server, legacy **Build Artifacts** (`PublishBuildArtifacts@1`), Azure Artifacts package feeds, automatic latest/branch/PR lookup, and an Azure-side UI or PR bot are out of scope. In particular, a Quick Launch entry for v1 is pinned to a run; it does not automatically update to the latest build.

## Existing Tophat patterns

| Extension | Authentication | Artifact retrieval |
| --- | --- | --- |
| [GitHub Actions #118](https://github.com/Shopify/tophat/pull/118) (merged) | Required PAT from extension settings, stored in Keychain via SimpleKeychain and sent as a Bearer token. | `gha` identifies one artifact by owner, repo, and artifact ID. Requests a ZIP from the GitHub API. |
| [Bitrise #39](https://github.com/Shopify/tophat/pull/39) (merged) | Required PAT from extension settings, stored in Keychain via SimpleKeychain and sent as the `Authorization` value. | `bitrise` identifies a specific artifact by slug. `bitrise-branch` separately resolves the latest successful build for a branch/workflow. Both fetch metadata, then download from its expiring URL without attaching the PAT to the second request. |
| [GitLab #157](https://github.com/Shopify/tophat/pull/157) (proposed) | Optional PAT from extension settings, stored in Keychain via SimpleKeychain and sent as `PRIVATE-TOKEN` when set. | `glab` retrieves a single file by project ID, job ID, and path inside the job artifact; public jobs can be requested without a token. |

Use GitHub Actions as the template for the bundled target and pinned provider, and Bitrise as the template for metadata followed by a signed download. Like all three, Azure returns a local artifact to Tophat rather than implementing installation. Azure's organization-bound PAT, explicit save/remove controls, and download validation are deliberate differences. A future branch-following provider can be separate, as in Bitrise; anonymous access is not part of this private-project MVP.

## User-facing contract

The extension and provider are both titled **Azure DevOps**. The proposed provider ID is `azure-devops`. All five provider parameters are required:

| Key | Value |
| --- | --- |
| `organization` | Organization slug from `https://dev.azure.com/<organization>`; not a URL. |
| `project` | Azure DevOps project name or ID. |
| `pipeline_id` | Positive numeric pipeline definition ID (`$(System.DefinitionId)`). |
| `run_id` | Positive numeric run ID (`$(Build.BuildId)`), not the display build number. |
| `artifact_name` | Exact published Pipeline Artifact name. |

Example install link (query values must be URL-encoded):

```text
tophat://install/azure-devops?organization=contoso&project=Mobile%20Apps&pipeline_id=42&run_id=1042&artifact_name=mobile-android&platform=android
```

Quick Launch uses the same parameters via the existing provider picker. `platform`, `destination`, and `arguments` retain their existing meaning. For simulator and device builds in one link, publish separate artifacts and use one recipe per destination.

For CLI automation, save the equivalent recipe as `azure-install.json` and run `tophatctl install azure-install.json`. Pass a recipe file, not an install link: the CLI treats HTTP URLs as direct artifact downloads.

```json
[
  {
    "artifactProviderID": "azure-devops",
    "artifactProviderParameters": {
      "organization": "contoso",
      "project": "Mobile Apps",
      "pipeline_id": "42",
      "run_id": "1042",
      "artifact_name": "mobile-android"
    },
    "launchArguments": [],
    "platformHint": "android"
  }
]
```

### Pipeline publishing

Publish a dedicated staging directory with one installable output at its root: a signed device `.ipa`, an Android `.apk`, or a simulator build. For simulator builds, use an archive with `MyApp.app` at its root. Publishing the `.app` directory directly is also compatible if the ZIP Azure serves puts the bundle at its root; verify that layout before documenting direct bundle publishing. Keep dSYMs, test reports, and additional apps out of that artifact. For example, after placing `MyApp.apk` directly in `$(Build.ArtifactStagingDirectory)/tophat`:

```yaml
- task: PublishPipelineArtifact@1
  inputs:
    targetPath: '$(Build.ArtifactStagingDirectory)/tophat'
    artifact: 'mobile-android'
    publishLocation: 'pipeline'
```

Links contain identifiers only. Each tester authenticates locally; a CI token such as `System.AccessToken` must not appear in a link.

## Authentication and download

1. In **Tophat → Settings → Extensions → Azure DevOps**, save an organization slug and an organization-scoped PAT with **Build (Read)** (`vso.build`). The user also needs read access to the project and run. V1 stores one organization/PAT pair in the extension's Keychain, using the existing SimpleKeychain dependency, with explicit Save, Replace, and Remove actions. Never display a stored token or persist it in preferences. Show Keychain failures without discarding the previous credential. Reject a link to another organization before making a request. Microsoft recommends Entra authentication where available; PAT is the proposed v1 compromise to match other Tophat extensions. If the target organization disallows PATs, revisit auth before implementation rather than recommending a broader token.
2. Validate the parameters in the provider. Use `String` for the `@Parameter` fields and parse the two IDs as bounded positive integers in the provider so malformed input gets a localized error. Construct the request from a fixed `https://dev.azure.com` origin, validate/encode each path segment independently (no separators or dot segments), and encode query values separately:
   ```http
   GET /{organization}/{project}/_apis/pipelines/{pipeline_id}/runs/{run_id}/artifacts?artifactName={artifact_name}&$expand=signedContent&api-version=7.1
   Accept: application/json
   Authorization: Basic <base64 of :PAT>
   ```
3. Decode `signedContent.url` from the response. Use a separate, credential-free `URLSession` download to stream it to disk. Do not rewrite the signed URL, forward the authorization header, or send shared cookies. Reject redirects on the authenticated metadata request. As in Bitrise, take the download URL only from the authenticated API response, not from an install-link parameter. Require HTTPS for the initial download and every redirect. Do not hard-code a download hostname allowlist; Azure can select different storage hosts. Map network errors to sanitized provider errors so signed URLs, raw response bodies, and tokens never make it into logs or diagnostics.
4. Move the successful ZIP into a UUID-named staging directory under the extension's temporary directory, using a fixed local name such as `tophat-azure.zip`, not the server-supplied filename. Return it via `.result(localURL:)`. The [host downloader](../../Tophat/Utilities/ArtifactDownloader.swift) copies the file, invokes cleanup, and the [existing unpacker](../../Tophat/Utilities/ArtifactUnpacker.swift) handles ZIP, IPA, APP, and APK. The unpacker looks for a supported entry at the archive root (and can unpack a nested ZIP); it does not search arbitrary directories. Use a publishing layout the shared unpacker already supports; Azure-specific unpacking and changes to the shared unpacker are out of scope for v1. Never claim multi-app artifacts are supported.
5. Remove provider-owned staging on failures and cancellations the extension observes before returning the artifact. Implement the existing `cleanUp(localURL:)` callback to remove the staging directory after a successful host copy; make it idempotent and constrain it to the provider-owned staging location and expected shape. As with other providers, the host does not call cleanup if its copy fails. Changing host cleanup or propagating cancellation across the handoff is out of scope for v1.

### Cache behavior

Keep Tophat’s existing install-session cache. The provider checks credentials and Azure retention on a fresh download. Repeating a recipe in the same session can reuse an already downloaded artifact without contacting Azure, even after PAT removal or revocation. Changing cache invalidation or reauthorizing cache hits is out of scope.

### Error behavior

| Condition | What to tell the user |
| --- | --- |
| Missing credentials or organization mismatch | Open Azure DevOps extension settings and configure a token for the organization in the link. |
| HTTP 401 or login response instead of metadata | Check whether the token has expired, been revoked, or become inactive. |
| HTTP 403 on metadata | Check Build (Read) scope, project permissions, and organization policy. |
| HTTP 404 or 410 on metadata | Check project, pipeline, run, and artifact name; the run may have been deleted by retention or be hidden by permissions. |
| HTTP 429, network failure, or Azure service failure | Try again later; don't retry in a tight loop. |
| Signed download denied/expired, missing metadata, or non-archive response | Retry to obtain a fresh link where applicable; otherwise verify publication as a Pipeline Artifact and check the documented layout. |

Use localized errors and recovery suggestions across the extension's XPC boundary. Cancellation should not show a token or permissions error.

## Implementation sequence

1. **Prove the Azure path.** In a test organization, publish a one-file private Pipeline Artifact. Call the documented REST endpoint with an organization-scoped read-only PAT; confirm `signedContent.url` downloads without auth and that all redirects stay on HTTPS. Record the ZIP layout and install the downloaded file using Tophat. Verify a device IPA and a simulator app in separate installs, and include a project name containing spaces. This is a gate: if the signed URL isn't a ZIP, the archive cannot be published in a layout the shared unpacker accepts, or the target pipelines publish legacy Build Artifacts, settle the approach before wiring the extension.
2. **Build the provider.** Add `TophatExtensions/TophatAzureDevOpsExtension/` with an API client, provider, Keychain adapter, settings view, localized errors, and a string catalog. Follow the [GitHub Actions extension](../../TophatExtensions/TophatGitHubActionsExtension/) for `TophatExtension`, `ArtifactProviding`, and `SettingsProviding`. Inject transport, credential lookup, and staging location for offline tests. No TophatKit API changes or Azure SDK dependency are expected.
3. **Embed and test.** Add the ExtensionKit target for `com.shopify.Tophat.extension`, version xcconfig, `TophatKit` and `SimpleKeychain` dependencies, and sandbox plus outbound-network entitlements. Add the Tophat target dependency and include the `.appex` in the existing extensions copy phase. Match Debug and Developer ID Release signing settings. Add an offline unit-test target that compiles the client/validation/staging sources without the extension entry point, and include it in the shared `TophatTests` scheme so the existing Xcode CI command exercises it.
4. **Document and verify.** Add a README provider section with token setup, an Azure YAML example, a sample link/CLI recipe, supported formats, and retention troubleshooting. Verify the extension and Keychain flow in a signed app as well as building and testing in CI; an unsigned build alone does not prove ExtensionKit discovery.

The offline tests run as part of `TophatTests`, or independently with:

```sh
xcodebuild test -project Tophat.xcodeproj -scheme TophatAzureDevOpsTests -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO
```

## Acceptance checks

- `tophatctl list providers` shows `azure-devops` with the five parameters, and Tophat Settings opens the extension's settings pane. Existing providers remain discoverable.
- A private device IPA, simulator app, and Android APK from named artifacts each install via the existing flow. Exercise a `tophat://` link, a Quick Launch recipe, and a `tophatctl install` request using a JSON recipe. Confirm one link for two destinations picks the matching artifact.
- Offline tests cover path/query encoding, invalid input, wrong organization (no request), auth header boundaries, HTTPS downloads and redirects (including cross-host redirects without credentials and rejection of HTTP downgrades), status/error mapping, malformed metadata, non-archive responses, concurrent distinct staging paths, and staging cleanup on the normal callback and on failures or cancellations before handoff. ZIP fixtures reflect the layout observed in Azure; tests require no real credentials.
- Save, replace, and remove the PAT in a signed build. Use a fresh install session or a run not cached in the current session to verify that removed, revoked, or insufficient credentials give actionable errors. Inspect logs and reported errors for accidental credential or signed-URL disclosure.

## Decisions to confirm

- Do the target pipelines publish with `PublishPipelineArtifact@1`/`publish:` or `PublishBuildArtifacts@1`? This determines the first API to implement.
- Is an organization-scoped PAT acceptable, or must the first release ship with Entra sign-in? Is one configured organization enough for the initial rollout?
- Are pinned links sufficient for v1, or does the primary workflow need a Quick Launch entry that tracks a branch? If needed, specify build/result filters and artifact selection separately from this pinned provider.

## References

- [Azure DevOps REST 7.1 — Pipeline Artifacts: Get](https://learn.microsoft.com/en-us/rest/api/azure/devops/pipelines/artifacts/get?view=azure-devops-rest-7.1)
- [Azure DevOps REST 7.1 — Build Artifacts: Get Artifact](https://learn.microsoft.com/en-us/rest/api/azure/devops/build/artifacts/get-artifact?view=azure-devops-rest-7.1)
- [Microsoft — Publish and download Pipeline Artifacts](https://learn.microsoft.com/en-us/azure/devops/pipelines/artifacts/pipeline-artifacts?view=azure-devops)
- [Microsoft — Personal access tokens](https://learn.microsoft.com/en-us/azure/devops/organizations/accounts/use-personal-access-tokens-to-authenticate?view=azure-devops)
