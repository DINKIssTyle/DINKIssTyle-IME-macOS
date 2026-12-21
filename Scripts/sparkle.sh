#!/bin/bash
# Source from the build scripts. Verify the pinned archive before extracting.
SPARKLE_VERSION=2.11.0
SPARKLE_SHA=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
SPARKLE_ACCOUNT=com.dinkisstyle.inputmethod.DKST
SPARKLE_PUBLIC_KEY='zhPKXFAnaUdg2Qn/+K/gk4S+APyRqNRkNl+kVsD3k1k='
cache="$HOME/Library/Caches/$SPARKLE_ACCOUNT"
mkdir -p "$cache"
archive="$cache/Sparkle-$SPARKLE_VERSION.tar.xz"
if ! test -f "$archive" || ! echo "$SPARKLE_SHA  $archive" | shasum -a 256 -c - >/dev/null; then
    download=$(mktemp "$cache/download.XXXXXX")
    curl --fail --silent --show-error --location --retry 2 --proto '=https' \
        "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz" -o "$download"
    echo "$SPARKLE_SHA  $download" | shasum -a 256 -c -
    mv "$download" "$archive"
fi
SPARKLE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/DKST-Sparkle.XXXXXX")
trap 'rm -rf "$SPARKLE_DIR"' EXIT
tar xf "$archive" -C "$SPARKLE_DIR" Sparkle.framework bin LICENSE

sign_sparkle() {
    local contents="$1" base
    shift
    base="$contents/Frameworks/Sparkle.framework/Versions/B"
    for part in XPCServices/Downloader.xpc XPCServices/Installer.xpc Autoupdate Updater.app; do
        codesign "$@" "$base/$part"
    done
    codesign "$@" "$contents/Frameworks/Sparkle.framework"
    codesign "$@" "$contents/PlugIns/DKSTUpdates.bundle"
}
