"""Sensor configuration, versioned telemetry decoding and measured-rate analysis.

No board is opened on import. Part2Sensors accepts an existing SensorBoard or
Part1Camera instance, so image and sensor transfers share one USB connection.
"""
from dataclasses import dataclass
import statistics
import struct
import time

CLOCK_HZ = 100_800_000
PERIODS = (24_192_000, 8_064_000, 1_344_000, 2_016_000, 458_182, 252_000)
NAMES = ("temperature", "humidity", "pressure", "capacitance", "magnetometer", "accelerometer")
LENGTHS = (2, 4, 3, 4, 6, 6)
BUS_ADDRESS = ((0, 0x48), (0, 0x5F), (0, 0x5C), (1, 0x48), (1, 0x1E), (1, 0x19))
MAGIC = 0xEC420100


@dataclass(frozen=True)
class SensorRecord:
    sensor: int
    sequence: int
    ticks: int
    lateness: int
    status: int
    acks: int
    flags: int
    payload: bytes

    @property
    def failed(self):
        return bool(self.flags & 3)

    @property
    def fresh(self):
        return bool(self.flags & 4) and not self.failed

    def as_dict(self, calibration=None):
        return {"sensor": self.sensor, "name": NAMES[self.sensor], "sequence": self.sequence,
                "ticks": self.ticks, "lateness_ticks": self.lateness,
                "status": self.status, "acks": self.acks, "flags": self.flags,
                "failed": self.failed, "fresh": self.fresh, "payload_hex": self.payload.hex(),
                "values": convert(self, calibration)}


def decode_records(raw):
    if len(raw) % 32:
        raise ValueError("Telemetry transfer is not a whole number of 32-byte records")
    result = []
    for magic, header, seq, lo, hi, p0, p1, late in struct.iter_unpack("<8I", raw):
        if magic != MAGIC:
            raise ValueError(f"Unsupported telemetry magic/version/kind: {magic:08x}")
        sid, length = header >> 24, (header >> 20) & 15
        ack, status, flags = (header >> 16) & 15, (header >> 8) & 255, header & 255
        if sid >= 6 or flags & 0xC0:
            raise ValueError("Invalid sensor ID or reserved flags")
        failed = bool(flags & 3)
        if bool(ack) != bool(flags & 2) or (flags & 0x20 and not failed):
            raise ValueError("Inconsistent ACK/error flags")
        if length != (0 if failed else LENGTHS[sid]) or (failed and flags & 4):
            raise ValueError("Invalid payload length or freshness on a failed read")
        packed = struct.pack(">II", p0, p1)
        if any(packed[length:]):
            raise ValueError("Nonzero unused payload bytes")
        result.append(SensorRecord(sid, seq, (hi << 32) | lo, late, status, ack, flags, packed[:length]))
    return result


def signed(raw, order="little"):
    return int.from_bytes(raw, order, signed=True)


def hts_calibration(raw):
    if len(raw) != 16:
        raise ValueError("HTS221 calibration requires registers 0x30..0x3F")
    cal = {"raw_hex": bytes(raw).hex(), "h0": raw[0] / 2, "h1": raw[1] / 2,
           "h0_out": signed(raw[6:8]), "h1_out": signed(raw[10:12]),
           "t0": (raw[2] | ((raw[5] & 3) << 8)) / 8,
           "t1": (raw[3] | (((raw[5] >> 2) & 3) << 8)) / 8,
           "t0_out": signed(raw[12:14]), "t1_out": signed(raw[14:16])}
    if cal["h0_out"] == cal["h1_out"] or cal["t0_out"] == cal["t1_out"]:
        raise ValueError("Degenerate HTS221 calibration; check board identity and reads")
    return cal


def convert(rec, calibration=None):
    if rec.failed:
        return None
    p, sid = rec.payload, rec.sensor
    if sid == 0:
        return {"temperature_c": signed(p, "big") / 128}
    if sid == 1:
        h, t = signed(p[:2]), signed(p[2:])
        values = {"humidity_raw": h, "temperature_raw": t}
        if calibration:
            c = calibration
            values["humidity_percent"] = c["h0"] + (h-c["h0_out"])*(c["h1"]-c["h0"])/(c["h1_out"]-c["h0_out"])
            values["temperature_c"] = c["t0"] + (t-c["t0_out"])*(c["t1"]-c["t0"])/(c["t1_out"]-c["t0_out"])
        return values
    if sid == 2:
        return {"pressure_hpa": signed(p) / 4096}
    if sid == 3:
        return {"channel1_raw12": int.from_bytes(p[:2], "big") >> 4,
                "channel2_raw12": int.from_bytes(p[2:], "big") >> 4,
                "capdac1_changed": not bool(rec.status & 0x10),
                "capdac2_changed": not bool(rec.status & 0x40)}
    if sid == 4:
        x, z, y = (signed(p[i:i+2], "big") for i in (0, 2, 4))
        return {"x_raw": x, "y_raw": y, "z_raw": z,
                "x_ut": x*100/1100, "y_ut": y*100/1100, "z_ut": z*100/980}
    return dict(zip(("x_g", "y_g", "z_g"), ((signed(p[i:i+2]) >> 4)/1000 for i in (0, 2, 4))))


def summarize(records, periods=PERIODS, clock_hz=CLOCK_HZ):
    """Actual record intervals, without replacing missing data by ideal samples."""
    if len(periods) != 6 or any(p <= 0 for p in periods) or clock_hz <= 0:
        raise ValueError("Six positive periods and a positive clock are required")
    output = {}
    for sid, name in enumerate(NAMES):
        rows = [r for r in records if r.sensor == sid]
        gaps, bad_order = 0, False
        for a, b in zip(rows, rows[1:]):
            delta = (b.sequence-a.sequence) & 0xFFFFFFFF
            if delta == 0 or delta >= 0x80000000 or b.ticks <= a.ticks:
                bad_order = True
            else:
                gaps += delta-1
        good = [r for r in rows if not r.failed]
        fresh = [r for r in good if r.fresh]
        intervals = [(b.ticks-a.ticks)/clock_hz for a, b in zip(good, good[1:])]
        span = (good[-1].ticks-good[0].ticks)/clock_hz if len(good)>1 else 0
        hz = (len(good)-1)/span if span>0 and not bad_order else None
        fresh_span = (fresh[-1].ticks-fresh[0].ticks)/clock_hz if len(fresh)>1 else 0
        fresh_hz = (len(fresh)-1)/fresh_span if fresh_span>0 and not bad_order else None
        target = clock_hz/periods[sid]
        clean = len(rows)==len(good) and not gaps and not bad_order
        read_pass = bool(span>=30 and hz is not None and abs(hz/target-1)<=0.005 and clean)
        fresh_pass = bool(fresh_span>=30 and fresh_hz is not None and abs(fresh_hz/target-1)<=0.005 and clean)
        output[name] = {"records": len(rows), "successful_reads": len(good),
                        "fresh_reads": len(fresh), "errors": len(rows)-len(good),
                        "sequence_gaps": gaps, "bad_order": bad_order, "span_seconds": span,
                        "read_hz": hz, "fresh_hz": fresh_hz, "fresh_span_seconds": fresh_span,
                        "target_hz": target, "rate_error_percent": (100*(hz/target-1)) if hz is not None else None,
                        "interval_mean_ms": statistics.mean(intervals)*1000 if intervals else None,
                        "interval_stdev_ms": statistics.pstdev(intervals)*1000 if intervals else None,
                        "interval_min_ms": min(intervals)*1000 if intervals else None,
                        "interval_max_ms": max(intervals)*1000 if intervals else None,
                        "stale_reads": len(good)-len(fresh), "overrun_records": sum(bool(r.flags & 8) for r in rows),
                        "max_lateness_us": max((r.lateness for r in rows), default=0)*1e6/clock_hz,
                        "read_rate_check_pass": read_pass, "fresh_rate_check_pass": fresh_pass,
                        "rate_check_pass": read_pass and fresh_pass}
    return output


class Part2Sensors:
    def __init__(self, board):
        self.board = board
        self.calibration = None
        self.configuration = {}
        self.periods = list(PERIODS)
        if self.status()["version"] != 0x21:
            raise RuntimeError("This bitstream lacks the Part 2 sensor interface (WO31 version 0x21)")

    def status(self):
        s, missed, errors, underflows, records = self.board.wire_outs(0x31, 0x32, 0x33, 0x34, 0x36)
        return {"version": s>>24, "active": bool(s & (1<<23)), "enabled": (s>>17)&63,
                "fault": bool(s & (1<<16)), "words": s&0xFFFF, "missed_deadlines": missed,
                "i2c_errors": errors, "underflows": underflows, "records": records}

    def read(self, max_records=256):
        if type(max_records) is not int or max_records<1:
            raise ValueError("max_records must be a positive integer")
        n = min(self.status()["words"]//8, max_records)
        if not n:
            return [], b""
        raw = bytearray(32*n)
        got = self.board.dev.ReadFromPipeOut(0xA3, raw)
        if got != len(raw):
            raise IOError(f"Short telemetry transfer: {got}/{len(raw)}; end this acquisition session")
        return decode_records(raw), bytes(raw)

    def stop(self, timeout=1):
        self.board.wire_in(0x08, 0)
        deadline = time.monotonic()+timeout
        rows, raw = [], bytearray()
        while True:
            new, chunk = self.read()
            rows.extend(new);raw.extend(chunk)
            s = self.status()
            if not s["active"] and not s["words"]:
                return rows, bytes(raw)
            if time.monotonic()>deadline:
                raise TimeoutError("Sensor stop/drain did not complete")
            time.sleep(0.001)

    def period(self, sid, ticks):
        if type(sid) is not int or not 0<=sid<6 or type(ticks) is not int or not (ticks==0 or 16<=ticks<2**31):
            raise ValueError("Sensor ID 0..5; period 0 (default) or 16..0x7fffffff ticks")
        s = self.status()
        if s["active"] or s["enabled"] or self.board.status()["busy"]:
            raise RuntimeError("Stop sensor and manual transactions before changing periods")
        self.board.wire_in(0x0A, ticks, update=False)
        self.board.wire_in(0x09, sid)
        self.board.trigger(2)
        actual = self.board.wire_out(0x35)
        expected = ticks or PERIODS[sid]
        if actual != expected or self.status()["fault"]:
            raise RuntimeError(f"Period update rejected: sensor={sid}, actual={actual}, expected={expected}")
        self.periods[sid] = actual
        return actual

    def start(self, mask=63):
        if type(mask) is not int or not 1<=mask<=63:
            raise ValueError("Sensor mask must be 1..63")
        s = self.status()
        if s["fault"] or s["words"] or s["active"] or s["enabled"]:
            raise RuntimeError("Start requires stopped, drained telemetry with no sticky fault")
        self.board.wire_in(0x08, 1|(mask<<8))

    def _read(self, sid, reg, length=1):
        bus, addr = BUS_ADDRESS[sid]
        raw, info = self.board.i2c_read(addr, reg, length, bus=bus)
        if info["error"] or info["acks"] or len(raw)!=length:
            raise IOError(f"Sensor {sid} register {reg:02x} read failed: {info}")
        return bytes(raw)

    def _write_checked(self, sid, reg, value, mask=255):
        bus, addr = BUS_ADDRESS[sid]
        info = self.board.i2c_write(addr, reg, value, bus=bus)
        if info["error"] or info["acks"]:
            raise IOError(f"Sensor {sid} register {reg:02x} write failed: {info}")
        actual = self._read(sid, reg)[0]
        if actual & mask != value & mask:
            raise IOError(f"Sensor {sid} register {reg:02x}: readback {actual:02x}, wanted {value:02x}")
        self.configuration[f"{sid}:{reg:02x}"] = actual

    def configure(self):
        s = self.status()
        if s["enabled"] or s["active"]:
            raise RuntimeError("Stop automatic acquisition before configuring sensors")
        for sid, reg, expected, mask in ((0,0x0B,0xCB,0xF8),(1,0x0F,0xBC,255),(2,0x0F,0xB1,255)):
            actual = self._read(sid, reg)[0]
            if actual & mask != expected & mask:
                raise IOError(f"Unexpected identity on sensor {sid}: {actual:02x}")
            self.configuration[f"id{sid}"] = actual
        if self._read(4,0x0A,3) != b"H43":
            raise IOError("LSM303 magnetometer identity mismatch")
        # AD7156 chip ID has no documented fixed expected value; retain it.
        self.configuration["ad7156_chip_id"] = self._read(3,0x17)[0]
        self.configuration["ad7156_serial"] = self._read(3,0x13,4).hex()
        cal = b"".join(self._read(1,0xB0+i,4) for i in range(0,16,4))
        self.calibration = hts_calibration(cal)
        for args in ((0,0x03,0x80),(1,0x20,0x87),(2,0x11,0x10),(2,0x10,0x52),
                     (3,0x10,0x40),(3,0x0F,0x19),(4,0x00,0x1C),(4,0x01,0x20),(4,0x02,0x00),
                     (5,0x23,0x88),(5,0x20,0x77)):
            self._write_checked(*args)
        for sid in range(6):
            self.period(sid,0)
        time.sleep(0.25)  # allow the slowest normal conversion before scheduling
        return {"registers": dict(self.configuration), "hts221_calibration": self.calibration,
                "clock_hz": CLOCK_HZ, "period_ticks": list(self.periods)}
