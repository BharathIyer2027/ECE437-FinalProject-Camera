"""Synthetic calibration fault injection. No hardware measurements are made."""
import json
import copy
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import part1
from part1_camera import Part1Camera, scan_eye, _training_sample


IDENTITY = dict(serial='MOCK-NO-BOARD', model='MOCK', clock_hz=40000000,
                bitfile_sha256='synthetic-test-hash', lvds=True, rows=488, cols=648)


class FakeCamera:
    hardware_evidence = False
    lvds = True

    def __init__(self, windows=None, ignored_lane=None, final_errors=False):
        self.windows = windows or [(0, 31)] * 5
        self.taps = [10] * 5
        self.checked = [0] * 5
        self.errors = [0] * 5
        self.frozen = False
        self.locks = 31
        self.writes = []
        self.ignored_lane = ignored_lane
        self.final_errors = final_errors
        self.sweep_finished = False
        self.in_final_verification = False

    def identity(self):
        return IDENTITY.copy()

    def lvds_select(self, lane, tap=0, freeze=False):
        self.frozen = freeze

    def tap(self, lane, value, freeze=False):
        self.writes.append((lane, value))
        self.frozen = freeze
        if lane != self.ignored_lane:
            self.taps[lane] = value
        if lane == 4 and value == 31:
            self.sweep_finished = True

    def align(self, lanes=31):
        self.checked = [0] * 5
        self.errors = [0] * 5
        self.locks = sum(1 << lane for lane, (lo, hi) in enumerate(self.windows)
                         if lo <= self.taps[lane] <= hi)
        if self.locks & lanes != lanes:
            raise RuntimeError('Synthetic lane unlock')
        if self.sweep_finished:
            self.in_final_verification = True

    def diagnostics(self, lane):
        self.checked[lane] += 2000
        lo, hi = self.windows[lane]
        if not lo <= self.taps[lane] <= hi or (
                self.in_final_verification and self.final_errors and lane == 4):
            self.errors[lane] += 100
        status = (0x80000060 | self.locks | (int(self.frozen) << 29)
                  | (self.taps[lane] << 20) | (lane << 16))
        return dict(checked=self.checked[lane], errors=self.errors[lane],
                    status=status, tap=self.taps[lane], offset=lane)


def calibration():
    # Schema fixture only, used to test the real-file loader. It is never
    # published as sensor evidence; its identity explicitly names a mock.
    return dict(hardware_evidence=True, identity=IDENTITY.copy(), passed=True,
                dwell_seconds=0.01, min_span_taps=4,
                lanes=[dict(lane=i, first=2+i, last=10+i, center=6+i, span_taps=8)
                       for i in range(5)])


class CalibrationTests(unittest.TestCase):
    def load(self, data, fake=None):
        fake = fake or FakeCamera()
        cam = Part1Camera.__new__(Part1Camera)
        cam.identity = fake.identity
        cam.tap = fake.tap
        cam.align = fake.align
        cam.lvds_select = fake.lvds_select
        cam.diagnostics = fake.diagnostics
        with patch('part1_camera.Path.read_text', return_value=json.dumps(data)):
            with patch('part1_camera.time.sleep'):
                cam.load_calibration('synthetic_calibration.json')
        return fake, cam

    def test_independent_windows_need_no_common_bootstrap_tap(self):
        fake = FakeCamera([(1, 7), (7, 13), (13, 19), (19, 25), (25, 31)])
        with patch('part1_camera.time.sleep'):
            result = scan_eye(fake)
        self.assertTrue(result['passed'])
        self.assertEqual(fake.taps, [4, 10, 16, 22, 28])
        self.assertEqual(len(result['lanes']), 5)
        self.assertTrue(result['final_verification']['passed'])
        self.assertFalse(result['hardware_evidence'])
        self.assertFalse(fake.frozen)

    def test_ignored_tap_load_cannot_look_like_a_wide_eye(self):
        fake = FakeCamera(ignored_lane=2)
        with patch('part1_camera.time.sleep'):
            result = scan_eye(fake)
        self.assertFalse(result['passed'])
        self.assertLess(result['lanes'][2]['span_taps'], 4)

    def test_final_combined_centers_must_have_fresh_error_check(self):
        fake = FakeCamera(final_errors=True)
        with patch('part1_camera.time.sleep'):
            result = scan_eye(fake)
        self.assertFalse(result['passed'])
        self.assertFalse(result['final_verification']['passed'])
        self.assertFalse(fake.frozen)

    def test_empty_partial_duplicate_or_invalid_lane_file_rejected_before_writes(self):
        for change in ('empty', 'partial', 'duplicate', 'invalid'):
            with self.subTest(change=change):
                data = calibration()
                if change == 'empty': data['lanes'] = []
                if change == 'partial': data['lanes'].pop()
                if change == 'duplicate': data['lanes'][4]['lane'] = 0
                if change == 'invalid': data['lanes'][4]['lane'] = 5
                fake = FakeCamera()
                with self.assertRaises(ValueError): self.load(data, fake)
                self.assertEqual(fake.writes, [])

    def test_lane_ids_determine_loading_order(self):
        data = calibration()
        data['lanes'].reverse()
        fake, cam = self.load(data)
        self.assertEqual(fake.taps, [6, 7, 8, 9, 10])
        self.assertTrue(cam.calibration_verification['passed'])

    def test_saved_pass_is_not_a_substitute_for_live_verification(self):
        fake = FakeCamera(final_errors=True)
        fake.sweep_finished = True
        with self.assertRaisesRegex(RuntimeError, 'verification'):
            self.load(calibration(), fake)
        self.assertFalse(fake.frozen)

    def test_invalid_center_span_or_identity_rejected(self):
        for change in ('boolean', 'outside', 'narrow', 'identity', 'synthetic'):
            with self.subTest(change=change):
                data = calibration()
                if change == 'boolean': data['lanes'][0]['center'] = True
                if change == 'outside': data['lanes'][0]['center'] = 31
                if change == 'narrow': data['lanes'][0].update(first=6, last=7, span_taps=1)
                if change == 'identity': data['identity']['clock_hz'] = 25000000
                if change == 'synthetic': data['hardware_evidence'] = False
                fake = FakeCamera()
                with self.assertRaises(ValueError): self.load(data, fake)
                self.assertEqual(fake.writes, [])

    def test_scan_releases_freeze_on_transport_exception(self):
        fake = FakeCamera()
        fake.diagnostics = lambda lane: (_ for _ in ()).throw(RuntimeError('USB fault'))
        with patch('part1_camera.time.sleep'):
            with self.assertRaisesRegex(RuntimeError, 'USB fault'): scan_eye(fake)
        self.assertFalse(fake.frozen)

    def test_bad_snapshot_cannot_pass(self):
        fake = FakeCamera()
        fake.lvds_select(0, freeze=True)
        before, after = fake.diagnostics(0), fake.diagnostics(0)
        self.assertTrue(_training_sample(before, after, 0, 10)['pass'])
        for failure in ('clock', 'delay_ready', 'lock', 'freeze', 'busy', 'active',
                        'offset_changed', 'offset_invalid', 'tap', 'checked_reset',
                        'errors_reset', 'saturated', 'short_dwell'):
            with self.subTest(failure=failure):
                a, b = copy.deepcopy(before), copy.deepcopy(after)
                clear_bits = dict(clock=6, delay_ready=5, lock=0, freeze=29)
                if failure in clear_bits: b['status'] &= ~(1 << clear_bits[failure])
                if failure == 'busy': b['status'] |= 1 << 30
                if failure == 'active': b['status'] |= 1 << 28
                if failure == 'offset_changed': b['offset'] = 1
                if failure == 'offset_invalid': a['offset'] = b['offset'] = 12
                if failure == 'tap': b['tap'] = 9
                if failure == 'checked_reset': b['checked'] = 1
                if failure == 'errors_reset': a['errors'], b['errors'] = 100, 0
                if failure == 'saturated': b['checked'] = 0xFFFFFFFF
                if failure == 'short_dwell': b['checked'] = a['checked'] + 999
                self.assertFalse(_training_sample(a, b, 0, 10)['pass'])

    def test_no_bootstrap_still_records_all_five_lanes(self):
        fake = FakeCamera(windows=[(40, 50)] + [(0, 31)] * 4)
        with patch('part1_camera.time.sleep'):
            result = scan_eye(fake)
        self.assertFalse(result['passed'])
        self.assertEqual(len(result['lanes']), 5)
        self.assertIsNone(result['lanes'][0]['center'])
        self.assertEqual(len(result['lanes'][4]['samples']), 32)
        self.assertFalse(fake.frozen)

    def test_parameter_validation_precedes_hardware_changes(self):
        for dwell, span in ((float('nan'), 4), (0, 4), (2, 4), (.01, 0), (.01, True)):
            fake = FakeCamera()
            with self.assertRaises(ValueError): scan_eye(fake, dwell, span)
            self.assertEqual(fake.writes, [])

    def test_alignment_bootstrap_mask_and_default_all_lanes(self):
        cam = Part1Camera.__new__(Part1Camera)
        cam.lvds_realign = lambda: None
        cam.wait_command = lambda: None
        cam.wire_out = lambda address: 0x80000061  # only lane zero locked
        with patch('part1_camera.time.sleep'), patch('part1_camera.time.monotonic', side_effect=[0, 1]):
            cam.align(lanes=1)
        with patch('part1_camera.time.sleep'), patch('part1_camera.time.monotonic', side_effect=[0, 1]):
            with self.assertRaisesRegex(RuntimeError, 'unlocked'): cam.align()


if __name__ == '__main__':
    unittest.main(verbosity=2)
