#!/usr/bin/env bash
# 앱 화면을 장면마다 찍는다(에뮬레이터 전용). 장면은 app/src/androidTest 의 ShotScenes, 찍는 것은 ShotRunner. CI 작업 `android-scenes` 가 부른다.
#   쓰기: scripts/shoot-scenes.sh <그림을 둘 빈 폴더> [앱 APK] [시험 APK]
#   먼저: gradle :app:assembleDebug :app:assembleDebugAndroidTest, 그리고 켜 둔 에뮬레이터(Play 스토어가 없는 이미지 — 시계를 바꾸려면 root 여야 한다)
# 시각은 2026-12-22 오후 5:05(한국)로, 움직임은 끔으로, 상태 표시줄과 글꼴 크기는 정한 값으로 맞춘다 — 같은 코드면 같은 그림이 나온다.
# 대화와 이름은 모두 지어낸 것이고, 릴레이나 다른 서버에 붙지 않는다.
set -euo pipefail
out="${1:?그림을 둘 빈 폴더를 주세요}"
here="$(cd "$(dirname "$0")/.." && pwd)"
app="${2:-$here/app/build/outputs/apk/debug/app-debug.apk}"
shooter="${3:-$here/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk}"
package=com.seoyoon_family.hande
runner="$package.test/$package.scenes.ShotRunner"

case "$(adb get-serialno)" in emulator-*) ;; *) echo "에뮬레이터가 아닙니다 — 이 스크립트는 시계와 설정을 바꿉니다" >&2; exit 2 ;; esac
mkdir -p "$out"
[ -z "$(ls -A "$out")" ] || { echo "빈 폴더가 아닙니다: $out" >&2; exit 2; }
test -s "$app" && test -s "$shooter"

adb root > /dev/null; adb wait-for-device
adb shell settings put global auto_time 0
adb shell cmd alarm set-timezone Asia/Seoul > /dev/null
adb shell settings put system time_12_24 24
for scale in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global "$scale" 0; done
adb shell cmd overlay enable-exclusive --category com.android.internal.systemui.navbar.gestural > /dev/null || true
adb shell settings put global sysui_demo_allowed 1
adb shell svc power stayon true; adb shell input keyevent KEYCODE_WAKEUP; adb shell wm dismiss-keyguard

adb install -r -g "$app" > /dev/null
adb install -r -g "$shooter" > /dev/null
adb shell cmd locale set-app-locales "$package" --user 0 --locales ko-KR
# 화면 자판이 뜨면 화면이 줄어든다 — 입력칸이 있는 장면도 자판 없이 찍는다(설치 뒤에 꺼야 한다: 패키지가 바뀌면 시스템이 자판을 다시 켠다).
adb shell settings put secure show_ime_with_hard_keyboard 0
for ime in $(adb shell ime list -s | tr -d '\r'); do adb shell ime disable "$ime" > /dev/null; done

bar() { adb shell am broadcast -a com.android.systemui.demo -e command "$@" > /dev/null; }
failed=0
# 묶음 하나: <ShotSet> <화면 px> <밀도> <글자 배율> <테마,…> [파일 앞이름]
shoot() {
  local began log
  began=$(date +%s)
  adb shell am force-stop "$package"
  adb shell wm size "$2"; adb shell wm density "$3"; adb shell settings put system font_scale "$4"
  adb shell date 122217052026.00 > /dev/null
  bar enter; bar clock -e hhmm 1705; bar battery -e level 100 -e plugged false; bar network -e wifi show -e level 4 -e fully true
  bar network -e mobile hide; bar notifications -e visible false
  sleep 2
  log=$(adb shell am instrument -w -e set "$1" -e themes "$5" ${6:+-e prefix "$6"} "$runner" | tr -d '\r')
  echo "== $1 $2@$3 글자 $4: $(sed -n 's/^INSTRUMENTATION_RESULT: shots=//p' <<< "$log")장, $(( $(date +%s) - began ))초"
  grep -q '^INSTRUMENTATION_CODE: -1$' <<< "$log" || { failed=1; echo "$log"; }
}
shoot phone 780x1688 320 1.0 night,day,sun
shoot tall 780x3800 320 1.0 night,day,sun
shoot large 780x1688 320 2.0 night large
shoot largetall 780x3800 320 2.0 night large
shoot tablet 1264x1680 300 1.0 day tablet
shoot wide 1680x1264 300 1.0 day wide

adb exec-out run-as "$package" tar -cf - -C files scenes | tar -xf - -C "$out" --strip-components=1
echo "그림 $(find "$out" -name '*.png' | wc -l)장 → $out"
if [ "$failed" -ne 0 ]; then
  adb logcat -d -b main,crash -s hande.shots:V AndroidRuntime:E | tail -n 120
  exit 1
fi
