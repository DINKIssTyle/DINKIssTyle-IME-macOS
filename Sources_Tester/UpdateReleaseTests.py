import json
import runpy
import unittest
from pathlib import Path
import xml.etree.ElementTree as ET

module = runpy.run_path(str(Path(__file__).resolve().parents[1] / "Scripts/prepare-update.py"))


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        base = "https://github.com/" + module["REPO"] + "/releases/download/v2.8.9/"
        names = ["DKST-2.8.9-macOS.pkg", "DKST-KOREAN-IME-Signed.dmg"]
        self.release = dict(tag_name="v2.8.9", draft=False, prerelease=False,
                            assets=[dict(name=n, browser_download_url=base+n,
                                         state="uploaded", digest="sha256:"+"0"*64) for n in names])
        self.item = ET.Element("item")
        ET.SubElement(self.item, module["SP"] + "shortVersionString").text = "2.8.9"
        ET.SubElement(self.item, "enclosure", url=base+names[0])

    def test_release(self):
        self.assertEqual(len(list(module["validate_release"](self.release, self.item))), 2)

    def test_nonrelease(self):
        for change in [dict(draft=True), dict(prerelease=True), dict(tag_name="v2.8.9-beta3"),
                       dict(tag_name="v2.8.9-rc1"), dict(assets=self.release["assets"][:1])]:
            with self.assertRaises((ValueError, KeyError)):
                list(module["validate_release"]({**self.release, **change}, self.item))

    def test_wrong_url_or_digest(self):
        for change in [dict(browser_download_url="https://example.org/a.pkg"), dict(digest=None)]:
            data = json.loads(json.dumps(self.release))
            data["assets"][0].update(change)
            with self.assertRaises(ValueError):
                list(module["validate_release"](data, self.item))


if __name__ == "__main__":
    unittest.main()
