# Pipeline plugin

One plugin for Claude Code, Codex and the ChatGPT desktop app. It holds two things:

- the `pipeline` MCP server, which runs the helper inside the Mac app (`/Applications/Pipeline.app/Contents/Helpers/pipeline-mcp`). The assistant can read your applications, interviews and follow-ups, and send Pipeline updates. You review every change in Pipeline before it applies.
- the `pipeline-import` Skill, which teaches the assistant to turn recruiter emails, calendar invites and job pages into a Pipeline import.

This repository is the marketplace, so each tool installs the plugin straight from GitHub.

## Before you install

- Pipeline is in `/Applications`. The plugin looks for the helper only there.
- In Pipeline, Settings › Claude › Connect to Claude is on. The same switch serves Codex and ChatGPT.
- If App Lock is on, Pipeline refuses requests while it is locked.

## Claude Code

```sh
claude plugin install pipeline --marketplace digitaltracer/pipeline
```

Inside a session, `/plugin install pipeline --marketplace digitaltracer/pipeline` does the same. On Claude Code older than 2.1.275, add the marketplace first:

```sh
claude plugin marketplace add digitaltracer/pipeline
claude plugin install pipeline@digitaltracer-pipeline
```

Start a new session. The Skill shows as `pipeline:pipeline-import`, and the server is listed in `/mcp`.

## Codex

```sh
codex plugin marketplace add digitaltracer/pipeline
codex plugin add pipeline@digitaltracer-pipeline
```

Start a new session. You can also install it from `/plugins` once the marketplace is added.

## ChatGPT desktop app (Mac)

The ChatGPT desktop app shares its plugin setup with Codex, in `~/.codex`.

1. Add the marketplace. With the Codex command-line tool installed, run `codex plugin marketplace add digitaltracer/pipeline`. Without it, use the copy inside the app:
   ```sh
   /Applications/ChatGPT.app/Contents/Resources/codex plugin marketplace add digitaltracer/pipeline
   ```
2. Quit and reopen ChatGPT.
3. Open Plugins, find Pipeline, and select + to install it.

The plugin works only in threads that run on this Mac, not on chatgpt.com or the phone.

## Updates

- Claude Code: `claude plugin marketplace update digitaltracer-pipeline`, then `claude plugin update pipeline@digitaltracer-pipeline`.
- Codex and ChatGPT: `codex plugin marketplace upgrade digitaltracer-pipeline`.

## For maintainers

- `.claude-plugin/plugin.json` and `.mcp.json` are read by Claude Code. `plugin.json` and `mcp.json` are the portable Agent Plugins 1.0.0 format read by Codex and ChatGPT. Codex 0.179 reads the portable pair; older Codex builds, such as the one inside ChatGPT 26.707, fall back to the Claude pair. Both run the same helper.
- The portable format only runs commands inside the plugin, so `mcp.json` runs `scripts/pipeline-mcp`, which hands over to the helper.
- `skills/pipeline-import/` and `assets/icon.png` are copies. Edit `integrations/pipeline-import-skill/` and run `scripts/build_assistant_kit.sh` or `scripts/build_plugin.sh`. `scripts/build_plugin.sh --check` fails if a copy has drifted or the manifests disagree.
- Raise `version` in both `plugin.json` files whenever anything here changes. Installed copies stay on their version until it changes.
- The marketplaces are `.claude-plugin/marketplace.json` (Claude Code) and `.agents/plugins/marketplace.json` (Codex and ChatGPT) at the repository root.
- Check with `claude plugin validate --strict integrations/pipeline-plugin` and `claude plugin validate --strict .`.
