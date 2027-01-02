"""Yüklenen görselin geçici dosyası istekle birlikte kapanır, fiş metni loglanmaz, geçici alan dolarsa 503 döner."""
from __future__ import annotations

import contextlib
import errno
import io
import logging
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from fastapi.testclient import TestClient

import app as ocr_app
from ocr import OcrConfig, PaddleOcrEngine

SECRET = "GIZLI MARKET 123,45"
MB = 1024 * 1024


def _png(size: int) -> bytes:
    """Geçerli PNG + sondaki dolgu: çözücü dolguyu yok sayar, yükleme tam `size` bayt olur."""
    from PIL import Image

    buf = io.BytesIO()
    Image.new("RGB", (64, 64), (255, 255, 255)).save(buf, format="PNG")
    return buf.getvalue().ljust(size, b"\0")


class UploadPrivacyTests(unittest.TestCase):
    def setUp(self) -> None:
        self.spooled: list[tempfile.SpooledTemporaryFile] = []
        # Çıkarım anında geçici dosyaların kapalı olup olmadığı.
        self.closed_at_inference: list[bool] = []
        test = self

        class Recorder(tempfile.SpooledTemporaryFile):
            was_rolled = False

            def __init__(self, *args, **kwargs) -> None:
                super().__init__(*args, **kwargs)
                test.spooled.append(self)

            def rollover(self) -> None:
                super().rollover()
                self.was_rolled = True

        class FakePredictor:
            def ocr(self, img, cls=True):
                test.closed_at_inference.append(all(f.closed for f in test.spooled))
                box = [[0, 0], [60, 0], [60, 10], [0, 10]]
                return [[[box, (SECRET, 0.99)]]]

        engine = PaddleOcrEngine(
            config=OcrConfig(preprocess=False, upscale_min_side=0), predictor=FakePredictor()
        )
        ocr_app.app.dependency_overrides[ocr_app.resolve_ocr_engine] = lambda: engine
        self.addCleanup(ocr_app.app.dependency_overrides.clear)
        patcher = mock.patch("starlette.formparsers.SpooledTemporaryFile", Recorder)
        patcher.start()
        self.addCleanup(patcher.stop)
        # `with` kullanılmaz: lifespan gerçek modeli yüklemeye çalışırdı.
        self.client = TestClient(ocr_app.app)

    def _post(self, path: str, data: bytes):
        return self.client.post(path, files={"file": ("fis.png", data, "image/png")})

    def _assert_spooled_and_closed(self) -> None:
        self.assertEqual(len(self.spooled), 1)  # dosya parçası başına tek kopya
        self.assertTrue(self.spooled[0].was_rolled, "1 MB üstü yükleme geçici dosyaya taşmalıydı")
        self.assertTrue(self.spooled[0].closed)

    def test_spooled_file_is_closed_before_inference(self) -> None:
        for path in ("/ocr/extract/upload", "/ocr/parse"):
            for size in (2 * MB, ocr_app.MAX_IMAGE_BYTES):
                with self.subTest(path=path, size=size):
                    self.spooled.clear()
                    self.closed_at_inference.clear()
                    res = self._post(path, _png(size))
                    self.assertEqual(res.status_code, 200, res.text)
                    self.assertIn(SECRET, res.text)
                    self._assert_spooled_and_closed()
                    self.assertEqual(self.closed_at_inference, [True])

    def test_spooled_file_is_closed_on_error(self) -> None:
        cases = {400: b"x" * (2 * MB), 413: _png(ocr_app.MAX_IMAGE_BYTES + 1)}
        for status, data in cases.items():
            with self.subTest(status=status):
                self.spooled.clear()
                self.assertEqual(self._post("/ocr/extract/upload", data).status_code, status)
                self._assert_spooled_and_closed()

    def test_receipt_text_is_not_logged(self) -> None:
        out = io.StringIO()
        handler = logging.StreamHandler(out)
        root = logging.getLogger()
        level = root.level
        root.addHandler(handler)
        root.setLevel(logging.DEBUG)
        try:
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
                logging.getLogger("fissio.ocr").debug("kayit-acik")
                self.assertIn(SECRET, self._post("/ocr/extract/upload", _png(2 * MB)).text)
        finally:
            root.removeHandler(handler)
            root.setLevel(level)
        self.assertIn("kayit-acik", out.getvalue())
        for word in SECRET.split():
            self.assertNotIn(word, out.getvalue())

    def test_full_temp_storage_returns_503(self) -> None:
        full = OSError(errno.ENOSPC, "No space left on device")
        with mock.patch("tempfile.TemporaryFile", side_effect=full):
            with self.assertLogs("fissio.ocr", "ERROR"):
                res = self._post("/ocr/extract/upload", _png(2 * MB))
        self.assertEqual(res.status_code, 503)
        self.assertIn("full", res.json()["detail"])
        self.assertTrue(all(f.closed for f in self.spooled))
        # Servis ayakta: alan açılınca sıradaki istek çalışır; bozuk gövde eskisi gibi 400'dür.
        self.assertEqual(self._post("/ocr/extract/upload", _png(2 * MB)).status_code, 200)
        bad = self.client.post(
            "/ocr/extract/upload", content=b"x", headers={"content-type": "multipart/form-data"}
        )
        self.assertEqual(bad.status_code, 400)


if __name__ == "__main__":
    unittest.main()
