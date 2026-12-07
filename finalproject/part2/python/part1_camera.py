"""Part 1 hardware session. Every session configures a fresh FPGA image.

Uses the Lab 9/10 SPI/USB implementation, with the final receiver's explicit
diagnostic snapshots and 32-bit sequence records. No hardware is simulated here.
"""
import hashlib
import json
import math
import struct
import time
from pathlib import Path
from cmv300 import CMV300


class Part1Camera(CMV300):
    hardware_evidence = True

    def __init__(self, bitfile, clock40=True, rows=488):
        super().__init__(str(bitfile))
        try:
            if self.design_id() != 0xEC437008:
                raise RuntimeError("Requires final-project design EC437008; rebuild both bitfiles")
            self.dev.SetTimeout(5000)
            self.rows = rows
            if clock40 and not self.lvds:
                raise ValueError("Parallel build must use --clock 25")
            self.set_clk40(clock40)
            self.power_up()
            self.wait_ddr3()
            self.configure(rows=rows, skip=0, exposure=1)
            self.wire_in(0x06, rows)
            self.spi_write16(55, 1)
            self.last_sequence = None
        except BaseException:
            self.close()
            raise

    def lvds_load_taps(self, path=None):
        # The old Lab 10 calibration did not identify board/clock/bitstream.
        # Part 1 only loads explicitly requested calibration files below.
        return False

    def guard(self):
        status, metadata = self.wire_outs(0x24, 0x30)
        if status & ((1 << 31) | (1 << 14) | (1 << 15)) or metadata & (1 << 15):
            raise RuntimeError(f"Acquisition fault: status={status:08x}, metadata={metadata:08x}. "
                               "End this session and reload the FPGA; do not retrain mid-frame.")

    def wait_command(self):
        # USB write completion precedes clock-domain acknowledgement.
        time.sleep(0.001)
        deadline = time.monotonic() + 0.2
        while self.wire_out(0x2F) & (1 << 30):
            if time.monotonic() > deadline:
                raise TimeoutError("Receiver command not acknowledged; check returned clock")
            time.sleep(0.001)

    def tap(self, lane, value, freeze=False):
        if not 0 <= lane < 5 or not 0 <= value < 32:
            raise ValueError("lane 0..4; tap 0..31")
        self.lvds_select(lane, value, freeze=freeze)
        self.cam_trigger(9)
        self.wait_command()

    def diagnostics(self, lane):
        # Selection is captured with request; result bus is held until next request.
        self.wire_in(0x07, lane << 5, 0xE0)
        self.cam_trigger(11)
        self.wait_command()
        checked, errors, status = self.wire_outs(0x29, 0x2A, 0x2F)
        return {"checked": checked, "errors": errors, "status": status,
                "offset": (status >> 16) & 15, "tap": (status >> 20) & 31}

    def align(self, lanes=0x1F):
        """Retrain all aligners, requiring only the requested lanes for bootstrap."""
        if type(lanes) is not int or not 1 <= lanes <= 0x1F:
            raise ValueError("Alignment lane mask must be 1..31")
        self.lvds_realign()
        self.wait_command()
        deadline = time.monotonic() + 0.05
        while True:
            status = self.wire_out(0x2F)
            if status & (0x60 | lanes) == (0x60 | lanes) and not status & (1 << 30):
                return
            if time.monotonic() >= deadline:
                raise RuntimeError(f"Receiver not ready/lanes {lanes:02x} unlocked: {status:08x}")
            time.sleep(0.001)

    def identity(self):
        return {"serial": self.serial, "model": self.model, "clock_hz": self.clk_in_hz,
                "lvds": self.lvds, "rows": self.rows, "cols": 648,
                "bitfile_sha256": hashlib.sha256(Path(self.bitfile).read_bytes()).hexdigest()}

    def load_calibration(self, path):
        cal = json.loads(Path(path).read_text())
        centers, dwell = _calibration_centers(cal, self.identity())
        self.calibration_verification = {"passed": False}
        try:
            for lane, center in enumerate(centers):
                self.tap(lane, center)
            self.calibration_verification = _verify_centers(self, centers, dwell)
            if not self.calibration_verification["passed"]:
                raise RuntimeError("Calibration live verification failed; run a fresh eye scan")
        finally:
            self.lvds_select(0)  # release freeze without loading a delay

    def exposure(self, milliseconds):
        if milliseconds <= 0:
            raise ValueError("Exposure must be positive")
        count = self.set_exposure_ms(milliseconds)
        readback = self.spi_read(42, 3)
        if count != sum(v << (8*i) for i, v in enumerate(readback)):
            raise RuntimeError("Exposure register readback mismatch")
        return {"requested_ms": milliseconds, "register": count,
                "actual_ms": count * 325 / self.clk_in_hz * 1000}

    def start(self, streaming=False):
        self.guard()
        if self.lvds and self.wire_out(0x2F) & 0x7F != 0x7F:
            raise RuntimeError("All lanes, delay calibration, and clock must be ready before capture")
        self.spi_write16(55, 65535 if streaming else 1)
        ctrl = 1 | (4 if self.clk_in_hz > 32e6 else 0) | 2
        if streaming:
            ctrl |= 0x30
        self.wire_in(0x04, ctrl)

    def metadata(self, n):
        deadline = time.monotonic() + 1
        while (self.wire_out(0x30) & 0xFFF) < 4*n:
            self.guard()
            if time.monotonic() > deadline:
                raise TimeoutError("Image received without matching frame metadata")
        buf = bytearray(n*16)
        got = self.dev.ReadFromPipeOut(0xA2, buf)
        if got != len(buf):
            raise RuntimeError(f"Short metadata transfer: {got}/{len(buf)}")
        records = []
        for magic, sequence, pixels, blocks in struct.iter_unpack("<4I", buf):
            if magic != 0xC3010001 or pixels != 648*self.rows or blocks != self.frame_blocks(self.rows):
                raise RuntimeError("Metadata/image geometry or framing mismatch")
            gap = 0 if self.last_sequence is None else (sequence-self.last_sequence-1) & 0xFFFFFFFF
            if gap >= 0x80000000:
                raise RuntimeError("Duplicate or out-of-order frame sequence")
            self.last_sequence = sequence
            records.append({"sequence": sequence, "gap_before": gap, "pixels": pixels, "blocks": blocks})
        self.guard()
        return records

    def frame(self):
        self.guard()
        deadline=time.monotonic()+5
        while (self.wire_out(0x24)>>5)&7 == 0:
            self.guard()
            if time.monotonic()>deadline:
                raise TimeoutError("No complete frame ready within five seconds")
            time.sleep(.0005)
        self.cam_trigger(6)
        # Wait for THIS dispatch record, rather than accepting the previous
        # read's nonzero length register before read_req has crossed domains.
        info=self.metadata(1)[0]
        raw=self.read_btpipe(0xA1,info["blocks"]*1024)
        import numpy as np
        data=np.frombuffer(raw,dtype=np.uint8)
        if data[self.rows*648*3//2:].any():
            raise RuntimeError("Nonzero frame padding")
        px=self.unpack_frame(data,self.rows)
        self.cam_trigger(7)
        self.guard()
        info.update(rows=self.rows,bytes=len(raw),bits=12 if self.lvds else 10)
        return px,info

    def stream(self, n):
        if not 1 <= n <= 64:
            raise ValueError("Stream batch must be 1..64 frames")
        self.guard()
        raw = self.read_stream(n, self.rows, unpack=False)
        if raw[:, self.rows*648*3//2:].any():
            raise RuntimeError("Nonzero frame padding: stream boundaries or transport corrupted")
        return raw, self.metadata(n)

    def shutdown(self):
        if self.dev is not None:
            # A normal stop can discard an in-flight tail. Every new CLI command
            # reloads the bitstream; no partial FIFO data can cross sessions.
            self.wire_in(0x04, 0)
            self.close()


def eye_window(passing):
    """Longest nonwrapping observed interval; boundaries may be scan-limited."""
    runs = []; start = None
    for i, good in enumerate(list(passing)+[False]):
        if good and start is None:
            start = i
        elif not good and start is not None:
            runs.append((start, i-1)); start = None
    if not runs:
        return None
    lo, hi = max(runs, key=lambda pair: pair[1]-pair[0])
    center = (lo+hi)//2
    return {"first": lo, "last": hi, "center": center, "span_taps": hi-lo,
            "passing_samples": hi-lo+1, "span_ps": (hi-lo)*78.125,
            "left_margin_ps": (center-lo)*78.125, "right_margin_ps": (hi-center)*78.125,
            "scan_limited_left": lo == 0, "scan_limited_right": hi == 31}


def _scan_parameters(dwell, min_span):
    if type(dwell) not in (int, float) or not math.isfinite(dwell) or not .001 <= dwell <= 1:
        raise ValueError("Eye dwell must be finite and between 0.001 and 1 second")
    if type(min_span) is not int or not 1 <= min_span <= 31:
        raise ValueError("Minimum eye span must be 1..31 taps")


def _calibration_centers(cal, identity):
    """Validate the entire file before changing any hardware setting."""
    if not isinstance(cal, dict) or cal.get("passed") is not True or cal.get("hardware_evidence") is not True:
        raise ValueError("Calibration requires a passing hardware eye scan")
    saved_identity = cal.get("identity")
    if not isinstance(saved_identity, dict):
        raise ValueError("Calibration identity is missing")
    for key in ("serial", "clock_hz", "bitfile_sha256", "lvds"):
        if key not in saved_identity or saved_identity[key] != identity[key]:
            raise ValueError(f"Calibration {key} does not match this session")
    if identity["lvds"] is not True:
        raise ValueError("Calibration requires an LVDS session")
    dwell, min_span = cal.get("dwell_seconds", .01), cal.get("min_span_taps", 4)
    _scan_parameters(dwell, min_span)
    lanes = cal.get("lanes")
    if not isinstance(lanes, list) or len(lanes) != 5:
        raise ValueError("Calibration must contain all five lanes")
    centers = [None] * 5
    for lane in lanes:
        if not isinstance(lane, dict) or any(type(lane.get(k)) is not int
                for k in ("lane", "first", "last", "center", "span_taps")):
            raise ValueError("Calibration lane/window fields must be integers")
        idx, lo, hi, center = lane["lane"], lane["first"], lane["last"], lane["center"]
        if not 0 <= idx < 5 or centers[idx] is not None:
            raise ValueError("Calibration requires unique lane IDs 0..4")
        if not 0 <= lo <= center <= hi < 32 or hi-lo != lane["span_taps"] or hi-lo < min_span:
            raise ValueError(f"Invalid or insufficient eye window for lane {idx}")
        centers[idx] = center
    return centers, dwell


def _training_sample(before, after, lane, tap, all_lanes=False):
    """Reject resets, saturation, stale loads and unlocked/unfrozen measurements."""
    required = 0x60 | (0x1F if all_lanes else 1 << lane)
    valid = before["offset"] == after["offset"] and 0 <= before["offset"] < 12
    for snap in (before, after):
        status = snap["status"]
        valid &= (snap["tap"] == tap and status & required == required
                  and bool(status & (1 << 29)) and not status & ((1 << 30) | (1 << 28))
                  and 0 <= snap["errors"] <= snap["checked"] < 0xFFFFFFFF)
    checked, errors = after["checked"]-before["checked"], after["errors"]-before["errors"]
    valid &= 0 <= errors <= checked
    return {"tap": tap, "checked": checked, "errors": errors,
            "measurement_valid": bool(valid), "pass": bool(valid and checked >= 1000 and errors == 0),
            "before": before, "after": after}


def _verify_centers(cam, centers, dwell):
    """Retrain at the combined settings, then check all lanes over a shared dwell."""
    result = {"passed": False, "dwell_seconds": dwell, "lanes": []}
    try:
        cam.lvds_select(0)
        try:
            cam.align()
        except RuntimeError as exc:
            result["error"] = str(exc)
            return result
        cam.lvds_select(0, freeze=True)
        before = [cam.diagnostics(lane) for lane in range(5)]
        time.sleep(dwell)
        for lane, center in enumerate(centers):
            sample = _training_sample(before[lane], cam.diagnostics(lane), lane, center, all_lanes=True)
            result["lanes"].append(dict(sample, lane=lane))
        result["passed"] = all(sample["pass"] for sample in result["lanes"])
        return result
    finally:
        cam.lvds_select(0)


def scan_eye(cam, dwell=0.01, min_span=4):
    if not cam.lvds:
        raise ValueError("Eye scan requires LVDS bitfile")
    _scan_parameters(dwell, min_span)
    result = {"hardware_evidence": bool(getattr(cam, "hardware_evidence", False)),
              "identity": cam.identity(), "dwell_seconds": dwell, "min_span_taps": min_span,
              "nominal_tap_ps": 78.125, "lanes": [], "passed": False}
    centers = []
    try:
        for lane in range(5):
            # Each lane can have a different eye; requiring a common tap would
            # reject usable independent windows. Retraining resets counters.
            bootstrap = None
            for value in [10]+[v for v in range(32) if v != 10]:
                cam.tap(lane, value)
                try:
                    cam.align(lanes=1 << lane)
                except RuntimeError:
                    continue
                cam.lvds_select(lane, freeze=True)
                before = cam.diagnostics(lane)
                time.sleep(dwell)
                if _training_sample(before, cam.diagnostics(lane), lane, value)["pass"]:
                    bootstrap = value
                    break
            if bootstrap is None:
                result["lanes"].append({"lane": lane, "center": None, "samples": [],
                                        "error": "No stable bootstrap tap"})
                centers.append(None)
                continue
            samples = []
            for tap in range(32):
                cam.tap(lane, tap, freeze=True)
                before = cam.diagnostics(lane)
                time.sleep(dwell)
                samples.append(_training_sample(before, cam.diagnostics(lane), lane, tap))
            window = eye_window([s["pass"] for s in samples])
            if window is None:
                result["lanes"].append({"lane": lane, "samples": samples, "center": None})
                centers.append(None)
                cam.tap(lane, bootstrap)
            else:
                result["lanes"].append(dict(window, lane=lane, samples=samples))
                centers.append(window["center"])
                cam.tap(lane, window["center"])
        if all(center is not None for center in centers):
            result["final_verification"] = _verify_centers(cam, centers, dwell)
            result["passed"] = (result["final_verification"]["passed"]
                                and all(lane["span_taps"] >= min_span for lane in result["lanes"]))
        else:
            result["final_verification"] = {"passed": False, "error": "Missing lane eye window"}
        return result
    finally:
        cam.lvds_select(0)
