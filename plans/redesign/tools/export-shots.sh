#!/bin/zsh
# Export tour screenshots from an .xcresult, name them by step, and build contact sheets of each screen's first page.
# usage: export-shots.sh <result.xcresult> <out-dir> [columns=8] [cell-width=220]
set -e
result=$1; out=$2; cols=${3:-8}; width=${4:-220}
tools=${0:A:h}
mkdir -p "$out/shots" "$out/sheets"
xcrun xcresulttool export attachments --path "$result" --output-path "$out/shots" >/dev/null
(cd "$out/shots" && python3 -I - <<'PY'
import json, os, re
for test in json.load(open('manifest.json')):
    for a in test['attachments']:
        name = re.sub(r'_\d+_[0-9A-F-]+\.png$', '.png', a['suggestedHumanReadableName'])
        if os.path.exists(a['exportedFileName']):
            os.rename(a['exportedFileName'], name)
PY
)
[[ -x "$tools/sheet" ]] || swiftc -O -o "$tools/sheet" "$tools/sheet.swift"
files=( $(ls "$out/shots" | grep -E '\.png$' | grep -vE -- '-p(0[2-9]|[1-9][0-9])\.png$' | sort -u) )
i=1; n=1
while (( i <= ${#files} )); do
  args=(); for f in "${files[@]:$((i-1)):16}"; do args+=("$out/shots/$f"); done
  "$tools/sheet" "$out/sheets/sheet$n.png" $cols $width "${args[@]}"
  i=$((i+16)); n=$((n+1))
done
echo "$(ls "$out/shots" | grep -c png) screenshots; sheets in $out/sheets; missing steps: $(ls "$out/shots" | grep -c missing)"
