#!/bin/bash
# Builds Pipeline/Resources/AssistantKit from integrations/: the Skill zip, the plain instructions for Gemini or ChatGPT, and the schema.
# Then copies the Skill into the plugin (scripts/build_plugin.sh).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL_NAME="pipeline-import-skill"
SKILL="$ROOT/integrations/$SKILL_NAME"
DELIVERY="$ROOT/integrations/assistant-instructions/delivery.md"
OUT="$ROOT/Pipeline/Resources/AssistantKit"
INSTRUCTIONS="$OUT/assistant-instructions.md"

for file in "$SKILL/SKILL.md" "$SKILL/reference.md" "$SKILL/pipeline-import.schema.json" "$DELIVERY"; do
  [[ -f "$file" ]] || { echo "Missing $file" >&2; exit 1; }
done
mkdir -p "$OUT"

# claude.ai wants a zip with the Skill folder at its root.
rm -f "$OUT/PipelineImportSkill.zip"
(cd "$ROOT/integrations" && zip -q -r -X "$OUT/PipelineImportSkill.zip" "$SKILL_NAME" -x '*.DS_Store')

cp "$SKILL/pipeline-import.schema.json" "$OUT/pipeline-import.schema.json"

# The plain version: SKILL.md without frontmatter, its delivery section swapped for paste-only delivery,
# then the field reference and the first worked example, so the two can't drift.
LINK_LINE='^The field reference is in '
DELIVER_HEADING='## Deliver the import'
grep -q "$LINK_LINE" "$SKILL/SKILL.md" || { echo "SKILL.md no longer has the line naming reference.md" >&2; exit 1; }
grep -qx "$DELIVER_HEADING" "$SKILL/SKILL.md" || { echo "SKILL.md no longer has \"$DELIVER_HEADING\"" >&2; exit 1; }

FIRST_EXAMPLE="$(find "$SKILL/examples" -name '*.md' | sort | head -n 1)"
[[ -n "$FIRST_EXAMPLE" ]] || { echo "No examples in $SKILL/examples" >&2; exit 1; }

demote() { sed -E 's/^(#+) /#\1 /' "$1"; }

{
  awk -v link="$LINK_LINE" -v deliver="$DELIVER_HEADING" -v delivery="$DELIVERY" '
    NR == 1 && $0 == "---" { front = 1; next }
    front { if ($0 == "---") front = 0; next }
    started == 0 && $0 == "" { next }
    { started = 1 }
    $0 ~ link { print "The field reference and a worked example follow these instructions."; next }
    $0 == deliver { skipping = 1; while ((getline line < delivery) > 0) print line; next }
    skipping && /^## / { skipping = 0 }
    skipping { next }
    { print }
  ' "$SKILL/SKILL.md"
  printf '\n'
  demote "$SKILL/reference.md" | grep -v 'pipeline-import.schema.json'
  printf '\n## Worked example: '
  demote "$FIRST_EXAMPLE" | sed -E '1s/^## //'
} | cat -s > "$INSTRUCTIONS"

echo "Built $OUT:"
ls -l "$OUT"

"$ROOT/scripts/build_plugin.sh"
