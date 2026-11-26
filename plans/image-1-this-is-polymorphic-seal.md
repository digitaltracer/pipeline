# Fix Chrome extension popup — Attachments UI and Save/Review actions

## Context

User report (Dia browser, Chrome extension build): the popup's **Attachments** section renders as ugly stacked ALL-CAPS lines, with the second attachment showing a long concatenated string ("PREVIEW ATTACHMENT SENIOR_ENGGINEER_…PDFPREVIEW ATTACHMENT … 283 KB"). Separately, both **Save to Pipeline** and **Review with AI in Pipeline** are no-ops — they used to work.

Investigation found two independent root causes:

### Root cause A — UI rendering

1. **CSS bleed.** `SharedExtensionJS/popup.css:136-144` styles `.field label` with `text-transform: uppercase; letter-spacing: 0.5px; ...`. That rule was written for the field heading label (the small "ATTACHMENTS" caption). But `renderAttachments()` in `popup.js:213` builds each attachment row as `document.createElement("label")` with `className = "attachment-option"`, placed inside the same `.field` container — so the descendant selector matches and uppercases every filename, mime type, and size string.
2. **Bad filename extraction for Gmail.** `collectGmailAttachments()` in `content.js:2542-2548` does:
   ```js
   const filename = normalizeText(
     node.getAttribute("download") ||
     filenameFromDownload ||
     node.getAttribute("aria-label") ||
     node.textContent ||
     "attachment"
   );
   ```
   For Gmail's preview/download anchor chips, `download` and the `download_url` parts can be empty, leaving `node.textContent` — which returns the concatenated text of every inner element (download icon button label, preview button label, the filename twice, and the size). That whole blob ends up in `attachment.filename`, which is then rendered as the chip name.
3. **Bad size extraction.** `sizeText: normalizeText(node.closest("[aria-label]")?.getAttribute("aria-label") || "")` at `content.js:2560` grabs the closest aria-labeled wrapper, which on Gmail is the entire attachment chip aria-label (filename + size + actions), not the size on its own.

### Root cause B — Save / Review native messaging is dead

The installed manifest:

```
~/Library/Application Support/Google/Chrome/NativeMessagingHosts/io.github.digitaltracer.pipeline.json
→ path: …/DerivedData/Pipeline-gshqsdepdpitdacsylwbqklasazk/Build/Products/Debug/PipelineNativeHost
```

…points to a binary path that **does not exist** — `Build/Products/Debug/` is gone from DerivedData (only `Build/Intermediates.noindex/` remains). Every `chrome.runtime.sendNativeMessage(…)` therefore fails immediately with "Specified native messaging host not found", and the popup surfaces that as a generic "Failed to save / Failed to open AI review" toast. This is independent of the JS-side code path; both Save and Review use the same `sendNativeMessage` plumbing in `background.js:107-137`, which is why both are broken.

Compounding this: the locally-modified Swift code (`Pipeline/PipelineNativeHost/NativeMessageHandler.swift`, `main.swift`, plus a new `BrowserCapturedAttachmentService` in PipelineKit and a new `attachments` field on `JobCapturedPage`) hasn't been compiled yet either, so even if the binary existed it would be the old version. The rebuild has to happen as part of this fix.

## Plan

### Part 1 — Attachment UI

All edits in `SharedExtensionJS/` (the canonical source — `scripts/sync_extension_assets.sh` mirrors into `ChromeExtension/` and the Safari resources during the Xcode build, per CLAUDE.md).

**1a. Scope the field heading style so it stops hitting attachment rows** — `SharedExtensionJS/popup.css:136`

Change `.field label { … text-transform: uppercase; … }` to `.field > label` so it matches only the direct-child heading label, not the nested `<label class="attachment-option">` chips. (Direct-child selector is enough — no markup change needed in the static popup.html, since the heading label is always a direct child of `.field`.)

**1b. Replace the attachment row markup with a card-style row** — `SharedExtensionJS/popup.js:201` (`renderAttachments`) and `SharedExtensionJS/popup.css` (new `.attachment-option` rules)

Target look (user-approved):

```
┌──────────────────────────────────────┐
│ ☑  📄  Senior_Engineer_JD_.pdf      │
│       application/pdf · 283 KB       │
└──────────────────────────────────────┘
```

Each attachment is a single rounded row inside the attachments field, with:
- Checkbox on the left (selection state is consumed by `selectedAttachments()` and `fetchSelectedAttachments` in `background.js:195`).
- A small filetype glyph — `📄` for PDFs/text, `🖼` for images, `📎` as the default. Picked from `attachment.mimeType` in JS so it stays snappy and CSS-light.
- Filename in normal case, weight 500, single-line truncation with `text-overflow: ellipsis` so long PDF names don't blow the popup width.
- Secondary line with `mimeType · size` in the muted secondary color — only rendered when at least one of the parts is present.

CSS additions/changes:
- `.attachment-option` → flex row, `padding: 8px 10px`, `background: var(--bg)`, 1 px border in `var(--border)`, `border-radius: 8px`, hover tint via `:hover { background: color-mix(in srgb, var(--accent) 6%, var(--bg)); }`. Set `text-transform: none` defensively so future `.field` rule bleeds can't reach it.
- `.attachment-option .attachment-icon` → fixed width, line-height aligned with text.
- `.attachment-option .attachment-text` → flex column, `min-width: 0` so ellipsis works.
- `.attachment-option .attachment-name` → single-line ellipsis (`white-space: nowrap; overflow: hidden; text-overflow: ellipsis;`).
- Keep the existing `.attachment-meta` color; tighten `margin-top: 2px`.

**1c. Fix Gmail filename + size extraction** — `SharedExtensionJS/content.js:2528-2565` (`collectGmailAttachments`)

- Replace the `node.textContent` fallback with a scoped lookup: prefer `node.querySelector('[download], [download_url]')?.getAttribute('download')`, then any descendant element whose own text matches a filename pattern (`/\.[a-z0-9]{2,5}$/i`), and only as a last resort fall back to the original `download_url`-parsed name. Never use raw `node.textContent`.
- Apply `normalizeText` plus a `.replace(/\s+/g, ' ').trim()` and dedupe consecutive repeats so any leftover button-label glue doesn't slip through.
- For `sizeText`, parse the size out of the chip text via regex (`/\b(\d+(?:\.\d+)?\s*(?:bytes?|KB|MB|GB))\b/i`) instead of returning the entire wrapper aria-label. If no match, omit `sizeText` (the renderer already filters falsy values when joining the meta line).

### Part 2 — Restore Save / Review

The Swift code in `Pipeline/PipelineNativeHost/` and the JS in `SharedExtensionJS/background.js` are already on the new attachment-aware schema (`background.js:163-180` sends the `review` command with a base64 attachments array; `NativeMessageHandler.handleReview` → `capturedPage(from:)` decodes them via the new `BrowserCapturedAttachmentService`). Nothing in the messaging contract needs to change — what needs to change is that the binary actually exists and is up to date.

**2a. Rebuild and reinstall the native host (one-shot fix on this machine).**

I'll run, from this session:
```
xcodebuild -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -destination 'platform=macOS' build
```
That triggers the "Register Chrome Native Host (Debug)" build phase, which (a) recompiles `PipelineNativeHost` against the modified `PipelineKit` (picking up `JobCapturedAttachment`, the 64 MiB buffer, and the new `diagnose` command), (b) writes the manifest pointing at the freshly produced binary, and (c) runs the "Sync Extension Assets" phase that mirrors `SharedExtensionJS/` into `ChromeExtension/` and the Safari resources. The user then restarts Dia so it re-reads the manifest, and reloads the extension to pick up the synced JS/CSS.

After the rebuild, click the **Check Chrome Host** button in the popup (already wired to `diagnoseNativeHost` in `popup.js:373`); a green "Native host connected." toast confirms the manifest, the binary, and the store all check out. If it still fails, the toast carries the host's diagnostic hint — that becomes the next signal.

**2b. Tighten error surfacing so this never silently fails again** — `SharedExtensionJS/background.js:107-137` (`sendNativeMessage`)

When `chrome.runtime.lastError.message` matches `/native messaging host not found|specified native messaging host/i`, reject with a clearer error: "Pipeline native host is not installed or the binary path is stale. Open Pipeline in Xcode and rebuild (Cmd+R) to re-register the host." This way the popup toast tells the user exactly what to do instead of "Failed to save."

No JS-side message-shape changes are needed — the existing `parse` and `review` payloads are correct.

## Files to modify

- `SharedExtensionJS/popup.css` — narrow `.field label` to `.field > label`; restyle `.attachment-option` and add `.attachment-name` with ellipsis
- `SharedExtensionJS/popup.js` — rework `renderAttachments()` markup (icon, name span, meta line)
- `SharedExtensionJS/content.js` — rewrite filename + size extraction inside `collectGmailAttachments()`
- `SharedExtensionJS/background.js` — friendlier error for "native host not found" inside `sendNativeMessage`
- *(no changes required to)* `Pipeline/PipelineNativeHost/*.swift`, `PipelineKit/Sources/PipelineKit/Services/BrowserCapturedAttachmentService.swift`, `PipelineKit/Sources/PipelineKit/Services/AI/AIServiceProtocol.swift` — these are already in working-directory state and just need to be compiled by the next Xcode build.

The Xcode "Sync Extension Assets" build phase will mirror the `SharedExtensionJS/` edits into `ChromeExtension/` and `Pipeline/PipelineSafariExtension/Resources/` automatically (per CLAUDE.md — never edit those copies directly).

## Verification

1. **Build & reinstall native host.** `Cmd+R` on the Pipeline scheme in Xcode. Confirm `…/Build/Products/Debug/PipelineNativeHost` now exists and is newer than `Pipeline/PipelineNativeHost/NativeMessageHandler.swift`. Restart Dia.
2. **Reload the extension.** `dia://extensions` → reload the Pipeline extension so it picks up the synced `popup.*` and `content.js` changes.
3. **Attachment UI — Gmail.** Open a Gmail message with one or more PDF/image attachments. Open the popup. Expect: each attachment renders as a tidy row with checkbox, glyph, filename in normal case (single-line, ellipsis if long), and `application/pdf • 283 KB` (or whichever fields are available) on a muted secondary line. No ALL-CAPS, no concatenated button text, no duplicated filename.
4. **Attachment UI — non-Gmail page.** Open a LinkedIn/Greenhouse job posting. Confirm the attachments field stays hidden (no empty box) — `attachmentsField.classList.add("hidden")` path in `renderAttachments`.
5. **Diagnose button.** Click "Check Chrome Host". Expect green toast "Native host connected." If red: read the hint, fix, retry.
6. **Save to Pipeline.** On a job posting page, click "Save to Pipeline". Expect green "Saved to Pipeline!" and the application appears in the Pipeline app's list.
7. **Review with AI in Pipeline.** On a job page (or a Gmail message with attachments), click "Review with AI in Pipeline". Expect green "Sent to Pipeline for AI review.", Pipeline opens to the review URL, and any selected attachments are present in the pending import.
8. **Bad-host error path.** Quit Pipeline / temporarily move the binary aside, click Save. Expect the new clear toast: "Pipeline native host is not installed or the binary path is stale. Open Pipeline in Xcode and rebuild (Cmd+R) to re-register the host."
