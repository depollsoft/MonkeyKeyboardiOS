"""Regression tests for the App Preview validator, including hosts without FFmpeg."""
import importlib.util
import unittest
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("previews", Path(__file__).with_name("render-store-previews.py"))
previews = importlib.util.module_from_spec(spec)
spec.loader.exec_module(previews)

PHONE = previews.OUTPUTS["iphone"][0]
VIDEO = {
    "codec_type": "video", "codec_name": "h264", "profile": "High", "level": 40,
    "width": 886, "height": 1920, "pix_fmt": "yuv420p", "avg_frame_rate": "30/1",
    "duration": "28.8", "nb_frames": str(previews.TOTAL),
}
AUDIO = {
    "codec_type": "audio", "codec_name": "aac", "channels": 2, "sample_rate": "48000", "duration": "28.8",
}


class PreviewValidationTests(unittest.TestCase):
    def test_missing_audio(self):
        with patch.object(previews, "probe", return_value=[VIDEO]), self.assertRaisesRegex(ValueError, "audio stream"):
            previews.validate("iphone", PHONE)

    def test_wrong_dimensions(self):
        for field in ("width", "height"):
            video = {**VIDEO, field: VIDEO[field] - 2}
            with self.subTest(field=field), patch.object(previews, "probe", return_value=[video, AUDIO]):
                with self.assertRaisesRegex(ValueError, "dimensions"):
                    previews.validate("iphone", PHONE)

    def test_frozen_keyboard_in_one_scene(self):
        # Simulate a moving caption and blinking caret above a frozen keyboard.
        # Only the lower quarter should reach the motion check. All other cuts move.
        still = bytes(160 * 64)
        changed = bytes([255]) * len(still)

        def decode(command):
            filters = command[command.index("-vf") + 1].split(",")
            keyboard_only = "crop=886:480:0:1440" in filters
            return b"".join(
                still if keyboard_only and name == "correction" else (still, changed)[index % 2]
                for name, frames in previews.CUTS
                for index in range(frames // 3)
            )

        with patch.object(previews, "probe", return_value=[VIDEO, AUDIO]), \
                patch.object(previews.subprocess, "check_output", side_effect=decode):
            with self.assertRaisesRegex(ValueError, "No keyboard action in correction"):
                previews.validate("iphone", PHONE)


if __name__ == "__main__":
    unittest.main()
