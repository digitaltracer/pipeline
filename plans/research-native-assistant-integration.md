# Research: how Claude, ChatGPT and Codex reach native apps on Mac and iPhone

21 December 2026. Research only, no code changed. It follows on from the assistant import work described in `plans/claude-structured-import.md`.

## Summary

- **On the Mac, there is still no system-level way for an assistant to reach an app.** Every assistant does it through MCP: a small local program that the assistant app starts. Pipeline's `pipeline-mcp` helper is already that program. What has changed is how people install it.
- **Claude Desktop installs a local server from a `.mcpb` file with one click.** The user double-clicks the file and clicks Install, with no config file to edit. Anthropic's directory no longer lists standalone `.mcpb` files. A local server now gets listed by putting it inside a plugin.
- **The Claude iPhone app can now reach a Mac.** In the combined chat-and-Cowork version of Claude, a conversation started on the phone runs in the cloud. While Claude Desktop is open on the Mac, it can use that Mac's local connectors, Pipeline's included. Pipeline's app lock gets in the way of this today (see "What it means for Pipeline").
- **On the phone itself, Claude and ChatGPT reach only remote (hosted) servers.** Neither can call an app's App Intents or a server running on the phone. Without a Mac, an iPhone app is reached through a hosted server or through copy, paste and Shortcuts.
- **Plugins are now the shared package format.** Claude, ChatGPT and Codex each accept a plugin: a folder with skills and MCP servers. OpenAI also accepts Claude Code plugins. One Pipeline plugin, holding the Skill plus the local helper, could install in Claude Code, Codex and the ChatGPT desktop app.
- **Apple did not add MCP for apps.** At WWDC 2026, Siri in iOS 27 and macOS 27 got deeper App Intents (App Schemas, entities, onscreen awareness). That serves Siri, not Claude or ChatGPT. MCP shipped only in Xcode. Reports that Siri will open to Claude and Gemini through "Extensions" are unconfirmed.

## Mechanisms

"Sandbox OK" means it works with Pipeline's sandboxed Mac app or its iPhone app as they are built now. Dates are the source's own date. Where a page has no date, "read 21 Dec" means I read the live page that day.

| Mechanism | Who | Platform | Server needed | Sandbox OK | User setup | Status | Source |
|---|---|---|---|---|---|---|---|
| Local MCP server in Claude Desktop config | Anthropic | Mac | No | Yes. Claude Desktop starts the helper inside Pipeline.app. Pipeline can't write the config file itself. | Edit `claude_desktop_config.json` (Settings › Developer › Edit Config) | Works, developer-oriented | [MCP Apps getting started](https://claude.com/docs/connectors/building/mcp-apps/getting-started.md), read 21 Dec |
| Desktop extension (`.mcpb`) | Anthropic | Mac, Windows | No | Likely. Claude Desktop runs whatever the bundle names. Pointing it at the helper inside the app is untested. | Double-click or drag the `.mcpb`, then Install | Stable. No longer accepted in the directory. | [Build a desktop extension with MCPB](https://claude.com/docs/connectors/building/mcpb.md), read 21 Dec. [Local MCP help](https://support.claude.com/en/articles/10949351), updated about early Dec 2026, still mentions an old submission form. |
| Claude plugin with a local server | Anthropic | Claude Code; Cowork on the Mac; cloud tasks while Desktop is open. Plain chat ignores local servers. | No | Yes, as above | Install from the plugins page, a GitHub marketplace, or `claude plugin install` | Stable. This is now the directory route for local servers. | [Plugin support by app](https://claude.com/docs/plugins/platform-support.md), [Submit a connector](https://claude.com/docs/connectors/building/submission.md), read 21 Dec |
| Phone conversation using the Mac's local connectors | Anthropic | iPhone → Mac | No, but Claude Desktop must be open on the Mac | Yes, if Pipeline answers while it is in the background | None beyond the Mac setup. Needs the combined chat-and-Cowork version (Pro, Max and Ultra get it automatically). | Documented. Not yet tried with Pipeline. Dispatch, the older beta for this, is retired. | [Cowork on web, desktop and mobile](https://claude.com/docs/cowork/surfaces.md), read 21 Dec |
| Remote connector (custom or directory) | Anthropic | Web, Mac, iPhone, Android | Yes, public HTTPS, OAuth for accounts | Not applicable (hosted) | Add by URL, or install from the directory | Stable. The only way to reach Claude mobile without a Mac. | [Where connectors work](https://claude.com/docs/connectors/getting-started), read 21 Dec |
| MCP Apps (UI inside the chat) | Anthropic, OpenAI and others | Claude web, Desktop, iOS; ChatGPT | Basic UI renders from local servers in Desktop. App tools, entry points and embedded sites need a remote server. | Yes for basic UI | None | Official MCP extension since 26 Jan 2026 | [MCP blog](https://blog.modelcontextprotocol.io/posts/2026-01-26-mcp-apps/), 26 Jan 2026 |
| Claude iOS on-device tools | Anthropic | iPhone | No | Not open to Pipeline | Grant permissions | Built-in system apps only (Calendar, Reminders, Maps, Mail, Messages, Health). Third-party apps get only a pre-filled message handoff. | [Use Claude with iOS apps](https://support.claude.com/en/articles/11869619), read 21 Dec |
| "Ask Claude" App Intent and Shortcuts action | Anthropic | iPhone | No | Yes. Pipeline would add its own intent to receive the result. | Build a shortcut | Stable. Whether the action uses the user's connectors (e.g. Gmail) is not verified. | [Claude app intents and Shortcuts](https://support.claude.com/en/articles/10263469), read 21 Dec |
| Claude computer use | Anthropic | Mac, also driven from the phone while Desktop is open | No | Yes (drives the UI) | Turn it on, approve each app | Stable on Pro, Max and Ultra | [Cowork overview](https://claude.com/docs/cowork/overview), read 21 Dec |
| ChatGPT custom MCP server | OpenAI | Web, desktop. Can't be added from mobile. | Yes, remote HTTPS, or OpenAI's Secure MCP Tunnel to a private one | Not applicable | Plugins › + › Add custom MCP server. No developer mode needed now. | Stable for Business and Enterprise. Not verified for Plus and Pro. | [Connecting custom MCP servers](https://help.openai.com/en/articles/12584461), read 21 Dec |
| ChatGPT desktop plugin with a local (stdio) server | OpenAI | ChatGPT desktop app (Mac) only | No | Likely, same as Claude | Personal marketplace file `~/.agents/plugins/marketplace.json`, or import a marketplace from GitHub | Stable for personal use. Public "Desktop only" listing is limited to approved partners. | [Submit desktop-only plugins](https://developers.openai.com/plugins/deploy/desktop-only), [Package your plugin](https://developers.openai.com/plugins/build/plugins), [Plugins in ChatGPT](https://help.openai.com/en/articles/20001256), read 21 Dec |
| Codex local MCP and plugins | OpenAI | Mac app, CLI | No | Yes (today's setup copy already covers it) | `config.toml`, Settings › MCP servers, or a plugin | Codex app shipped 2 Feb 2026, plugins 26 Mar 2026 | [Introducing the Codex app](https://openai.com/index/introducing-the-codex-app/), [Codex plugins](https://developers.openai.com/codex/plugins). Plugin date is from a search summary, not opened. |
| Codex computer use | OpenAI | Mac | No | Yes (drives the UI) | Turn it on in settings | Shipped 16 Apr 2026. Not at launch in the EU or UK. | [Codex for (almost) everything](https://openai.com/index/codex-for-almost-everything/), 16 Apr 2026 |
| ChatGPT "Work with Apps" | OpenAI | Mac | No | Read-only, and only for listed apps | Accessibility permission | Users report it missing from the rebuilt desktop app (July 2026). Not confirmed by OpenAI. | [Community thread](https://community.openai.com/t/work-with-apps-missing-in-the-new-chatgpt-desktop-app-is-anyone-actually-using-it-successfully/1411660) |
| ChatGPT site tools (WebMCP) | OpenAI | ChatGPT desktop's built-in browser | A web page | Not relevant to a native app | None | Stable | [Using site tools](https://help.openai.com/en/articles/20001423), read 21 Dec |
| Agent Plugins format | Cross-vendor | Any client that adopts it | No | Not applicable | Not applicable | Spec 1.0 and 1.1. OpenAI reads it. Claude's directory needs `.claude-plugin/plugin.json`. | [Agent Plugins spec](https://agent-plugins.org/specification), [Claude plugin structure](https://claude.com/docs/plugins/build.md) |
| App Intents, App Schemas, Siri | Apple | iOS 27, macOS 27 | No | Yes | None; Siri finds them | Shipped June 2026. The new Siri AI needs an Apple schema domain. Apple says apps can't call other apps' intents; only Siri and Shortcuts can. Not in the EU at first. | [App Schemas session](https://developer.apple.com/videos/play/wwdc2026/240/), [Apple Intelligence group lab](https://developer.apple.com/videos/play/wwdc2026/8011/), June 2026 |
| MCP in Xcode, ACP, Xcode plugins | Apple | Xcode | No | Not applicable | Not applicable | Shipped. For developers only. Xcode plugins use Anthropic's plugin format. | [Platforms State of the Union](https://developer.apple.com/videos/play/wwdc2026/102/), [Apple Intelligence and Xcode](https://developer.apple.com/videos/play/wwdc2026/382/), June 2026 |
| Foundation Models calling Claude or Gemini | Apple | iOS 27, macOS 27 | The provider's API | Yes | Not applicable | Shipped. It is a way for Pipeline's own AI features to call a model, not a way in for assistants. | [Platforms State of the Union](https://developer.apple.com/videos/play/wwdc2026/102/) |
| **Rumour:** Siri "Extensions" for Claude and Gemini | Apple | iOS 27 | Not applicable | Not applicable | Not applicable | Reported by Bloomberg and said to be in the betas. Not shown at WWDC, not confirmed by Apple. | [The Next Web](https://thenextweb.com/news/apple-siri-extensions-third-party-ai-missing-wwdc) |
| **Rumour:** MCP inside App Intents | Apple | iOS and macOS 26.1 betas | Not applicable | Not applicable | Not applicable | Code was found in betas in Sep 2025. Apple's WWDC 2026 sessions name MCP only for Xcode. Not shipped. | [9to5Mac](https://9to5mac.com/2025/09/22/macos-tahoe-26-1-beta-1-mcp-integration/), 22 Sep 2025 |

## What it means for Pipeline

### Keep

- **The import format, the engine, the review screen and receipts.** Every route below ends in the same import.
- **The Skill.** Plugins on all three vendors carry skills, so it ships as the skill part of a plugin.
- **Paste and `.pipelineimport` files.** On the iPhone without a Mac, paste and files are still the only zero-server route to Claude and ChatGPT.
- **The `pipeline-mcp` helper and the socket in the app group.** Every new Mac route starts exactly this kind of stdio program: `.mcpb`, Claude plugins, ChatGPT desktop plugins and Codex. No change to the protocol code.

### Replace: Mac setup for Claude Desktop

Today, "Add to Claude Desktop…" asks the user to pick Claude's settings folder, keeps a security-scoped bookmark and edits the JSON. Replace it with **Install in Claude**:

1. Pipeline writes a `.mcpb` into its own temporary folder. The bundle holds a manifest (name, icon, tool list, privacy policy link) and a tiny launcher that runs the helper inside the installed Pipeline.app.
2. Pipeline opens the file with Claude Desktop.
3. Claude shows its install sheet. The user clicks Install.

The helper stays inside Pipeline.app, so its signature and app group entitlement are kept. Keep "Copy for Claude Desktop" as the fallback, and drop the bookmark and the JSON editing.

To test first:
- whether a `binary`-type bundle may be a shell script, or may name an absolute path outside the bundle (the spec shows only paths inside the bundle);
- whether opening a file from the sandbox hands Claude a readable path;
- what happens when Pipeline is not in /Applications.

### Add: one Pipeline plugin

Put a plugin folder in `integrations/` holding:
- `.claude-plugin/plugin.json` for Claude;
- a root `plugin.json` and `mcp.json` in the portable format for OpenAI;
- the Skill under `skills/`;
- a stdio entry that runs `/Applications/Pipeline.app/Contents/Helpers/pipeline-mcp`.

Serve it from the GitHub repo as a marketplace. Users then add the marketplace in Claude Code, Codex or the ChatGPT desktop app, and Pipeline never writes outside its sandbox. Settings › Claude shows the one-line command or the steps for each.

This also gives ChatGPT users on the Mac the two-way route, and replaces the 14 KB pasted ChatGPT instructions there. That text may hit an 8,000-character cap.

### Add: iPhone

There are three paths, cheapest first.

1. **Claude iPhone app through the Mac.** Nothing to build once the Mac setup works. The user asks on the phone, and Claude calls Pipeline on the Mac while Claude Desktop is open. iCloud sync then brings the change to the phone.
   - **Blocker:** Pipeline locks as soon as it isn't frontmost, and the connector then refuses every call. Remote use needs a decision. One option is to let `submit_import` queue items for review while locked, with no reads. Another is a separate "allow while locked" switch. This is the owner's call.
   - Also untested: whether the helper's start-the-app path works when nobody is at the Mac.
2. **App Intents on iPhone (and Mac).**
   - Add an "Import into Pipeline" intent that takes text and opens the review screen. Publish a Shortcuts recipe: Share text or a page → "Ask Claude" with the Skill's short prompt → Import into Pipeline. That gives a one-tap flow from Mail or Safari with no server and no Mac.
   - Add a few intents and entities, such as find application, log interview and set follow-up. Siri and Spotlight can use them now. The new Siri can use them once Pipeline fits one of Apple's schema domains. I did not check whether a domain fits a job tracker.
3. **Hosted remote server.** This is the only way to reach Claude or ChatGPT on the phone with no Mac. It is also needed for a directory listing that shows on every surface, and for MCP App app tools. It needs hosting, OAuth, and a way to get data into the store. It could be an inbox the app pulls from, or writes through CloudKit. It stays out of scope, as the current plan says, unless the owner wants wide distribution.

### Optional

- **A review card inside Claude Desktop.** Basic MCP App UI renders from a local server, so `preview_import` could show its matches inline. It is low value next to the review screen Pipeline already has.
- **Directory listings.** Claude: a plugin with the local helper, submitted through claude.ai/directory/manage. It needs a README with a privacy policy, plus tool titles and read-only or destructive hints. ChatGPT: public desktop-only plugins need OpenAI to approve Pipeline as a partner first.
- **Links.** Claude Desktop does not open custom URI scheme links from MCP Apps, which is one more reason to keep `pipeline://import` links unadvertised.

## Recommended order

1. **Install in Claude.** Small. Replaces config editing on the Mac. Test the launcher questions first.
2. **App lock policy for remote calls, then the iPhone-through-Mac trial.** Small to build, needs the owner's decision. Brings the Claude iPhone app in with no new route.
3. **The plugin folder and GitHub marketplace.** Small to medium. Covers Claude Code, Codex and ChatGPT desktop with one package, and updates Settings › Claude.
4. **The App Intents import action and the Shortcuts recipe on iPhone, then basic Siri entities.** Medium. The iPhone path with no Mac and no server.
5. **Hosted remote server.** Large. Only if the owner wants the phone without a Mac, or directory reach.
6. **Watch:** Siri Extensions in iOS 27, MCP in App Intents, and Claude or ChatGPT gaining access to App Intents on iOS. Any of these would change the iPhone answer.

## Not verified

- A `.mcpb` that launches a helper outside its own folder, and installing one from a sandboxed app.
- A Claude phone conversation calling a Mac desktop extension, tried end to end.
- Whether "Ask Claude" in Shortcuts can use the user's connectors, and its exact output.
- Custom MCP servers for ChatGPT Plus and Pro accounts. The help page says full support is for Business and Enterprise.
- Whether "Work with Apps" is gone from the new ChatGPT desktop app. Only user reports say so.
- Whether an Apple App Schema domain fits Pipeline.
- The Codex plugin date (26 Mar 2026) and the ChatGPT desktop rebuild date (July 2026) come from search summaries. I did not open those pages.
- Siri Extensions and MCP in App Intents are rumours only.
