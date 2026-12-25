#!/bin/bash
# Ekran testlerini çalışan bir Wear emülatöründe koşar; her test temiz açılışla başlar.
#
#   ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
#   bash app/src/androidTest/calistir.sh <seri> <görüntü klasörü> [radyo]
#
# "radyo" verilirse uygulama DemoCar yerine gerçek Bluetooth kullanır ve karşıda
# sahte bir araç yayını bekler.
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/../../.." || exit 1
adb="${ADB:-adb} -s $1" out=$2 radio=false app=dev.opento66.app
[ "$3" = radyo ] && radio=true
mkdir -p "$out"
for apk in app/build/outputs/apk/debug/app-debug.apk \
           app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk; do
  $adb install -r -g -t "$apk" >/dev/null || exit 1
done
fail=0
for t in carConnectsByItselfAndEveryKeyWorks faceShortcutOpensKeys returnsFromBackgroundReady everyPageOpens; do
  $adb shell am force-stop $app
  r=$($adb shell am instrument -w -e radyo $radio -e class dev.opento66.wear.ScreensTest#$t \
      $app.test/androidx.test.runner.AndroidJUnitRunner)
  if grep -q "^OK" <<<"$r"; then echo "geçti  $t"; else
    fail=1; echo "KALDI  $t: $(grep -m1 -E "AssertionError|Exception|crashed" <<<"$r")"
  fi
done
for f in $($adb shell ls /sdcard/Android/data/$app/files | tr -d '\r' | grep png); do
  $adb exec-out cat "/sdcard/Android/data/$app/files/$f" > "$out/$f"
done
exit $fail
