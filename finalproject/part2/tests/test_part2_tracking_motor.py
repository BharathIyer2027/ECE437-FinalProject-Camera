"""Offline Part 2B tracking and PWM protocol tests; no hardware evidence."""
import struct
import sys
from pathlib import Path
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"python"))
from part2_tracking import (target_centroid, control_request, tracking_control_request,
                            tracking_metrics, latency_ms, associate_motor_events,
                            latency_summary, tracking_overlay)
from part2_motor import (MotorController, decode_events, MAGIC, pwm_divider,
                         permille_to_pwm)


class FakeDevice:
    def __init__(self, raw=b""): self.raw = raw; self.return_count = None
    def ReadFromPipeOut(self, ep, buf):
        assert ep == 0xA5
        buf[:] = self.raw[:len(buf)]
        self.raw = self.raw[len(buf):]
        return len(buf) if self.return_count is None else self.return_count


class FakeBoard:
    def __init__(self, mapped=False):
        self.mapped = mapped; self.writes = []; self.pulses = []; self.dev = FakeDevice()
    def wire_outs(self, *eps):
        values = {0x38: (0x23 << 24) | (int(self.mapped) << 23), 0x39: 7, 0x3A: 0}
        return tuple(values[e] for e in eps)
    def wire_in(self, *args): self.writes.append(args)
    def trigger(self, bit): self.pulses.append(bit)


class Tracking(unittest.TestCase):
    def test_local_weighted_centroid_and_roi_offset(self):
        import numpy as np
        image = np.zeros((40, 60), dtype=np.uint16)
        image[18:22, 33:37] = 3500
        image[5:8, 5:8] = 2800  # unrelated reflector in ROI must not pull centroid
        got = target_centroid(image, (0, 0, 50, 35), 2500)
        self.assertTrue(got["valid"])
        self.assertAlmostEqual(got["x"], 34.5)
        self.assertAlmostEqual(got["y"], 19.5)
        self.assertGreater(got["contrast"], 100)

    def test_adaptive_background_rejects_low_contrast_and_floor(self):
        import numpy as np
        image = np.full((32, 32), 2000, dtype=np.uint16)
        image[10:12, 10:12] = 2050
        self.assertFalse(target_centroid(image, (0, 0, 32, 32), 1000)["valid"])
        self.assertFalse(target_centroid(image, (0, 0, 32, 32), 2500)["valid"])
        with self.assertRaises(ValueError): target_centroid(image, (1, 1, 1, 5), 10)

    def test_overlay_marks_center_and_target(self):
        import numpy as np
        out = tracking_overlay(np.zeros((10, 12), dtype=np.uint16), {"valid": True, "x": 4, "y": 6})
        self.assertEqual(tuple(out[0, 5]), (0, 255, 0))
        self.assertEqual(tuple(out[6, 4]), (255, 0, 255))

    def test_proportional_direction_sign_deadband_and_pwm_clamps(self):
        center = control_request(319.5, 648, 8)
        left = control_request(100, 648, 8)
        right = control_request(550, 648, 8)
        reversed_sign = control_request(550, 648, 8, direction_sign=-1)
        self.assertFalse(center["run"])
        self.assertEqual((left["direction"], right["direction"], reversed_sign["direction"]), (1, 0, 1))
        self.assertEqual((left["pwm_duty"], right["pwm_duty"]), (210, 210))
        near = control_request(333, 648, 8)
        self.assertEqual(near["pwm_duty"], 96)
        self.assertTrue(right["continuous"])
        self.assertEqual(right["duration_ticks"], 0)
        with self.assertRaises(ValueError): control_request(1, 648, 8, direction_sign=0)

    def test_metrics_and_capture_id_event_join(self):
        rows = [{"valid": True, "error_px": 3, "capture_eof_ticks": 100},
                {"valid": False, "capture_eof_ticks": 100+100800},
                {"valid": True, "error_px": -4, "capture_eof_ticks": 100+201600}]
        out = tracking_metrics(rows)
        self.assertAlmostEqual(out["rms_error_px"], 12.5**.5)
        self.assertAlmostEqual(out["loss_fraction"], 1/3)
        self.assertAlmostEqual(latency_ms(100, 100+100800), 1)
        event = {"capture_id": 7, "applied_ticks": 100+201600, "run": True}
        row = {"capture_id": 7, "capture_eof_ticks": 100, "valid": True,
               "motor_request": {"run": True}}
        joined = associate_motor_events([row], [event])
        self.assertAlmostEqual(joined[0]["frame_to_command_ms"], 2)
        self.assertEqual(latency_summary(joined)["matched_commands"], 1)
        self.assertEqual(latency_summary([dict(row, motor_request={"run": False})])["unmatched_valid_frames"], 0)
        with self.assertRaises(ValueError): associate_motor_events([row], [event, event])

    def test_synthetic_image_to_continuous_pwm_request(self):
        import numpy as np
        frame = np.zeros((488, 648), dtype=np.uint16)
        frame[220:224, 420:424] = 3500
        target = target_centroid(frame, (100, 100, 600, 400), 2500)
        request = tracking_control_request(target["x"], frame.shape[1], 8)
        self.assertTrue(target["valid"] and request["run"] and request["continuous"])
        cid = 0x10203040
        board = FakeBoard(True); motor = MotorController(board)
        motor.command(request["direction"], request["duty_permille"],
                      capture_id=cid, continuous=True)
        self.assertEqual(board.writes[0][0], 0x0E)
        self.assertEqual(board.writes[-3], (0x0B, 1 | (request["direction"] << 1) |
                                             (request["duty_permille"] << 8) | 8))
        self.assertEqual(board.writes[-2:], [(0x0C, 0), (0x0D, cid)])
        self.assertEqual(board.pulses, [3])
        event = {"capture_id": cid, "applied_ticks": 500000}
        row = {"capture_id": cid, "capture_eof_ticks": 100000, "valid": True,
               "motor_request": request}
        self.assertAlmostEqual(associate_motor_events([row], [event])[0]["frame_to_command_ms"],
                               400000*1000/100_800_000)

    def test_deadband_and_invalid_target_stop_without_pwm(self):
        request = tracking_control_request(323.5, 648, 8)
        self.assertEqual((request["run"], request["duty_permille"], request["duration_ticks"]),
                         (False, 0, 0))
        board = FakeBoard(True); motor = MotorController(board); motor.safe_off()
        self.assertEqual(board.writes[-1], (0x0B, 0))


class Motor(unittest.TestCase):
    def test_pwm_config_and_event_record_decode(self):
        self.assertEqual(pwm_divider(), (20, 19687.5))
        self.assertEqual(permille_to_pwm(1000), 255)
        raw = struct.pack("<8I", MAGIC, 7, 9, 180, 0, 0x89ABCDEF, 1, 0x1234)
        event = decode_events(raw)[0]
        self.assertEqual((event.sequence, event.run, event.direction, event.continuous,
                          event.pwm_duty, event.duration_0p1ms, event.applied_ticks),
                         (9, True, 1, True, 180, 0, 0x189ABCDEF))
        self.assertEqual(event.capture_id, 0x1234)
        with self.assertRaises(ValueError): decode_events(raw[:-1])
        with self.assertRaises(ValueError): decode_events(struct.pack("<8I", MAGIC, 7, 0, 0, 0, 0, 0, 0))

    def test_burst_record_and_host_range_validation(self):
        board = FakeBoard(True); motor = MotorController(board)
        motor.command(1, 300, 500000, 12)
        self.assertEqual(board.writes[-3], (0x0B, 1 | 2 | (300 << 8)))
        self.assertEqual(board.writes[-2:], [(0x0C, 500000), (0x0D, 12)])
        for args in ((2, 100, 500000), (0, 100, 0), (1, 0, 20),
                     (0, 100, 100800001)):
            with self.assertRaises(ValueError): motor.command(*args)
        with self.assertRaises(ValueError): motor.command(0, 100, 500, continuous=True)

    def test_mapping_and_fault_checks(self):
        board = FakeBoard(False); motor = MotorController(board)
        with self.assertRaisesRegex(RuntimeError, "not mapped"):
            motor.command(0, 200, 10000)
        board = FakeBoard(True); motor = MotorController(board)
        board.wire_outs = lambda *eps: (0x23 << 24 | 1 << 23 | 1 << 21, 7, 0)
        with self.assertRaisesRegex(RuntimeError, "fault"):
            motor.command(0, 200, 10000)
        motor.clear_fault()
        self.assertEqual(board.pulses[-1], 4)

    def test_short_pipe_read_is_rejected(self):
        board = FakeBoard(True); motor = MotorController(board)
        board.wire_outs = lambda *eps: ((0x23 << 24) | (1 << 23) | 8, 7, 8)
        board.dev.return_count = 16
        with self.assertRaises(IOError): motor.read_events()


if __name__ == "__main__": unittest.main()
