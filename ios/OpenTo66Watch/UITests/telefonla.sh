#!/bin/bash
# Kapalı telefon uygulaması saatten gelen istekle uyanıyor mu? Eşli iPhone ve saat
# simülatöründe gerçek uygulamalarla dener; yalnızca araç sunucusu sahtedir
# (test_driver/saat_uyandirma.dart, docs/api-ornek.json).
# Kullanım: telefonla.sh <çıktı klasörü> [ekransiz]
#   ekransiz: iOS'un uygulamayı ekransız açtığı durumu da zorlayarak dener.
set -uo pipefail
cd "$(dirname "$0")/../../.."
out="$(mkdir -p "$1" && cd "$1" && pwd)"
dd="$(mktemp -d)"
app=dev.opento66.app
# Telefon uygulamasının eklentileri iOS 26 SDK'sı ister; simülatör yine iOS 18'dir.
# Simülatörü kurulu olan en yeni sürüm seçilir; yoksa derleme platform eksik der.
xcode26=
for version in $(xcrun simctl list runtimes | grep -oE '^iOS 26\.[0-9]+' | cut -d' ' -f2 | sort -V); do
  [ -d "/Applications/Xcode_$version.app" ] && xcode26="/Applications/Xcode_$version.app"
done
echo "Telefon uygulaması için: ${xcode26:-varsayılan Xcode}"

runtime() {
  xcrun simctl list runtimes -j | python3 -c '
import json, sys
found = [r["identifier"] for r in json.load(sys.stdin)["runtimes"] if sys.argv[1] in r["identifier"] and r["isAvailable"]]
print(sorted(found)[-1])' "$1"
}
phone=$(xcrun simctl create tel "iPhone 16" "$(runtime iOS-18)")
watch=$(xcrun simctl create saat "Apple Watch Series 10 (46mm)" "$(runtime watchOS-11)")
xcrun simctl pair "$watch" "$phone" >/dev/null || exit 1

${xcode26:+env DEVELOPER_DIR="$xcode26/Contents/Developer"} \
  flutter -d "$phone" build ios --debug --simulator -t test_driver/saat_uyandirma.dart \
  --dart-define=API_ORNEK="$(base64 < docs/api-ornek.json | tr -d '\n')" > "$out/telefon-derleme.log" 2>&1 &
flutter_build=$!
export TEST_RUNNER_OPENTO66_PHONE=1
watch_tests() {
  xcodebuild "$@" -project ios/OpenTo66Watch/OpenTo66Watch.xcodeproj -scheme OpenTo66Watch \
    -destination "id=$watch" -derivedDataPath "$dd" 2>&1 \
    | tee -a "$out/saat-test.log" | grep -E "error:|Test Case .*(passed|failed|skipped)|\*\* TEST"
  return "${PIPESTATUS[0]}"
}
xcrun simctl boot "$phone"; xcrun simctl boot "$watch"
watch_tests build-for-testing || exit 1
wait $flutter_build || { grep -E "error|Error" "$out/telefon-derleme.log" | head -30; exit 1; }
xcrun simctl bootstatus "$phone" >/dev/null; xcrun simctl bootstatus "$watch" >/dev/null
# Önce saat: telefon, saat uygulaması kurulu değilken bağlam yollayamaz.
xcrun simctl install "$watch" "$dd/Build/Products/Debug-watchsimulator/OpenTo66Watch.app" || exit 1
xcrun simctl install "$phone" build/ios/iphonesimulator/Runner.app || exit 1

only() { echo "-only-testing:OpenTo66WatchUITests/PhoneLinkTests/$1"; }
echo "== Telefon uygulaması bir kez açılır, oturum saate gelir"
xcrun simctl launch "$phone" "$app"
watch_tests test-without-building "$(only testSessionArrivesFromPhone)" -resultBundlePath "$out/1.xcresult" || result=1
xcrun simctl io "$phone" screenshot "$out/telefon.png" >/dev/null 2>&1

sent() { cat "$(xcrun simctl get_app_container "$phone" "$app" data)/Documents/komutlar.txt" 2>/dev/null; }
# press_climate <ad> <komutu gönderecek motor> <o ana kadarki komut sayısı>
press_climate() {
  xcrun simctl terminate "$phone" "$app"
  sleep 3
  echo "çalışan telefon uygulaması: $(xcrun simctl spawn "$phone" launchctl list | grep -c "$app")"
  watch_tests test-without-building "$(only testClimateWakesClosedPhone)" -resultBundlePath "$out/$1.xcresult" || result=1
  sent
  [ "$(sent | wc -l)" -eq "$3" ] || { echo "Bir dokunuş tam bir komut göndermeliydi"; result=1; }
  sent | tail -1 | grep -q " $2 " || { echo "Komut beklenen motordan gitmedi: $2"; result=1; }
}
echo "== Telefon uygulaması kapatılır, saatten klimaya basılır"
press_climate 2 ekranli 1
if [ "${2:-}" = ekransiz ]; then
  echo "== Aynısı, iOS uygulamayı ekransız açmış gibi"
  xcrun simctl spawn "$phone" defaults write "$app" saatEkransizMotor -bool YES
  press_climate 3 ekransiz 2
fi
sent > "$out/komutlar.txt"

echo "== Telefonun gelen kutusu"
xcrun simctl spawn "$phone" log show --last 10m --info --style compact \
  --predicate 'subsystem == "dev.opento66"' | cut -c1-200 | tee "$out/gelen-kutusu.log"
xcrun simctl spawn "$phone" log show --last 10m --info --style compact \
  --predicate 'process == "Runner" OR eventMessage CONTAINS "dev.opento66.app"' > "$out/telefon.log" 2>&1
gzip -f "$out/telefon.log"
for n in 1 2 3; do
  xcrun xcresulttool export attachments --path "$out/$n.xcresult" --output-path "$dd/ek$n" >/dev/null 2>&1
  python3 - "$dd/ek$n" "$out" <<'PY'
import json, os, re, shutil, sys
source, out = sys.argv[1:]
if os.path.exists(f"{source}/manifest.json"):
    for test in json.load(open(f"{source}/manifest.json")):
        for a in test["attachments"]:
            name = re.sub(r"_\d+_[0-9A-F-]{36}", "", a["suggestedHumanReadableName"])
            if name.endswith(".png"): shutil.copy(f"{source}/{a['exportedFileName']}", f"{out}/{os.path.basename(source)}-{name}")
PY
done
rm -rf "$dd" "$out"/*.xcresult
exit "${result:-0}"
