"""Reject missing tests, stale reference evidence and plausible-looking wrong results."""
from copy import deepcopy
from concurrent.futures import ThreadPoolExecutor
import json
import hashlib
import io
import os
import re
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from reference_common import check_provenance, compare_snapshot, parse_capture, load_expected
from regress import check_upstream, load_manifest
from external_tools import download, ensure_ripes, official_location, RIPES, host_kind
from sw_common import MemoryMap
from verification import build_program, digest, simulator


class VerificationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.memory = MemoryMap(32)
        cls.program = build_program(ROOT / "sw/reference/alu.S", ROOT / "build/verification-checker/program", 32, "i")
        cls.evidence = ROOT / "docs/reference"
        cls.record = load_expected(cls.evidence / "expected.json")["alu-rv32"]
        values = {int(index): int(value, 16) for index, value in cls.record["registers"].items()}
        cls.reg_text = "".join(f"x{i}: {values.get(i, 0)} (0x{values.get(i, 0):08x})\n" for i in range(32))
        cls.mem_text = "@" + cls.record["memory_hex"] + "\n"

    def test_current_capture_and_images(self):
        registers, signature = check_provenance(self.record, self.program, self.memory, "i", self.evidence)
        self.assertEqual(registers[8], 8)
        self.assertEqual(registers[9], 0xffffffd6)
        self.assertEqual(len(signature), 256)

    def test_reject_stale_or_relabelled_evidence(self):
        changes = []
        for key, value in (("source_sha256", {}), ("images_sha256", {}), ("initial_registers", [1] * 32),
                           ("checkpoint", 0), ("signature_address", 0), ("memory_hex", "00" * 256),
                           ("observed_registers", [0]), ("registers", {})):
            changes.append({key: value})
        bad = deepcopy(self.record["reference"])
        bad["model"] = "RV32_SS"
        changes.append({"reference": bad})
        changes.append({"expected_state_sha256": "0" * 64})
        for change in changes:
            with self.subTest(change=next(iter(change))), self.assertRaises(ValueError):
                check_provenance({**self.record, **change}, self.program, self.memory, "i", self.evidence)

    def test_reject_incomplete_capture(self):
        for registers, memory in ((self.reg_text.replace("x0:", "missing:", 1), self.mem_text),
                                  (self.reg_text + self.reg_text, self.mem_text),
                                  (self.reg_text, re.sub(r"(@[0-9a-f]{510})[0-9a-f]{2}", r"\1", self.mem_text)),
                                  (self.reg_text, self.mem_text + self.mem_text)):
            with self.subTest(register_length=len(registers), memory_length=len(memory)), self.assertRaises(ValueError):
                parse_capture(registers, memory, 32)

    def test_reject_wrong_register_or_memory(self):
        registers, signature = parse_capture(self.reg_text, self.mem_text, 32)
        memory = {str(i // 4): int.from_bytes(signature[i:i + 4], "little") for i in range(0, 256, 4)}
        snapshot = {"registers": {str(i): value for i, value in registers.items()}, "memory": memory}
        compare_snapshot(snapshot, self.record, registers, signature, self.memory)
        for where, key in (("registers", "8"), ("memory", "0")):
            wrong = deepcopy(snapshot)
            wrong[where][key] ^= 1
            with self.subTest(where=where), self.assertRaises(ValueError):
                compare_snapshot(wrong, self.record, registers, signature, self.memory)

    def test_reject_missing_manifest_requirements(self):
        original = json.loads((ROOT / "docs/test_manifest.json").read_text())
        changes = []
        missing = deepcopy(original)
        missing["cases"] = [row for row in missing["cases"] if row["id"] != "t08"]
        changes.append(missing)
        missing = deepcopy(original)
        missing["gates"].pop()
        changes.append(missing)
        missing = deepcopy(original)
        missing["official"].pop()
        changes.append(missing)
        missing = deepcopy(original)
        missing["reference"]["required"] = False
        changes.append(missing)
        missing = deepcopy(original)
        missing["official"][0].update(status="EXCLUDED", exclusion="skip")
        changes.append(missing)
        missing = deepcopy(original)
        missing["official"][0]["hardware_isas"] = []
        changes.append(missing)
        missing = deepcopy(original)
        missing["cases"][0]["widths"] = []
        changes.append(missing)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "manifest.json"
            for record in changes:
                path.write_text(json.dumps(record))
                with self.subTest(change=len(record["cases"])), self.assertRaises(ValueError):
                    load_manifest(path)
        load_manifest(ROOT / "docs/test_manifest.json")

    def test_corrupted_simulator_cache_is_rebuilt(self):
        with tempfile.TemporaryDirectory() as directory:
            path = simulator(Path(directory), self.memory, "i", "pipe")
            path.write_text("damaged simulator")
            rebuilt = simulator(Path(directory), self.memory, "i", "pipe")
            self.assertNotEqual(rebuilt.read_text(), "damaged simulator")
            self.assertEqual(json.loads(rebuilt.with_suffix(".json").read_text())["image_sha256"], digest(rebuilt))

    def test_real_upstream_edits_are_not_ignored(self):
        record = json.loads((ROOT / "docs/test_manifest.json").read_text())
        with tempfile.NamedTemporaryFile(dir=official_location(), prefix="verification-dirty-", delete=False) as stream:
            path = Path(stream.name)
            stream.write(b"deliberate untracked change\n")
        try:
            with self.assertRaises(ValueError):
                check_upstream(record)
        finally:
            path.unlink()

    def test_concurrent_cache_builds(self):
        with tempfile.TemporaryDirectory() as directory, ThreadPoolExecutor(max_workers=2) as pool:
            jobs = [pool.submit(simulator, Path(directory), self.memory, "i", "pipe") for _ in range(2)]
            paths = [job.result(timeout=60) for job in jobs]
            self.assertEqual(paths[0], paths[1])
            self.assertEqual(json.loads(paths[0].with_suffix(".json").read_text())["image_sha256"], digest(paths[0]))

    def test_verified_download_and_reuse(self):
        payload = b"verified test tool"
        expected = hashlib.sha256(payload).hexdigest()
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "tool.zip"
            with patch("external_tools.urllib.request.urlopen", return_value=io.BytesIO(payload)) as request:
                download("https://example.invalid/tool.zip", target, expected)
                self.assertEqual(request.call_count, 1)
            with patch("external_tools.urllib.request.urlopen", side_effect=AssertionError("unexpected download")):
                self.assertEqual(download("https://example.invalid/tool.zip", target, expected), target)
            target.write_bytes(b"old invalid content")
            with patch("external_tools.urllib.request.urlopen", return_value=io.BytesIO(b"bad archive")):
                with self.assertRaisesRegex(ValueError, "checksum"):
                    download("https://example.invalid/tool.zip", target, expected)
            self.assertEqual(target.read_bytes(), b"old invalid content")

    def test_ripes_cached_archive_install_and_reuse(self):
        payload = b"fixture executable"
        executable_hash = hashlib.sha256(payload).hexdigest()
        with tempfile.TemporaryDirectory() as directory:
            cache = Path(directory)
            archive = cache / "fixture.zip"
            with zipfile.ZipFile(archive, "w") as stream:
                stream.writestr("bundle/Ripes.exe", payload)
            pin = (archive.name, digest(archive), executable_hash)
            with patch.dict("external_tools.RIPES", {"windows": pin}), patch("external_tools.host_kind", return_value="windows"), \
                    patch("external_tools.shutil.which", return_value=None), patch.dict(os.environ, {"RIPES_BIN": ""}), \
                    patch("external_tools.urllib.request.urlopen", side_effect=AssertionError("unexpected download")):
                executable = ensure_ripes(cache)
                self.assertEqual(executable.read_bytes(), payload)
                self.assertEqual(ensure_ripes(cache), executable)
                with patch.dict(os.environ, {"RIPES_BIN": str(cache / "missing")}):
                    with self.assertRaisesRegex(ValueError, "RIPES_BIN"):
                        ensure_ripes(cache)

    def test_release_hashes_and_platform_selection(self):
        self.assertEqual(set(RIPES), {"windows", "mac", "linux"})
        for _, archive_hash, executable_hash in RIPES.values():
            self.assertRegex(archive_hash, r"^[0-9a-f]{64}$")
            self.assertRegex(executable_hash, r"^[0-9a-f]{64}$")
        with patch("external_tools.platform.release", return_value="6.6-microsoft-WSL2"):
            self.assertEqual(host_kind(), "windows")

    def test_live_mismatch_does_not_replace_expected_values(self):
        from check_reference import run_cases
        source = self.evidence / "expected.json"
        before = source.read_bytes()
        changed = deepcopy(self.record)
        changed["registers"]["8"] = "0x00000009"
        state = {key: changed[key] for key in ("registers", "memory_hex")}
        changed["expected_state_sha256"] = hashlib.sha256(json.dumps(state, sort_keys=True).encode()).hexdigest()
        with tempfile.TemporaryDirectory() as directory, patch("external_tools.ensure_ripes", return_value=Path("Ripes.exe")), \
                patch("capture_reference.capture", return_value=changed):
            with self.assertRaisesRegex(ValueError, "disagree with stored"):
                run_cases(Path(directory), only="alu", ripes=True)
        self.assertEqual(source.read_bytes(), before)

    def test_misalignment_cannot_be_excluded(self):
        value = json.loads((ROOT / "docs/test_manifest.json").read_text())
        missing = [row for row in value["official"] if Path(row["file"]).name == "ma_data.S"]
        self.assertEqual(len(missing), 2)
        self.assertTrue(all(row["status"] == "FAIL" and row["failure"] for row in missing))
        missing[0].update(status="EXCLUDED", exclusion="not implemented")
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "manifest.json"
            path.write_text(json.dumps(value))
            with self.assertRaises(ValueError):
                load_manifest(path)


if __name__ == "__main__":
    unittest.main()
