# Contract: Menu bar UI

Section: **Artifactory Builds**, inserted in `MainMenu` between the Quick Launch panel and `DeviceList`. Uses `CollapsibleSection`. Menu width is 400 pt (see revision below).

## Layout

```text
v Artifactory Builds                         [refresh]
+----------------------------------------------------+
| feature/checkout-redesign                           |
| 2 hours ago                           [ Run ]       |
|----------------------------------------------------|
| main                                                |
| Yesterday, 4:12 PM                    [ Run ]       |
| ...                          (scrolls, ~5 rows)     |
+----------------------------------------------------+
```

- Row: branch name (primary, single line, tail truncation, full text in tooltip), build time (secondary, relative; tooltip shows absolute date), one trailing button.
- List area capped to about 5 rows tall and scrolls beyond that.
- Header has a refresh control, disabled while loading.
- Styling follows existing `Theme.Size` metrics and `.menuItem` / `InlineButtonStyle` patterns. No custom colors outside the theme.

## States

| State | Content | Actions |
|-------|---------|---------|
| needsToken (missing) | "Add an Artifactory token to see builds." | **Enter Token…** |
| needsToken (rejected) | "Your Artifactory token was rejected." | **Enter New Token…** |
| needsToken (no access) | "This token cannot read mobile_artifacts." | **Enter New Token…** |
| loading (first) | Spinner and "Loading builds…" | none |
| loading (refresh) | Previous rows stay; header spinner | none |
| empty | "No iOS builds found." | Refresh |
| failed | One-line error | **Retry**; previous rows stay if any |
| loaded | Rows | **Run** per row, refresh |

## Row button states

| Install state | Button | Enabled |
|---------------|--------|---------|
| idle | Run | yes |
| downloading | Progress indicator, "Downloading…" | no |
| installing | Progress indicator, "Installing…" | no |
| succeeded | Check mark (about 2 s) then Run | no, then yes |
| failed | Retry, error in tooltip and via existing `ErrorNotifier` alert | yes |

Single action per row (FR-010): the button downloads, installs, and launches. No secondary buttons per row.

## Token entry (inline)

**Revised 2026-12-14:** shown inline inside the section, not in a floating panel. Menu width is `Theme.Size.menuWidth` (400 pt, was 336) and the section uses larger type (branch 14 pt, time and buttons 12 pt, messages 13 pt).

Original panel description, still applicable to the fields and behavior:

- Title: "Artifactory Token"
- One `SecureField` (placeholder "Token"), never echoed.
- Buttons: **Save** (default, disabled when empty or validating) and **Cancel**.
- On Save: spinner while validating; success closes the panel and loads builds; failure keeps the panel open with an inline message (rejected, no access, or network) and does not save.
- Cancel closes the panel, stores nothing, leaves section in `needsToken`.
- Environment values needed by the panel (the model) are forwarded explicitly, since panels are created in a new SwiftUI context.

## Accessibility

- Each row is one accessibility element reading "branch, built <relative time>" with the button as its action.
- Button label is "Run <branch> on simulator" for VoiceOver.
- Spinners have labels ("Loading builds", "Downloading", "Installing").
