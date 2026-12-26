"""Check the checked-in US storefront and App Review assets."""
import json
import shutil
import struct
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STORE = ROOT / "fastlane"


class StoreListingTests(unittest.TestCase):
    def test_listing_copy(self):
        folder = STORE / "metadata" / "en-US"
        for field, limit in (("name", 30), ("subtitle", 30), ("promotional_text", 170), ("description", 4000)):
            with self.subTest(field=field):
                value = (folder / f"{field}.txt").read_text(encoding="utf-8").strip()
                self.assertTrue(value)
                self.assertLessEqual(len(value), limit)
        keywords = (folder / "keywords.txt").read_bytes().strip()
        self.assertTrue(keywords)
        self.assertLessEqual(len(keywords), 100)
        description = (folder / "description.txt").read_text(encoding="utf-8")
        for field in ("privacy_url", "support_url", "marketing_url"):
            url = (folder / f"{field}.txt").read_text().strip()
            self.assertTrue(url.startswith("https://"), field)
            if field == "privacy_url":
                self.assertIn(url, description)
        self.assertIn("https://www.apple.com/legal/internet-services/itunes/dev/stdeula/", description)

    def test_storefront_order(self):
        folder = STORE / "screenshots" / "en-US"
        counts = {"iphone_6_3": 8, "iphone_6_9": 8, "ipad_13": 6, "iphone_duo": 8}
        expected = {f"{n:02}_{device}.png" for device, count in counts.items() for n in range(1, count + 1)}
        self.assertEqual({p.name for p in folder.glob("*.png")}, expected)

    def test_preview_files(self):
        folder = STORE / "app-previews" / "en-US"
        self.assertEqual({p.name for p in folder.iterdir() if not p.name.startswith(".")},
                         {"iphone_67_1.mov", "ipad_pro_3gen_129_1.mov"})
        promo = ROOT / "store/demo-videos/ads/monkeyboard-ios-ads.mp4"
        for path in [*folder.glob("*.mov"), promo]:
            with self.subTest(path=path), path.open("rb") as movie:
                self.assertEqual(movie.read(8)[4:], b"ftyp")

    @unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"), "Requires FFmpeg")
    def test_preview_format_and_keyboard_action(self):
        subprocess.run([ROOT / "Scripts/store-previews.sh", "--check"], check=True)

    def test_review_materials_match_storekit(self):
        config = json.loads((ROOT / "Tests" / "MonkeyBoard.storekit").read_text())
        products = config["products"] + [s for group in config["subscriptionGroups"] for s in group["subscriptions"]]
        for product in products:
            plan = product["productID"].split(".")[-1].capitalize()
            with self.subTest(plan=plan):
                folder = STORE / "pro" / plan
                us = next(loc for loc in product["localizations"] if loc["locale"] == "en_US")
                # Use the stricter App Store Connect limit for a non-consumable purchase.
                limit = {"NonConsumable": 45, "RecurringSubscription": 55}[product["type"]]
                self.assertTrue(2 <= len(us["displayName"]) <= 30)
                self.assertTrue(us["description"].strip())
                self.assertLessEqual(len(us["description"]), limit)
                for field, value in (("product_id", product["productID"]), ("apple_id", product["internalID"]),
                                     ("display_name", us["displayName"]), ("description", us["description"])):
                    self.assertEqual((folder / f"{field}.txt").read_text(encoding="utf-8").strip(), value)
                self.assertIn(plan, (folder / "review_notes.txt").read_text(encoding="utf-8"))
                image = (folder / f"MonkeyBoard-Pro-{plan}.png").read_bytes()
                self.assertTrue(image.startswith(b"\x89PNG\r\n\x1a\n"))
                self.assertEqual(struct.unpack(">II", image[16:24]), (1320, 2868))
