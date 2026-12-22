#!/bin/bash
# Copies the Skill and the app icon into integrations/pipeline-plugin and checks the plugin's manifests agree.
# With --check it changes nothing and fails if either copy has drifted from its source.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL="$ROOT/integrations/pipeline-import-skill"
PLUGIN="$ROOT/integrations/pipeline-plugin"
SKILL_NAME="pipeline-import"
DEST="$PLUGIN/skills/$SKILL_NAME"
HELPER="/Applications/Pipeline.app/Contents/Helpers/pipeline-mcp"
APP_ICON="$ROOT/Pipeline/Resources/Assets.xcassets/AppIcon.appiconset/icon_512x512.png"
ICON="$PLUGIN/assets/icon.png"

fail() { echo "$*" >&2; exit 1; }
field() { plutil -extract "$2" raw -o - "$1" 2>/dev/null || fail "Can't read $2 from $1"; }

CHECK=0
[[ "${1:-}" == "--check" ]] && CHECK=1

grep -qx "name: $SKILL_NAME" "$SKILL/SKILL.md" || fail "SKILL.md's name is no longer $SKILL_NAME"

if (( CHECK )); then
  diff -r -x .DS_Store "$SKILL" "$DEST" >/dev/null \
    || fail "The plugin's copy of the Skill differs from $SKILL. Run scripts/build_plugin.sh."
  cmp -s "$APP_ICON" "$ICON" || fail "The plugin's icon differs from the app icon. Run scripts/build_plugin.sh."
else
  mkdir -p "$DEST" "$(dirname "$ICON")"
  rsync -a --delete --exclude .DS_Store "$SKILL/" "$DEST/"
  cp "$APP_ICON" "$ICON"
fi

CLAUDE_MANIFEST="$PLUGIN/.claude-plugin/plugin.json"
PORTABLE_MANIFEST="$PLUGIN/plugin.json"
CLAUDE_MARKET="$ROOT/.claude-plugin/marketplace.json"
OPENAI_MARKET="$ROOT/.agents/plugins/marketplace.json"

VERSION="$(field "$CLAUDE_MANIFEST" version)"
[[ "$(field "$PORTABLE_MANIFEST" version)" == "$VERSION" ]] || fail "plugin.json and .claude-plugin/plugin.json have different versions"
for manifest in "$CLAUDE_MANIFEST" "$PORTABLE_MANIFEST"; do
  [[ "$(field "$manifest" name)" == "pipeline" ]] || fail "$manifest isn't named pipeline"
done
for market in "$CLAUDE_MARKET" "$OPENAI_MARKET"; do
  [[ "$(field "$market" plugins.0.name)" == "pipeline" ]] || fail "$market doesn't list pipeline first"
done
[[ "$(field "$CLAUDE_MARKET" plugins.0.source)" == "./integrations/pipeline-plugin" ]] || fail "$CLAUDE_MARKET points elsewhere"
[[ "$(field "$OPENAI_MARKET" plugins.0.source.path)" == "./integrations/pipeline-plugin" ]] || fail "$OPENAI_MARKET points elsewhere"

[[ "$(field "$PLUGIN/.mcp.json" mcpServers.pipeline.command)" == "$HELPER" ]] || fail ".mcp.json doesn't run $HELPER"
[[ "$(field "$PLUGIN/mcp.json" mcpServers.pipeline.command)" == "./scripts/pipeline-mcp" ]] || fail "mcp.json doesn't run ./scripts/pipeline-mcp"
grep -qx "HELPER=$HELPER" "$PLUGIN/scripts/pipeline-mcp" || fail "scripts/pipeline-mcp doesn't run $HELPER"
[[ -x "$PLUGIN/scripts/pipeline-mcp" ]] || fail "scripts/pipeline-mcp isn't executable"

echo "Plugin pipeline $VERSION is in step with the Skill."
