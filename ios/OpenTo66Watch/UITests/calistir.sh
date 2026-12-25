#!/bin/bash
# Saat uygulamasını simülatörde açıp testleri koşturur ve ekran görüntülerini
# çıkarır. Kullanım: calistir.sh <watchOS sürümü, ör. 11> <çıktı klasörü> [ekran, ör. 40mm]
set -uo pipefail
cd "$(dirname "$0")/.."
out="$(mkdir -p "$2" && cd "$2" && pwd)"
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [(runtime, d["name"], d["udid"]) for runtime, devices in json.load(sys.stdin)["devices"].items()
         if "watchOS-" + sys.argv[1] in runtime for d in devices if sys.argv[2] in d["name"]]
found.sort()
print(found[-1][2] if found else "")
print(*(found[-1][:2] if found else ["yok"]), file=sys.stderr)' "$1" "${3:-46mm}")
[ -n "$device" ] || { echo "watchOS $1 ${3:-46mm} simülatörü yok"; exit 1; }
rm -rf "$out/test.xcresult"
xcodebuild test -project OpenTo66Watch.xcodeproj -scheme OpenTo66Watch -destination "id=$device" \
  -derivedDataPath "$out/dd" -resultBundlePath "$out/test.xcresult" 2>&1 \
  | tee "$out/test.log" | grep -E "error:|Test Case .*(passed|failed)|\*\* TEST|No symbol named"
result="${PIPESTATUS[0]}"
xcrun xcresulttool export attachments --path "$out/test.xcresult" --output-path "$out/ham" >/dev/null 2>&1
python3 - "$out" <<'PY'
import json, os, re, shutil, sys
out = sys.argv[1]
if os.path.exists(f"{out}/ham/manifest.json"):
    for test in json.load(open(f"{out}/ham/manifest.json")):
        for a in test["attachments"]:
            name = re.sub(r"_\d+_[0-9A-F-]{36}", "", a["suggestedHumanReadableName"])
            shutil.copy(f"{out}/ham/{a['exportedFileName']}", f"{out}/{name}")
PY
rm -rf "$out/dd" "$out/ham"
exit "$result"
