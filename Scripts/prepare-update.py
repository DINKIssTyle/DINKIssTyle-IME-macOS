#!/usr/bin/env python3
"""Promote the signed feed locally only after checking the published release."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile
import urllib.request
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
REPO = "DINKIssTyle/DINKIssTyle-IME-macOS"
SP = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def validate_release(release, item):
    version = item.findtext(SP + "shortVersionString", "")
    tag = "v" + version
    if (not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
            or release.get("tag_name") != tag or release.get("draft") is not False
            or release.get("prerelease") is not False):
        raise ValueError("정식 릴리즈와 업데이트 목록의 버전을 확인하세요.")
    pkg = f"DKST-{version}-macOS.pkg"
    assets = {a["name"]: a for a in release["assets"] if a.get("state") == "uploaded"}
    for name in (pkg, "DKST-KOREAN-IME-Signed.dmg"):
        asset = assets[name]
        url = f"https://github.com/{REPO}/releases/download/{tag}/{name}"
        if asset["browser_download_url"] != url or not re.fullmatch(
                r"sha256:[0-9a-f]{64}", asset.get("digest") or ""):
            raise ValueError(f"{name} 주소 또는 해시를 확인할 수 없습니다.")
        if name == pkg and item.find("enclosure").get("url") != url:
            raise ValueError("PKG 주소가 업데이트 목록과 다릅니다.")
        yield name, asset["digest"]


def promote():
    dist = ROOT / "dist"
    feed = dist / "appcast.xml"
    subprocess.run(["bash", "-ec", 'source Scripts/sparkle.sh; '
                    '"$SPARKLE_DIR/bin/sign_update" --account "$SPARKLE_ACCOUNT" '
                    '--verify dist/appcast.xml'], cwd=ROOT, check=True)
    item = ET.parse(feed).find("channel/item")
    if item is None:
        raise ValueError("설치 패키지가 포함된 서명 목록을 생성하세요.")
    version = item.findtext(SP + "shortVersionString", "")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("정식 버전을 지정하세요.")
    url = f"https://api.github.com/repos/{REPO}/releases/tags/v{version}"
    with urllib.request.urlopen(url, timeout=20) as response:
        release = json.load(response)
    for name, digest in validate_release(release, item):
        if "sha256:" + hashlib.sha256((dist / name).read_bytes()).hexdigest() != digest:
            raise ValueError(f"{name} 파일이 배포본과 다릅니다.")
    target = ROOT / "appcast.xml"
    with tempfile.TemporaryDirectory(dir=ROOT) as directory:
        temp = Path(directory) / target.name
        temp.write_bytes(feed.read_bytes())
        temp.replace(target)
    print("검증 완료. appcast.xml을 검토하고 main에 반영하세요.")


if __name__ == "__main__":
    promote()
