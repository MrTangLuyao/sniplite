#!/usr/bin/env bash
#
# package.sh
#
# Packages the stripped macOS executable into a minimal sniplite.app bundle.
#

set -euo pipefail

BIN="${1:?missing executable}"
ICON="${2:?missing app icon}"
OUT="${3:?missing output directory}"
BUDGET="${4:?missing size target}"
# Cloud-backed directories can add Finder metadata while codesign is running.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
APP="$stage/sniplite.app"
DEST="$OUT/sniplite.app"
VERSION="${5:?missing version}"
EDITION="${6:?missing edition}"
ARCH="${7:?missing architecture}"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/sniplite"
strip -x "$APP/Contents/MacOS/sniplite"

cp "$ICON" "$APP/Contents/Resources/sniplite.icns"
if [[ "$EDITION" == portable_full ]]; then
    archive="sniplite_ocr_macos_$ARCH.zip"
    case "$ARCH" in
        arm64)
            size=15782494
            expected=02cb21163e98f46fb746a5580d4b64b060cff6e8f794a536e22ae6280ec86c8b ;;
        x86_64)
            size=17212138
            expected=35b4297fa2f8af120cf82837dd0d708edb891eb188b0df5af59e7bf19a0fa6f4 ;;
        *) exit 1 ;;
    esac
    mkdir -p "$OUT/ocr-2"
    src="$OUT/ocr-2/$archive"
    if [[ ! -f "$src" ]]; then
        src="$stage/$archive"
        fetch_base() {
            curl --disable --proto '=https' --retry 3 --max-time 90 --max-filesize "$size" -fsSL \
                "https://github.com/MrTangLuyao/$1/releases/download/ocr-2/$archive" -o "$src"
        }
        fetch_base sniplite-ocr || { [[ "$ARCH" == arm64 ]] && fetch_base sniplite; } || exit 1
    fi
    [[ "$(shasum -a 256 "$src" | awk '{print $1}')" == "$expected" ]] || exit 1
    if [[ "$src" == "$stage/$archive" ]]; then cp "$src" "$OUT/ocr-2/$archive"; fi
    cp "$src" "$APP/Contents/Resources/$archive"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>sniplite</string>
  <key>CFBundleDisplayName</key><string>sniplite</string>
  <!-- Preserve the existing macOS privacy and preferences identity. -->
  <key>CFBundleIdentifier</key><string>io.github.mrtangluyao.sniplite-next</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string><string>zh-Hans</string><string>zh-Hant</string><string>ja</string>
    <string>ko</string><string>fr</string><string>de</string><string>es</string>
  </array>
  <key>CFBundleIconFile</key><string>sniplite.icns</string>
  <key>CFBundleExecutable</key><string>sniplite</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>LSEnvironment</key><dict><key>MallocLargeCache</key><string>0</string></dict>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Include your voice in screen recordings when you select the microphone.</string>
</dict>
</plist>
PLIST

if [[ "$EDITION" == portable_full || "$EDITION" == installer ]]; then
    info="$APP/Contents/Info.plist"
    plutil -insert NSAppTransportSecurity -dictionary "$info"
    plutil -insert NSAppTransportSecurity.NSAllowsLocalNetworking -bool YES "$info"
    plutil -insert NSLocalNetworkUsageDescription -string "Send selected images to your configured Umi-OCR service on the local network." "$info"
fi

if [[ "$EDITION" == portable_extreme ]]; then
    plutil -remove NSMicrophoneUsageDescription "$APP/Contents/Info.plist"
else
while IFS='|' read -r language purpose; do
    folder="$APP/Contents/Resources/$language.lproj"
    mkdir -p "$folder"
    printf '"NSMicrophoneUsageDescription" = "%s";\n' "$purpose" > "$folder/InfoPlist.strings"
done <<'LANGUAGES'
zh-Hans|选择麦克风作为音源时，录屏会同时录制你的声音。
zh-Hant|選擇麥克風作為音源時，螢幕錄製會同時錄製你的聲音。
ja|マイクを選択すると、画面収録と一緒に音声を録音します。
ko|마이크를 선택하면 화면과 함께 목소리를 녹음합니다.
fr|Si vous choisissez le microphone, votre voix sera incluse dans l’enregistrement d’écran.
de|Wenn du das Mikrofon auswählst, wird deine Stimme bei der Bildschirmaufnahme mit aufgezeichnet.
es|Si seleccionas el micrófono, se incluirá tu voz en la grabación de pantalla.
LANGUAGES

cat > "$stage/audio.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict><key>com.apple.security.device.audio-input</key><true/></dict>
</plist>
PLIST
fi

if [ -z "${SIGN_ID:-}" ]; then
    identities=$(security find-identity -v -p codesigning 2>/dev/null || true)
    for identity in "sniplite Local Signing" "sniplite-next Local Signing"; do
        if [[ "$identities" == *"\"$identity\""* ]]; then
            SIGN_ID="$identity"
            break
        fi
    done
fi

if [ "${SIGN_ID:--}" = - ]; then
    echo "Local ad hoc build. Privacy grants may expire on replacement." >&2
fi
if [[ "$EDITION" == portable_extreme ]]; then
    codesign --force --options runtime --sign "${SIGN_ID:--}" "$APP"
else
    codesign --force --options runtime --entitlements "$stage/audio.plist" --sign "${SIGN_ID:--}" "$APP"
fi
codesign --verify --strict "$APP"
if [[ "$EDITION" != portable_extreme ]]; then
    codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -Fq '<key>com.apple.security.device.audio-input</key>'
fi
size=$(stat -f %z "$APP/Contents/MacOS/sniplite")
if (( size > BUDGET )); then
    echo "warning: signed executable exceeds the size target ($size > $BUDGET bytes)" >&2
fi
mkdir -p "$OUT"
rm -rf "$DEST"
mv "$APP" "$DEST"
echo "Packaged $DEST (signed with: ${SIGN_ID:-ad hoc})"
if [[ "$EDITION" == installer ]]; then
    bash scripts/macos/package_dmg.sh "$DEST" "$ARCH"
else
    ditto -c -k --keepParent "$DEST" "$OUT/sniplite_macOS-${VERSION}_${EDITION}_${ARCH}.zip"
fi
