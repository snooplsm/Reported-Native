import base64
import hashlib
import importlib.util
import io
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch
import zipfile

spec = importlib.util.spec_from_file_location("prepare_onnx", Path(__file__).with_name("prepare-onnxruntime.py"))
prepare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prepare)


class PrepareOnnxTest(unittest.TestCase):
    def package(self, root, unsafe=False, simulator=True):
        libraries = [{"SupportedPlatform": "ios", "SupportedArchitectures": ["arm64"]}]
        if simulator:
            libraries.append({"SupportedPlatform": "ios", "SupportedPlatformVariant": "simulator",
                              "SupportedArchitectures": ["arm64", "x86_64"]})
        nested = io.BytesIO()
        with zipfile.ZipFile(nested, "w") as archive:
            archive.writestr("onnxruntime.xcframework/Info.plist", plistlib.dumps({"AvailableLibraries": libraries}))
            if unsafe:
                archive.writestr("../outside", "bad")
        path = root / "runtime.nupkg"
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("runtimes/ios/native/onnxruntime.xcframework.zip", nested.getvalue())
        return path, base64.b64encode(hashlib.sha512(path.read_bytes()).digest()).decode()

    def test_official_git_blob_hash(self):
        self.assertEqual(prepare.git_blob_hash(b"hello\n"), "ce013625030ba8dba906f756967f9e9ca394464a")

    def test_binary_install_and_slices(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            archive, digest = self.package(root)
            with patch.object(prepare, "PACKAGE", root), patch.object(prepare, "NUGET_SHA512", digest):
                prepare.install_binary(archive)
            self.assertTrue((root / "Artifacts/onnxruntime.xcframework/Info.plist").exists())

    def test_rejects_wrong_hash_before_extraction(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            archive, _ = self.package(root)
            with patch.object(prepare, "PACKAGE", root), self.assertRaisesRegex(ValueError, "SHA-512 mismatch"):
                prepare.install_binary(archive)
            self.assertFalse((root / "Artifacts").exists())

    def test_rejects_archive_path_traversal(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            archive, digest = self.package(root, unsafe=True)
            with patch.object(prepare, "PACKAGE", root), patch.object(prepare, "NUGET_SHA512", digest):
                with self.assertRaisesRegex(ValueError, "Unsafe"):
                    prepare.install_binary(archive)
            self.assertFalse((root / "outside").exists())

    def test_rejects_missing_simulator_slice(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            archive, digest = self.package(root, simulator=False)
            with patch.object(prepare, "PACKAGE", root), patch.object(prepare, "NUGET_SHA512", digest):
                with self.assertRaisesRegex(ValueError, "simulator slice"):
                    prepare.install_binary(archive)


if __name__ == "__main__":
    unittest.main()
