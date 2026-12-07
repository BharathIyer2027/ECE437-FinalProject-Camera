"""Offline host checks; test doubles do not establish hardware acceptance."""
import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import re
import struct
import sys
import shutil
import unittest
import uuid
from unittest.mock import Mock, patch
import xml.etree.ElementTree as ET
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "python"))
import lab10_host as host
from cmv300 import unpack_words
from sensor_board import SensorBoard


@contextmanager
def temp_dir():
    # Keep generated files in the checkout; Windows sandbox policies may deny
    # access to system temporary directories created with private ACLs.
    base = (ROOT / "tmp/host_tests").resolve()
    path = base / uuid.uuid4().hex
    path.mkdir(parents=True)
    try:
        yield str(path)
    finally:
        path.resolve().relative_to(base)
        shutil.rmtree(path)


def ramp(rows, first=0):
    return [[(r * 648 + c + first) & 1023 for c in range(648)] for r in range(rows)]


class FakeCamera:
    def __init__(self):
        self.next_frame = 251
        self.dev = object()
        self.stopped = False

    def acq_start(self, **kwargs):
        pass

    def acq_stop(self):
        self.stopped = True

    def grab_frame(self, **kwargs):
        frame = self.next_frame
        self.next_frame += 1
        return ramp(1, frame & 1023), {"pixels": 648, "blocks": 1, "seq": frame & 255}

    def ring_status(self):
        return {"frames_stored": self.next_frame & 65535, "frames_dropped": 0,
                "frame_period_us": 13000}

    def cam_status(self):
        return {"fifo_overflow": False}


class HostTests(unittest.TestCase):
    def test_exact_pattern_and_corrupt_pixel(self):
        pixels = ramp(2, 1020)
        self.assertEqual(host.validate_frame(pixels, 2, pattern=True), 1020)
        pixels[1][200] ^= 1
        with self.assertRaisesRegex(RuntimeError, "1 mismatched"):
            host.validate_frame(pixels, 2, pattern=True)

    def test_first_pixel_and_dimensions(self):
        with self.assertRaisesRegex(RuntimeError, "First test pixel"):
            host.validate_frame(ramp(1, 1), 1, pattern=True, expected_first=0)
        with self.assertRaisesRegex(RuntimeError, "Incomplete image"):
            host.validate_frame([[0] * 647], 1)
        with self.assertRaisesRegex(RuntimeError, "10-bit range"):
            host.validate_frame([[4095] * 648], 1)

    def test_snapshot_byte_order(self):
        original = ramp(1, 1000)[0]
        words = [original[i] | (original[i+1] << 10) | (original[i+2] << 20)
                 for i in range(0, 648, 3)]
        raw = struct.pack("<216I", *words)
        decoded = unpack_words(raw, 216, 1)
        self.assertEqual([int(p) for p in decoded[0]], original)

    def test_pipe_success_and_short_read(self):
        board = SensorBoard(open_now=False)
        board.dev = Mock()
        board.dev.ReadFromPipeOut.return_value = 16
        self.assertEqual(len(board.read_pipe(16)), 16)
        board.dev.ReadFromPipeOut.return_value = 8
        native = board.dev
        with self.assertRaisesRegex(RuntimeError, "returned 8; expected 16"):
            board.read_pipe(16)
        native.Close.assert_called_once()
        self.assertIsNone(board.dev)

    def test_block_read_arguments_and_error(self):
        board = SensorBoard(open_now=False)
        board.dev = Mock()
        board.dev.ReadFromBlockPipeOut.return_value = 1024
        self.assertEqual(len(board.read_btpipe(0xA1, 1024)), 1024)
        self.assertEqual(board.dev.ReadFromBlockPipeOut.call_args.args[:2], (0xA1, 1024))
        with self.assertRaises(ValueError):
            board.read_btpipe(0xA1, 1023)
        board.dev.ReadFromBlockPipeOut.return_value = -2
        with self.assertRaisesRegex(RuntimeError, "returned -2"):
            board.read_btpipe(0xA1, 1024)

    def test_counter_wrap(self):
        self.assertEqual(host.delta_counter(0, 255, 8), 1)
        self.assertEqual(host.delta_counter(3, 65534, 16), 5)

    def test_measurement_across_sequence_wrap(self):
        camera = FakeCamera()
        args = argparse.Namespace(rows=1, frames=3, exposure_ms=2)
        with temp_dir() as temp:
            result = host.measure_run(camera, args, Path(temp), "test", pattern=True)
            self.assertEqual(result["sequence_gaps"], 0)
            self.assertEqual(result["frames_delivered"], 3)
            self.assertEqual(result["stored_during_measurement"], 3)
            self.assertEqual(result["drop_fraction"], 0)
            self.assertTrue((Path(temp) / "test.csv").exists())
        self.assertTrue(camera.stopped)

    def test_paced_gap_fails_and_stops(self):
        camera = FakeCamera()
        original = camera.grab_frame
        def skip(**kwargs):
            if camera.next_frame == 255:
                camera.next_frame += 1
            return original(**kwargs)
        camera.grab_frame = skip
        args = argparse.Namespace(rows=1, frames=3, exposure_ms=2)
        with temp_dir() as temp:
            with self.assertRaisesRegex(RuntimeError, "Paced mode skipped"):
                host.measure_run(camera, args, Path(temp), "test", pattern=True)
        self.assertTrue(camera.stopped)

    def test_png_fixed_exposure_scale(self):
        with temp_dir() as temp:
            path = Path(temp) / "frame.png"
            host.save_png(path, [[0, 4, 1023] + [512] * 645])
            data = path.read_bytes()
            self.assertEqual(data[:8], b"\x89PNG\r\n\x1a\n")
            offset = 8
            while offset < len(data):
                length = struct.unpack(">I", data[offset:offset+4])[0]
                name = data[offset+4:offset+8]
                if name == b"IDAT":
                    raw = zlib.decompress(data[offset+8:offset+8+length])
                    self.assertEqual(raw[:5], b"\x00\x00\x01\xff\x80")
                    break
                offset += length + 12
            else:
                self.fail("Missing PNG data")

    def test_missing_sensor_period_fails(self):
        camera = FakeCamera()
        status = camera.ring_status
        camera.ring_status = lambda: dict(status(), frame_period_us=0)
        args = argparse.Namespace(rows=1, frames=3, exposure_ms=2)
        with temp_dir() as temp:
            with self.assertRaisesRegex(RuntimeError, "period was not measured"):
                host.measure_run(camera, args, Path(temp), "test", free_run=True)
        self.assertTrue(camera.stopped)

    def test_free_run_drop_counters_and_whole_frame_gap(self):
        camera = FakeCamera()
        original = camera.grab_frame
        def skip(**kwargs):
            if camera.next_frame == 255:
                camera.next_frame += 2
            return original(**kwargs)
        camera.grab_frame = skip
        camera.ring_status = lambda: dict(
            frames_stored=(camera.next_frame - (2 if camera.next_frame > 255 else 0)) & 65535,
            frames_dropped=2 if camera.next_frame > 255 else 0, frame_period_us=13000)
        args = argparse.Namespace(rows=1, frames=3, exposure_ms=2)
        with temp_dir() as temp:
            result = host.measure_run(camera, args, Path(temp), "test", free_run=True, pattern=True)
        self.assertEqual(result["sequence_gaps"], 2)
        self.assertEqual(result["dropped_during_measurement"], 2)
        self.assertEqual(result["stored_during_measurement"], 3)
        self.assertEqual(result["drop_fraction"], 2 / 5)
        self.assertTrue(camera.stopped)

    def test_failed_hardware_run_never_reports_pass(self):
        with temp_dir() as temp:
            out = Path(temp)
            with self.assertRaises(FileNotFoundError):
                host.main(["--bitfile", str(out / "missing.bit"), "--out", str(out), "m1"])
            report = json.loads(next(out.glob("*/summary.json")).read_text())
            self.assertFalse(report["automatic_checks_passed"])
            self.assertIn("error", report)

    def test_milestone1_saves_means_and_requires_visual_review(self):
        cam = Mock()
        cam.dev = object()
        geometry = dict(pixels_per_row=648, rows_per_frame=244, snap_words=52704,
                        or_mask=1023, and_mask=0)
        cam.grab_frame.return_value = (ramp(244), {"pixels": 158112, "blocks": 232})
        cam.geometry.return_value = geometry
        cam.set_exposure_ms.side_effect = [154, 1538]
        short = ramp(244)
        long = [[min(1023, p + 100) for p in row] for row in short]
        cam.snapshot.side_effect = [(short, geometry), (long, geometry)]
        report = {}
        with temp_dir() as temp, patch.object(host, "save_image") as save:
            host.milestone1(cam, argparse.Namespace(short_ms=2, long_ms=20), Path(temp), report)
            self.assertEqual(save.call_count, 3)
        self.assertGreater(report["mean_change_dn"], 0)
        self.assertEqual(report["pattern_bad_pixels"], 0)
        self.assertIn("visual_review_required", report)

    def test_mig_xml_matches_supplied_pin_constraints(self):
        xml = ET.parse(ROOT / "vivado/mig_xem7310_a75.prj")
        pins = {p.attrib["name"]: p.attrib["PADName"] for p in xml.findall(".//PinSelection/Pin")}
        vendor = (ROOT / "constraints/xem7310_v1.xdc").read_text()
        expected = {name: pad for pad, name in re.findall(
            r"PACKAGE_PIN\s+(\w+)\s+\[get_ports\s+\{(ddr3_[^}]+)\}", vendor)}
        self.assertEqual(len(pins), 70)
        for name, pad in pins.items():
            self.assertEqual(pad, expected[name], name)


if __name__ == "__main__":
    unittest.main()
