#!/bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

BUILD_CONFIG="${SCRIPT_DIR}/build.config"
if [ -f "$BUILD_CONFIG" ]; then
    # shellcheck source=/dev/null
    source "$BUILD_CONFIG"
fi

: "${DKST_BUNDLE_SHORT_VERSION:=2.0}"
: "${DKST_BUNDLE_VERSION:=2.0.0}"

APP_PATH="${SCRIPT_DIR}/build/DKST.app"
DIST_DIR="${SCRIPT_DIR}/dist"
PACKAGE_PATH="${DIST_DIR}/DKST-${DKST_BUNDLE_SHORT_VERSION}-macOS.pkg"
PACKAGE_IDENTIFIER="com.dinkisstyle.inputmethod.DKST.pkg"
PACKAGE_SCRIPTS="${SCRIPT_DIR}/Packaging/Scripts"
COMPONENT_PLIST="${SCRIPT_DIR}/Packaging/component.plist"
NOTARY_PROFILE="${DKST_NOTARY_PROFILE:-DKST-notary}"
INSTALLER_IDENTITY="${DKST_INSTALLER_IDENTITY:-}"
SKIP_BUILD=false
NOTARIZE=false

usage() {
    cat <<'EOF'
사용법: ./build-pkg.sh [옵션]

옵션:
  --skip-build          기존 build/DKST.app을 사용합니다.
  --notarize            PKG를 공증하고 티켓을 부착합니다.
  --notary-profile NAME notarytool Keychain 프로필을 지정합니다.
  -h, --help            도움말을 표시합니다.

환경변수:
  DKST_INSTALLER_IDENTITY  Developer ID Installer 인증서 이름 또는 SHA-1
  DKST_NOTARY_PROFILE      notarytool Keychain 프로필(기본값: DKST-notary)

예:
  ./build-pkg.sh                     # 대화형 메뉴
  ./build-pkg.sh --notarize
  ./build-pkg.sh --skip-build --notarize
EOF
}

interactive_menu() {
    local choice=""
    local entered_profile=""
    local build_description=""
    local notarize_description=""
    local confirmation=""

    echo "=================================================="
    echo " DKST macOS 설치 패키지 제작 도우미"
    echo " 버전: ${DKST_BUNDLE_SHORT_VERSION} (${DKST_BUNDLE_VERSION})"
    echo "=================================================="
    echo ""
    echo "1 - 앱을 새로 빌드하고 서명된 PKG 만들기"
    echo "2 - 기존 build/DKST.app으로 서명된 PKG 만들기"
    echo "3 - 앱을 새로 빌드하고 PKG 제작 + 공증하기"
    echo "4 - 기존 build/DKST.app으로 PKG 제작 + 공증하기"
    echo ""
    echo "0 - 종료"
    echo ""

    while true; do
        read -r -p "원하는 작업을 선택하세요 [0-4]: " choice
        case "$choice" in
            1)
                SKIP_BUILD=false
                NOTARIZE=false
                break
                ;;
            2)
                SKIP_BUILD=true
                NOTARIZE=false
                break
                ;;
            3)
                SKIP_BUILD=false
                NOTARIZE=true
                break
                ;;
            4)
                SKIP_BUILD=true
                NOTARIZE=true
                break
                ;;
            0)
                echo "PKG 제작을 종료합니다."
                exit 0
                ;;
            *)
                echo "잘못된 선택입니다. 0부터 4 사이의 번호를 입력해 주세요."
                ;;
        esac
    done

    if [ "$NOTARIZE" = true ]; then
        echo ""
        read -r -p "notarytool 프로필 [${NOTARY_PROFILE}]: " entered_profile
        if [ -n "$entered_profile" ]; then
            NOTARY_PROFILE="$entered_profile"
        fi
    fi

    if [ "$SKIP_BUILD" = true ]; then
        build_description="기존 build/DKST.app 사용"
    else
        build_description="Release 앱 새로 빌드"
    fi

    if [ "$NOTARIZE" = true ]; then
        notarize_description="예 (프로필: ${NOTARY_PROFILE})"
    else
        notarize_description="아니요"
    fi

    echo ""
    echo "--------------------------------------------------"
    echo "선택한 작업"
    echo "  앱 준비: ${build_description}"
    echo "  Apple 공증: ${notarize_description}"
    echo "  출력 파일: ${PACKAGE_PATH}"
    echo "--------------------------------------------------"
    read -r -p "계속하시겠습니까? [Y/n]: " confirmation
    case "$confirmation" in
        n|N|no|NO|No)
            echo "PKG 제작을 취소했습니다."
            exit 0
            ;;
    esac
    echo ""
}

if [ "$#" -eq 0 ]; then
    interactive_menu
fi

while [ "$#" -gt 0 ]; do
    case "$1" in
        --skip-build)
            SKIP_BUILD=true
            ;;
        --notarize)
            NOTARIZE=true
            ;;
        --notary-profile)
            shift
            if [ "$#" -eq 0 ]; then
                echo "오류: --notary-profile 뒤에 프로필 이름이 필요합니다." >&2
                exit 64
            fi
            NOTARY_PROFILE="$1"
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "오류: 알 수 없는 옵션입니다: $1" >&2
            usage >&2
            exit 64
            ;;
    esac
    shift
done

if [ "$SKIP_BUILD" = false ]; then
    echo "DKST Release 앱을 빌드하는 중..."
    printf '2\n' | "${SCRIPT_DIR}/build.sh"
fi

if [ ! -d "$APP_PATH" ]; then
    echo "오류: 빌드된 앱을 찾지 못했습니다: $APP_PATH" >&2
    exit 1
fi

plist="$APP_PATH/Contents/Info.plist"
[[ $(plutil -extract CFBundleVersion raw -o - "$plist") == "$DKST_BUNDLE_VERSION" &&
   $(plutil -extract CFBundleShortVersionString raw -o - "$plist") == "$DKST_BUNDLE_SHORT_VERSION" &&
   $(plutil -extract DKSTBuildMode raw -o - "$plist") == release &&
   -f "$APP_PATH/Contents/Resources/DKSTSettings.app/Contents/PlugIns/DKSTUpdates.bundle/Contents/MacOS/DKSTUpdates" ]] || {
    echo "현재 버전으로 Release 빌드를 다시 실행하세요." >&2; exit 1;
}
echo "앱의 Developer ID 서명을 확인하는 중..."
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_PATH"
APP_SIGNATURE="$(/usr/bin/codesign --display --verbose=4 "$APP_PATH" 2>&1)"
if ! printf '%s\n' "$APP_SIGNATURE" |
    /usr/bin/grep -q '^Authority=Developer ID Application:'; then
    echo "오류: DKST.app이 Developer ID Application 인증서로 서명되지 않았습니다." >&2
    exit 1
fi

AVAILABLE_IDENTITIES="$(/usr/bin/security find-identity -v 2>&1 || true)"
if [ -z "$INSTALLER_IDENTITY" ]; then
    INSTALLER_IDENTITY="$(
        printf '%s\n' "$AVAILABLE_IDENTITIES" |
            /usr/bin/awk '/"Developer ID Installer:/ { print $2; exit }'
    )"
fi

if [ -z "$INSTALLER_IDENTITY" ]; then
    cat >&2 <<EOF
오류: Developer ID Installer 인증서를 찾지 못했습니다.

Apple Developer > Certificates에서 Developer ID Installer 인증서를
생성하고 개인 키와 함께 Keychain에 설치한 후 다시 실행하세요.

확인 명령:
  security find-identity -v
EOF
    exit 1
fi

IDENTITY_LABEL="$(
    printf '%s\n' "$AVAILABLE_IDENTITIES" |
        /usr/bin/awk -v identity="$INSTALLER_IDENTITY" '
            $2 == identity {
                line = $0
                sub(/^[[:space:]]*[0-9]+\)[[:space:]]+[[:xdigit:]]+[[:space:]]+/, "", line)
                print line
                exit
            }
        '
)"
if [ -z "$IDENTITY_LABEL" ]; then
    IDENTITY_LABEL="$INSTALLER_IDENTITY"
fi
echo "PKG 서명 인증서: $IDENTITY_LABEL"

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dkst-pkg.XXXXXX")"
cleanup() {
    rm -rf "$TEMP_DIR"
}
trap cleanup EXIT

PAYLOAD_ROOT="${TEMP_DIR}/root"
INSTALL_PATH="${PAYLOAD_ROOT}/DKST.app"
mkdir -p "$(dirname "$INSTALL_PATH")" "$DIST_DIR"
chmod 700 "$(dirname "$INSTALL_PATH")"
# Finder 메타데이터와 리소스 포크는 PKG에 AppleDouble(._*) 파일을 만들 수
# 있으므로 제외합니다. 앱의 코드 서명과 stapler 티켓은 일반 파일이어서 유지됩니다.
/usr/bin/ditto --norsrc --noextattr --noqtn --noacl \
    "$APP_PATH" "$INSTALL_PATH"

echo "패키지 안의 앱 서명을 재확인하는 중..."
/usr/bin/codesign --verify --deep --strict --verbose=2 "$INSTALL_PATH"

rm -f "$PACKAGE_PATH"
echo "서명된 PKG를 생성하는 중..."
PKGBUILD_LOG="${TEMP_DIR}/pkgbuild.log"
if ! COPYFILE_DISABLE=1 /usr/bin/pkgbuild \
        --root "$PAYLOAD_ROOT" \
        --install-location /private/var/db/com.dinkisstyle.inputmethod.DKST \
        --identifier "$PACKAGE_IDENTIFIER" \
        --version "$DKST_BUNDLE_VERSION" \
        --component-plist "$COMPONENT_PLIST" \
        --ownership recommended \
        --scripts "$PACKAGE_SCRIPTS" \
        --sign "$INSTALLER_IDENTITY" \
        "$PACKAGE_PATH" 2>"$PKGBUILD_LOG"; then
    /bin/cat "$PKGBUILD_LOG" >&2
    exit 1
fi
# 최신 macOS가 보호하는 provenance 확장 속성에서 발생하는 무해한 경고만
# 성공 후 숨깁니다. 다른 pkgbuild 메시지와 실제 실패 로그는 그대로 표시합니다.
/usr/bin/grep -v '^write: Permission denied$' "$PKGBUILD_LOG" >&2 || true

echo "PKG 서명을 확인하는 중..."
/usr/sbin/pkgutil --check-signature "$PACKAGE_PATH"

if [ "$NOTARIZE" = true ]; then
    echo "Apple 공증 서비스에 제출하는 중..."
    NOTARY_OUTPUT="$(
        xcrun notarytool submit "$PACKAGE_PATH" \
            --keychain-profile "$NOTARY_PROFILE" \
            --wait 2>&1
    )" || {
        printf '%s\n' "$NOTARY_OUTPUT" >&2
        exit 1
    }
    printf '%s\n' "$NOTARY_OUTPUT"

    if ! printf '%s\n' "$NOTARY_OUTPUT" |
        /usr/bin/grep -q 'status: Accepted'; then
        SUBMISSION_ID="$(
            printf '%s\n' "$NOTARY_OUTPUT" |
                /usr/bin/awk '/^[[:space:]]*id:/ { print $2; exit }'
        )"
        echo "오류: Apple 공증이 승인되지 않았습니다." >&2
        if [ -n "$SUBMISSION_ID" ]; then
            echo "로그 확인:" >&2
            echo "  xcrun notarytool log $SUBMISSION_ID --keychain-profile \"$NOTARY_PROFILE\"" >&2
        fi
        exit 1
    fi

    echo "공증 티켓을 PKG에 부착하는 중..."
    xcrun stapler staple "$PACKAGE_PATH"
    xcrun stapler validate "$PACKAGE_PATH"

    echo "Gatekeeper 설치 정책을 확인하는 중..."
    /usr/sbin/spctl --assess --type install --verbose=4 "$PACKAGE_PATH"
fi

echo ""
echo "PKG 제작 완료:"
echo "  $PACKAGE_PATH"
if [ "$NOTARIZE" = false ]; then
    echo ""
    echo "주의: 이 PKG는 아직 공증되지 않았습니다."
    echo "공증까지 진행하려면 ./build-pkg.sh --skip-build --notarize 를 실행하세요."
fi

if [ "$NOTARIZE" = true ]; then
    mkdir -p "$TEMP_DIR/dmg"
    cp "$PACKAGE_PATH" "$TEMP_DIR/dmg/"
    dmg="$DIST_DIR/DKST-KOREAN-IME-Signed.dmg"
    hdiutil create -ov -format UDZO -volname "DKST $DKST_BUNDLE_SHORT_VERSION" \
        -srcfolder "$TEMP_DIR/dmg" "$dmg"
    app_identity=$(printf '%s\n' "$APP_SIGNATURE" | sed -n 's/^Authority=\(Developer ID Application:.*\)/\1/p')
    codesign --force --timestamp --sign "$app_identity" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    "$SCRIPT_DIR/Scripts/make-appcast.sh"
    echo "DMG, PKG, appcast.xml 준비 완료: $DIST_DIR"
fi
