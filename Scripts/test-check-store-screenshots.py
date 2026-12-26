import contextlib
import importlib.util
import io
import struct
import tempfile
import unittest
import zlib
from pathlib import Path

spec = importlib.util.spec_from_file_location("checker", Path(__file__).with_name("check-store-screenshots.py"))
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)


def png(size, color=2, extra=b""):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = chunk(b"IHDR", struct.pack(">IIBBBBB", *size, 8, color, 0, 0, 0))
    return b"\x89PNG\r\n\x1a\n" + header + (chunk(b"tRNS", extra) if extra else b"") + chunk(b"IDAT", b"") + chunk(b"IEND", b"")


class CheckStoreScreenshotsTests(unittest.TestCase):
    phone = (1320, 2868)

    def check(self, files, required):
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            for name, data in files.items():
                (Path(folder) / name).write_bytes(data)
            return checker.problems(Path(folder), required)

    def test_requires_only_the_requested_devices(self):
        files = {"01_iphone_6_9.png": png(self.phone)}
        self.assertEqual(self.check(files, ["iphone_6_9"]), [])
        self.assertEqual(self.check(files, []), [])
        missing = self.check(files, list(checker.SIZES))
        self.assertEqual({issue.split(":")[0] for issue in missing}, {"iphone_6_3", "ipad_13", "iphone_duo"})

    def test_medium_and_large_iphone_have_distinct_sizes(self):
        medium = {"01_iphone_6_3.png": png((1206, 2622))}
        self.assertEqual(self.check(medium, ["iphone_6_3"]), [])
        wrong = {"01_iphone_6_3.png": png(self.phone)}
        self.assertIn("1320 x 2868", self.check(wrong, ["iphone_6_3"])[0])

    def test_rejects_an_empty_folder(self):
        self.assertEqual(len(self.check({}, [])), 1)

    def test_rejects_both_kinds_of_transparency(self):
        for data in (png(self.phone, color=6), png(self.phone, extra=bytes(6))):
            self.assertEqual(self.check({"01_iphone_6_9.png": data}, []), ["01_iphone_6_9.png: has transparency"])

    def test_rejects_wrong_sizes_and_too_many(self):
        self.assertEqual(len(self.check({"01_iphone_6_9.png": png((1320, 2867))}, [])), 1)
        self.assertEqual(len(self.check({f"{n:02}_iphone_6_9.png": png(self.phone) for n in range(11)}, [])), 1)


if __name__ == "__main__":
    unittest.main()
