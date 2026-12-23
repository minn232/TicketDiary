import copy
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest


SPEC = importlib.util.spec_from_file_location(
    "configure_ads", Path(__file__).with_name("configure_ads.py")
)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class ConfigureAdsTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.ios = self.root / "ios/Runner/Info.plist"
        self.android = self.root / "android/app/src/main/AndroidManifest.xml"
        self.ios.parent.mkdir(parents=True)
        self.android.parent.mkdir(parents=True)
        self.ios.write_text(
            '<plist><dict><key>GADApplicationIdentifier</key>\n'
            '<string>old-ios</string><key>Unrelated</key><string>keep</string></dict></plist>'
        )
        self.android.write_text(
            '<application><meta-data android:name="com.google.android.gms.ads.APPLICATION_ID"\n'
            ' android:value="old-android" /><meta-data android:name="keep" android:value="yes" /></application>'
        )
        # Synthetic IDs for local validation only; these are never sent to Google.
        self.config = {
            "API_BASE_URL": "https://example.com/api/v1",
            "ADMOB_IOS_APP_ID": "ca-app-pub-1234567890123456~1234567890",
            "ADMOB_IOS_NEWS_UNIT_ID": "ca-app-pub-1234567890123456/2345678901",
            "ADMOB_ANDROID_APP_ID": "ca-app-pub-1234567890123456~3456789012",
            "ADMOB_ANDROID_NEWS_UNIT_ID": "ca-app-pub-1234567890123456/4567890123",
            "APP_ADS_TXT": "google.com, pub-1234567890123456, DIRECT, f08c47fec0942fa0\n",
        }

    def test_selected_platform_configuration_and_other_content_are_preserved(self):
        for platform, native in (("ios", self.ios), ("android", self.android)):
            with self.subTest(platform=platform):
                files = MODULE.prepare(self.root, self.config, platform)
                self.assertIn("keep", files[native])
                other = self.android if platform == "ios" else self.ios
                self.assertNotIn(other, files)
                output = self.root / "build/admob" / platform
                defines = json.loads(files[output / "defines.json"])
                self.assertFalse(defines["NEWS_ADS_TEST"])
                self.assertTrue(defines["NEWS_ADS_ENABLED"])
                self.assertEqual(defines["API_BASE_URL"], self.config["API_BASE_URL"])
                self.assertEqual(files[output / "app-ads.txt"], self.config["APP_ADS_TXT"])
                self.assertEqual(files[self.root / "app-ads.txt"], self.config["APP_ADS_TXT"])
                self.assertNotIn("APP_ADS_TXT", defines)
        self.assertIn("old-ios", self.ios.read_text())
        self.assertIn("old-android", self.android.read_text())

    def test_rejects_bad_ids_without_changing_files(self):
        for value in ("", None, "ca-app-pub-1234567890123456/1234567890",
                      "ca-app-pub-3940256099942544~1458002511"):
            with self.subTest(value=value):
                config = copy.deepcopy(self.config)
                config["ADMOB_IOS_APP_ID"] = value
                with self.assertRaises(ValueError):
                    MODULE.prepare(self.root, config, "ios")
                self.assertIn("old-ios", self.ios.read_text())

    def test_rejects_mismatched_unit_publisher(self):
        self.config["ADMOB_IOS_NEWS_UNIT_ID"] = "ca-app-pub-9876543210987654/2345678901"
        with self.assertRaisesRegex(ValueError, "게시자 번호"):
            MODULE.prepare(self.root, self.config, "ios")

    def test_rejects_missing_or_wrong_app_ads_authorization(self):
        for snippet in ("", "<html>not an ads file</html>",
                        "google.com, pub-9876543210987654, DIRECT",
                        "google.com, pub-1234567890123456, RESELLER"):
            with self.subTest(snippet=snippet):
                self.config["APP_ADS_TXT"] = snippet
                with self.assertRaises(ValueError):
                    MODULE.prepare(self.root, self.config, "ios")

    def test_preserves_comments_and_additional_sellers(self):
        self.config["APP_ADS_TXT"] += "# Additional network\nexample.com, 42, RESELLER\n"
        files = MODULE.prepare(self.root, self.config, "ios")
        self.assertEqual(files[self.root / "build/admob/ios/app-ads.txt"], self.config["APP_ADS_TXT"])

    def test_rejects_local_or_credentialed_production_api(self):
        for url in ("http://localhost:8000/api/v1", "https://localhost/api/v1",
                    "https://user:pass@example.com/api/v1", "https://example.com?token=test"):
            with self.subTest(url=url):
                self.config["API_BASE_URL"] = url
                with self.assertRaises(ValueError):
                    MODULE.prepare(self.root, self.config, "ios")

    def test_rejects_missing_native_setting(self):
        self.ios.write_text("<plist><dict/></plist>")
        with self.assertRaisesRegex(ValueError, "정확히 하나"):
            MODULE.prepare(self.root, self.config, "ios")


if __name__ == "__main__":
    unittest.main()
