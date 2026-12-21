#!/bin/bash
set -e

BUILD_CONFIG="./build.config"
if [ -f "$BUILD_CONFIG" ]; then
    # shellcheck source=/dev/null
    source "$BUILD_CONFIG"
fi

: "${DKST_VERSION_DISPLAY:=2.0(beta4)}"
: "${DKST_BUNDLE_SHORT_VERSION:=2.0}"
: "${DKST_BUNDLE_VERSION:=2.0.0.4}"
: "${DKST_PREFS_VERSION:=2.0.0}"

set_plist_string() {
    local plist_path="$1"
    local key="$2"
    local value="$3"

    /usr/bin/plutil -replace "$key" -string "$value" "$plist_path"
}

# Interactive build mode selection
echo "=========================================="
echo "    DKST macOS 한글입력기 빌드 도우미"
echo "    빌드 버젼: ${DKST_VERSION_DISPLAY}"
echo "=========================================="
echo "1. Debug 빌드 (개발용)"
echo "2. Release 빌드 (배포용)"
echo "=========================================="
read -p "빌드 모드를 선택하세요 [1-2]: " BUILD_CHOICE

case $BUILD_CHOICE in
    1)
        echo ""
        echo "� Building DEBUG version..."
        BUILD_MODE="debug"
        OPTIMIZATION="-O0"
        DEBUG_FLAGS="-DDEBUG"
        ;;
    2)
        echo ""
        echo "� Building RELEASE version..."
        BUILD_MODE="release"
        OPTIMIZATION="-O2"
        DEBUG_FLAGS="-DNDEBUG"
        ;;
    *)
        echo "잘못된 선택입니다. 1 또는 2를 입력하세요."
        exit 1
        ;;
esac

# Auto-detect Xcode if currently using CommandLineTools (needed for ibtool)
if [ -z "$DEVELOPER_DIR" ] && xcode-select -p | grep -q "CommandLineTools"; then
    if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
        echo "Temporarily switching to Xcode toolchain for build..."
        export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    fi
fi

source Scripts/sparkle.sh

# Setup directories
rm -rf build
mkdir -p build/DKST.app/Contents/MacOS
mkdir -p build/DKST.app/Contents/Resources/Base.lproj

# Compile Sources (Manual Reference Counting)
# -mmacosx-version-min ensures the binary runs on macOS 10.15+
# even when built on newer macOS (e.g., macOS 26 beta)
echo "Compiling Sources..."
clang -arch x86_64 -arch arm64 -mmacosx-version-min=10.15 \
    -Wall -Wextra \
    $OPTIMIZATION $DEBUG_FLAGS \
    -framework Cocoa -framework InputMethodKit -framework Carbon \
    -o build/DKST.app/Contents/MacOS/DKST \
    Sources/main.m \
    Sources/ApplicationDelegate.m \
    Sources/InputController.m \
    Sources/InputController+ClientPolicy.m \
    Sources/InputController+Hanja.m \
    Sources/DKSTCompositionState.m \
    Sources/DKSTHangul.m \
    Sources/DKSTHanjaDictionary.m \
    Sources/DKSTKeyMap.m \
    Sources/DKSTConstants.m

# Process Info.plist
echo "Processing Info.plist..."
sed -e 's/${PRODUCT_NAME}/DKST/g' \
    -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/com.dinkisstyle.inputmethod.DKST/g' \
    Resources/Info.plist > build/DKST.app/Contents/Info.plist
set_plist_string build/DKST.app/Contents/Info.plist CFBundleShortVersionString "$DKST_BUNDLE_SHORT_VERSION"
set_plist_string build/DKST.app/Contents/Info.plist CFBundleVersion "$DKST_BUNDLE_VERSION"
set_plist_string build/DKST.app/Contents/Info.plist DKSTVersionDisplay "$DKST_VERSION_DISPLAY"
set_plist_string build/DKST.app/Contents/Info.plist DKSTBuildMode "$BUILD_MODE"

ime_plist=build/DKST.app/Contents/Info.plist
set_plist_string "$ime_plist" SUPublicEDKey "$SPARKLE_PUBLIC_KEY"
set_plist_string "$ime_plist" SUFeedURL "https://raw.githubusercontent.com/DINKIssTyle/DINKIssTyle-IME-macOS/main/appcast.xml"
for key in SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction SUAllowsPackageUpdates; do
    plutil -replace "$key" -bool YES "$ime_plist"
done
for key in SUEnableAutomaticChecks SUAllowsAutomaticUpdates SUEnableJavaScript SUAllowsKeyRotationBeforeExtraction; do
    plutil -replace "$key" -bool NO "$ime_plist"
done
plutil -replace SUSignedFeedFailureExpirationInterval -integer 0 "$ime_plist"

# Compile XIB
echo "Compiling XIB..."
if command -v ibtool &> /dev/null; then
    ibtool --compile build/DKST.app/Contents/Resources/Base.lproj/MainMenu.nib Resources/Base.lproj/MainMenu.xib
else
    echo "Warning: ibtool not found. Copying xib as is (might not work)."
    cp Resources/Base.lproj/MainMenu.xib build/DKST.app/Contents/Resources/Base.lproj/
fi

# Copy Resources
echo "Copying Resources..."
cp Resources/*.tiff build/DKST.app/Contents/Resources/ 2>/dev/null || :
cp Resources/*.icns build/DKST.app/Contents/Resources/ 2>/dev/null || :
cp Resources/*.pdf build/DKST.app/Contents/Resources/ 2>/dev/null || :
cp Resources/hanja.txt build/DKST.app/Contents/Resources/ 2>/dev/null || :
cp -r Resources/en.lproj build/DKST.app/Contents/Resources/
cp -r Resources/ko.lproj build/DKST.app/Contents/Resources/

# Create PkgInfo
echo "APPL????" > build/DKST.app/Contents/PkgInfo

# Build DKSTSettings.app (Integrated Preferences & Dictionary Editor)
echo "Compiling DKSTSettings..."
mkdir -p build/DKSTSettings.app/Contents/MacOS
mkdir -p build/DKSTSettings.app/Contents/Resources

clang -arch x86_64 -arch arm64 -mmacosx-version-min=10.15 \
    -Wall -Wextra \
    $OPTIMIZATION $DEBUG_FLAGS \
    -DDKST_PREFS_VERSION=\"$DKST_PREFS_VERSION\" \
    -o build/DKSTSettings.app/Contents/MacOS/DKSTSettings \
    Sources/PreferencesApp/main.m \
    Sources/DKSTSettingsWindowController.m \
    Sources/DKSTSettingsViewControllers.m \
    Sources/DKSTConstants.m \
    Sources/DKSTKeyMap.m \
    Sources/DKSTShortcutRecorder.m \
    -framework Cocoa -framework Carbon -weak_framework UniformTypeIdentifiers -I Sources

# Keep the settings executable loadable on Catalina and Big Sur.
settings=build/DKSTSettings.app/Contents
plugin="$settings/PlugIns/DKSTUpdates.bundle/Contents"
mkdir -p "$plugin/MacOS" "$settings/Frameworks"
ditto "$SPARKLE_DIR/Sparkle.framework" "$settings/Frameworks/Sparkle.framework"
cp "$SPARKLE_DIR/LICENSE" "$settings/Resources/Sparkle-LICENSE.txt"
clang -arch x86_64 -arch arm64 -mmacosx-version-min=12.0 -fobjc-arc -Wall -Wextra \
    $OPTIMIZATION $DEBUG_FLAGS -bundle -F "$SPARKLE_DIR" -framework Sparkle \
    -framework Cocoa -framework Carbon -framework Security -rpath @executable_path/../Frameworks \
    Sources/PreferencesApp/DKSTUpdates.m -o "$plugin/MacOS/DKSTUpdates"
cat > "$plugin/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DKSTUpdates</string>
<key>CFBundleIdentifier</key><string>com.dinkisstyle.inputmethod.DKST.updates</string>
<key>CFBundlePackageType</key><string>BNDL</string>
<key>CFBundleVersion</key><string>$DKST_BUNDLE_VERSION</string>
<key>NSPrincipalClass</key><string>DKSTUpdates</string>
</dict></plist>
EOF

# Create simple Info.plist for Settings
cat > build/DKSTSettings.app/Contents/Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>DKSTSettings</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>ko</string>
        <string>en</string>
    </array>
    <key>CFBundleIdentifier</key>
    <string>com.dinkisstyle.inputmethod.DKST.settings</string>
    <key>CFBundleName</key>
    <string>DKST macOS용 한글입력기</string>
    <key>CFBundleDisplayName</key>
    <string>DKST macOS용 한글입력기</string>
    <key>CFBundleIconFile</key>
    <string>DKST_pref</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>10.15</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF
set_plist_string build/DKSTSettings.app/Contents/Info.plist CFBundleShortVersionString "$DKST_BUNDLE_SHORT_VERSION"
set_plist_string build/DKSTSettings.app/Contents/Info.plist CFBundleVersion "$DKST_BUNDLE_VERSION"

# Copy Icon
cp Resources/DKST_pref.icns build/DKSTSettings.app/Contents/Resources/
cp Resources/Not_Installed.icns build/DKSTSettings.app/Contents/Resources/
cp Resources/SettingsIcons/*.pdf build/DKSTSettings.app/Contents/Resources/
cp Resources/SettingsIcons/icon.png build/DKSTSettings.app/Contents/Resources/
cp Resources/hanja.txt build/DKSTSettings.app/Contents/Resources/
cp dictup.sh build/DKSTSettings.app/Contents/Resources/

# Copy Settings app into Input Method Resources
rm -rf build/DKST.app/Contents/Resources/DKSTSettings.app
ditto build/DKSTSettings.app build/DKST.app/Contents/Resources/DKSTSettings.app

# Codesign the built apps. Debug builds default to ad-hoc signatures so a
# revoked or expired local development certificate cannot make the result
# uninstallable. DKST_CODESIGN_IDENTITY can still opt a Debug build into a
# specific identity. Release builds continue to discover Developer ID.
echo "Cleaning resource forks and extended attributes..."
xattr -cr build/DKST.app
xattr -cr build/DKSTSettings.app

AVAILABLE_IDENTITIES="$(security find-identity -v -p codesigning 2>&1 || true)"
SIGNING_IDENTITY="${DKST_CODESIGN_IDENTITY:-}"
SIGNING_LABEL=""

if [ "$BUILD_MODE" = "debug" ] && [ -z "$SIGNING_IDENTITY" ]; then
    SIGNING_IDENTITY="-"
elif [ -z "$SIGNING_IDENTITY" ]; then
    SIGNING_IDENTITY="${CODESIGN_IDENTITY:-}"
fi

if [ "$BUILD_MODE" = "release" ] && [ -z "$SIGNING_IDENTITY" ]; then
    SIGNING_IDENTITY="$(
        printf '%s\n' "$AVAILABLE_IDENTITIES" |
            awk 'index($0, "\"Developer ID Application:") { print $2; exit }'
    )"
fi

if [ "$SIGNING_IDENTITY" = "-" ] || [ -z "$SIGNING_IDENTITY" ]; then
    for settings_path in build/DKSTSettings.app build/DKST.app/Contents/Resources/DKSTSettings.app; do
        sign_sparkle "$settings_path/Contents" --force --sign -
    done
fi

if [ "$SIGNING_IDENTITY" = "-" ]; then
    echo "Codesigning with ad-hoc signatures."
    codesign --force --sign - --requirements '=designated => identifier "com.dinkisstyle.inputmethod.DKST.settings"' build/DKSTSettings.app
    codesign --force --sign - --requirements '=designated => identifier "com.dinkisstyle.inputmethod.DKST.settings"' build/DKST.app/Contents/Resources/DKSTSettings.app
    codesign --force --sign - --requirements '=designated => identifier "com.dinkisstyle.inputmethod.DKST"' build/DKST.app
elif [ -n "$SIGNING_IDENTITY" ]; then
    SIGNING_LABEL="$(
        printf '%s\n' "$AVAILABLE_IDENTITIES" |
            awk -v identity="$SIGNING_IDENTITY" '
                $2 == identity {
                    line = $0
                    sub(/^[[:space:]]*[0-9]+\)[[:space:]]+[[:xdigit:]]+[[:space:]]+/, "", line)
                    print line
                    exit
                }
            '
    )"
    if [ -z "$SIGNING_LABEL" ]; then
        SIGNING_LABEL="$SIGNING_IDENTITY"
    fi

    if [ "$BUILD_MODE" = "release" ]; then
        case "$SIGNING_LABEL $SIGNING_IDENTITY" in
            *"Developer ID Application:"*) ;;
            *)
                echo "Warning: Release distribution requires a Developer ID Application certificate."
                ;;
        esac
    fi

    echo "Codesigning with Apple identity: $SIGNING_LABEL"
    CODESIGN_ARGS=(--force --sign "$SIGNING_IDENTITY" --options runtime)
    case "$SIGNING_LABEL $SIGNING_IDENTITY" in
        *"Developer ID Application:"*)
            CODESIGN_ARGS+=(--timestamp)
            ;;
    esac

    for settings_path in build/DKSTSettings.app build/DKST.app/Contents/Resources/DKSTSettings.app; do
        sign_sparkle "$settings_path/Contents" "${CODESIGN_ARGS[@]}"
    done
    codesign "${CODESIGN_ARGS[@]}" build/DKSTSettings.app
    codesign "${CODESIGN_ARGS[@]}" build/DKST.app/Contents/Resources/DKSTSettings.app
    codesign "${CODESIGN_ARGS[@]}" build/DKST.app
else
    echo "Warning: No Developer ID Application identity found; this build is not ready for distribution."
    codesign --force --sign - --requirements '=designated => identifier "com.dinkisstyle.inputmethod.DKST.settings"' build/DKSTSettings.app
    codesign --force --sign - --requirements '=designated => identifier "com.dinkisstyle.inputmethod.DKST.settings"' build/DKST.app/Contents/Resources/DKSTSettings.app
    codesign --force --sign - --requirements '=designated => identifier "com.dinkisstyle.inputmethod.DKST"' build/DKST.app
fi

echo "Verifying code signatures..."
codesign --verify --strict --verbose=2 build/DKSTSettings.app
codesign --verify --deep --strict --verbose=2 build/DKST.app

# (DKSTDictEditor is now integrated into DKSTSettings)
