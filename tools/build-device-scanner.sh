#!/usr/bin/env bash
# 编译设备端追踪器扫描器 (tools/device-scanner.dex), 供 fix-adb.sh --trackers 推到设备上运行.
set -euo pipefail
cd "$(dirname "$0")"

SDK="${HOME}/android-sdk"
PLATFORM_JAR="$SDK/android-10/android.jar"
BT_DIR="$SDK/android-11"
D8="$BT_DIR/d8"
ECJ="$SDK/tools/ecj.jar"

rm -rf build-scanner
mkdir -p build-scanner/classes build-scanner/dex

java -jar "$ECJ" -source 8 -target 8 -nowarn -proc:none \
  -classpath "$PLATFORM_JAR" -d build-scanner/classes device-scanner/DeviceScanner.java

"$D8" --release --lib "$PLATFORM_JAR" --min-api 28 \
  --output build-scanner/dex build-scanner/classes/org/sf01/scan/DeviceScanner.class \
  build-scanner/classes/org/sf01/scan/DeviceScanner\$*.class

cp build-scanner/dex/classes.dex device-scanner.dex
rm -rf build-scanner
ls -lh device-scanner.dex
