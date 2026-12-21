#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source build.config
source Scripts/sparkle.sh
version=$DKST_BUNDLE_SHORT_VERSION
build=$DKST_BUNDLE_VERSION
tag=${DKST_RELEASE_TAG:-v$version}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$tag" == "v$version" &&
   "$DKST_VERSION_DISPLAY" == "$version" && "$build" =~ ^[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$ &&
   ( "$build" == "$version" || "$build" == "$version".* ) ]] || {
    echo "정식 버전과 태그, 빌드 번호를 확인하세요." >&2; exit 1;
}
[[ $("$SPARKLE_DIR/bin/generate_keys" --account "$SPARKLE_ACCOUNT" -p) == "$SPARKLE_PUBLIC_KEY" ]] || {
    echo "DKST Sparkle 키체인 계정을 확인하세요." >&2; exit 1;
}
mkdir -p dist
feed="$SPARKLE_DIR/appcast.xml"
cat > "$feed" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<title>DKST macOS용 한글입력기</title>
<sparkle:bundleIdentifier>$SPARKLE_ACCOUNT</sparkle:bundleIdentifier>
XML
if [[ "${1:-}" != --empty ]]; then
    file="DKST-$version-macOS.pkg"
    pkg="dist/$file"
    xcrun stapler validate "$pkg"
    /usr/sbin/spctl --assess --type install "$pkg"
    /usr/sbin/pkgutil --check-signature "$pkg" | grep -F 'Developer ID Installer:' | grep -F '(QQ3GJ5KGP2)'
    /usr/sbin/pkgutil --expand "$pkg" "$SPARKLE_DIR/check"
    [[ $(xmllint --xpath 'string(/pkg-info/@version)' "$SPARKLE_DIR/check/PackageInfo") == "$build" ]]
    [[ $(xmllint --xpath 'string(/pkg-info/@identifier)' "$SPARKLE_DIR/check/PackageInfo") == "$SPARKLE_ACCOUNT.pkg" ]]
    signature=$("$SPARKLE_DIR/bin/sign_update" --account "$SPARKLE_ACCOUNT" -p "$pkg")
    "$SPARKLE_DIR/bin/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$pkg" "$signature"
    notes=$(printf '%s' "${DKST_RELEASE_NOTES:-DKST $version 정식 업데이트}" | sed 's/\&/\&amp;/g;s/</\&lt;/g;s/>/\&gt;/g')
    cat >> "$feed" <<XML
<item>
<title>DKST $version</title>
<description sparkle:format="plain-text">$notes</description>
<sparkle:version>$build</sparkle:version>
<sparkle:shortVersionString>$version</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
<enclosure url="https://github.com/DINKIssTyle/DINKIssTyle-IME-macOS/releases/download/$tag/$file" length="$(stat -f %z "$pkg")" type="application/octet-stream" sparkle:installationType="package" sparkle:edSignature="$signature"/>
</item>
XML
fi
echo '</channel></rss>' >> "$feed"
xmllint --noout "$feed"
"$SPARKLE_DIR/bin/sign_update" --account "$SPARKLE_ACCOUNT" "$feed"
"$SPARKLE_DIR/bin/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$feed"
cp "$feed" dist/appcast.xml
