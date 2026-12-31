#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

SDK="${HOME}/android-sdk"
PLATFORM_JAR="$SDK/android-10/android.jar"
BT_DIR="$SDK/android-11"
AAPT2="$BT_DIR/aapt2"
D8="$BT_DIR/d8"
ZIPALIGN="$BT_DIR/zipalign"
APKSIGNER="$BT_DIR/apksigner"

# 唯一规则源: ../rules/rules.json
RULES_SRC="../rules/rules.json"
test -f "$RULES_SRC"

rm -rf build
mkdir -p build/classes build/dex build/assets
cp "$RULES_SRC" build/assets/rules.json
[ -f assets/icon.png ] && cp assets/icon.png build/assets/icon.png
mkdir -p ../web ../dist
cp "$RULES_SRC" ../web/rules.json

"$AAPT2" compile --dir res -o build/res.zip

"$AAPT2" link -o build/app-unsigned.apk \
  -I "$PLATFORM_JAR" \
  --manifest AndroidManifest.xml \
  build/res.zip \
  -A build/assets \
  --min-sdk-version 28 --target-sdk-version 29

ECJ="$SDK/tools/ecj.jar"
java -jar "$ECJ" -source 8 -target 8 -nowarn -proc:none \
  -classpath "$PLATFORM_JAR" -d build/classes $(find src -name '*.java')

"$D8" --release --lib "$PLATFORM_JAR" --min-api 28 \
  --output build/dex $(find build/classes -name '*.class')

(cd build/dex && zip -q -j ../app-unsigned.apk classes.dex)

"$ZIPALIGN" -f 4 build/app-unsigned.apk build/app-aligned.apk

if [ ! -f secscan.keystore ]; then
  keytool -genkeypair -keystore secscan.keystore -alias secscan \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass sf01secscan -keypass sf01secscan \
    -dname "CN=SF01, O=SF01, C=CN"
fi

"$APKSIGNER" sign --ks secscan.keystore --ks-key-alias secscan \
  --ks-pass pass:sf01secscan --key-pass pass:sf01secscan \
  --out ../dist/secscan.apk build/app-aligned.apk

"$APKSIGNER" verify --verbose ../dist/secscan.apk | head -5
ls -lh ../dist/secscan.apk
