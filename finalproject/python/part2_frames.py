"""Capture EOF events and explicit ring sequence associations (Pipe A4).

These are FPGA capture boundaries, never optical exposure timestamps.
"""
import struct
import time


def counter_delta16(start, end):
    """Unsigned modulo-16-bit camera-counter delta over a <=120 s run."""
    if type(start) is not int or type(end) is not int or not 0<=start<2**16 or not 0<=end<2**16:
        raise ValueError("camera ring counters must be unsigned 16-bit values")
    return (end-start)&0xFFFF


def decode_events(raw):
    if len(raw) % 32:
        raise ValueError("Frame events require whole 32-byte records")
    events = []
    for magic, flags, cid, lo, hi, seq, pixels, blocks in struct.iter_unpack("<8I", raw):
        if magic == 0xEC420101:
            if flags & ~1 or seq or pixels or blocks:
                raise ValueError("Invalid capture boundary record")
            events.append(dict(kind="boundary", capture_id=cid, ticks=lo | hi << 32,
                               accepted=bool(flags)))
        elif magic == 0xEC420102:
            if flags or lo or hi or pixels > 0xFFFFFF or not 0 < blocks <= 0xFFFF:
                raise ValueError("Invalid frame delivery record")
            events.append(dict(kind="delivery", capture_id=cid, sequence=seq,
                               pixels=pixels, blocks=blocks))
        else:
            raise ValueError(f"Unsupported frame event: {magic:08x}")
    return events


class FrameTimeline:
    def __init__(self, board):
        self.board = board
        self.boundaries = {}
        self.deliveries = {}
        self.last_boundary = None
        self.last_ticks = None
        self.last_delivery = None
        self.mapped_ids = set()
        self.status()

    def status(self):
        value = self.board.wire_out(0x37)
        if value >> 24 != 0x22:
            raise RuntimeError("Bitstream lacks frame timeline capability 0x22")
        if value & 0x10000:
            raise RuntimeError("Frame timeline invalid: overflow/reset/lost EOF; reconfigure FPGA")
        return value & 0xFFFF

    def ingest(self, events):
        for e in events:
            cid = e["capture_id"]
            if e["kind"] == "boundary":
                if not e["accepted"]:
                    raise RuntimeError("Capture EOF was not accepted; timeline invalid")
                if self.last_boundary is None and cid != 0:
                    raise RuntimeError("Initial capture boundary missing; start from reconfiguration")
                if self.last_boundary is not None and cid != (self.last_boundary + 1) & 0xFFFFFFFF:
                    raise RuntimeError("Missing or duplicate capture boundary")
                if self.last_ticks is not None and e["ticks"] <= self.last_ticks:
                    raise RuntimeError("Nonmonotonic capture time")
                self.last_boundary, self.last_ticks = cid, e["ticks"]
                self.boundaries[cid] = e
            else:
                seq = e["sequence"]
                if seq in self.deliveries:
                    raise RuntimeError("Duplicate delivery sequence")
                if cid in self.mapped_ids:
                    raise RuntimeError("Capture boundary mapped to more than one delivery")
                if self.last_delivery is not None:
                    delta = (seq - self.last_delivery) & 0xFFFFFFFF
                    if not 0 < delta < 0x80000000:
                        raise RuntimeError("Out-of-order delivery sequence")
                self.last_delivery = seq
                self.mapped_ids.add(cid)
                self.deliveries[seq] = e

    def read(self):
        n = self.status() // 8
        if not n:
            return [], b""
        raw = bytearray(n * 32)
        got = self.board.dev.ReadFromPipeOut(0xA4, raw)
        if got != len(raw):
            raise IOError("Short frame timeline transfer; terminate acquisition")
        events = decode_events(raw)
        self.status()  # reject a fault that arrived during this transfer
        self.ingest(events)
        return events, bytes(raw)

    def associate(self, metadata):
        """Return None until both independent streams have arrived. Never zip."""
        result = []
        for m in metadata:
            d = self.deliveries.get(m["sequence"])
            if d is None or d["capture_id"] not in self.boundaries:
                return None
            if d["pixels"] != m["pixels"] or d["blocks"] != m["blocks"]:
                raise RuntimeError("A2 geometry disagrees with frame timeline")
            b = self.boundaries[d["capture_id"]]
            result.append(dict(m, capture_id=d["capture_id"], capture_eof_ticks=b["ticks"],
                               timestamp_semantics="capture EOF; synchronized common counter"))
        self.status()
        return result

    def collect(self, metadata, retain, timeout=1.0):
        deadline = time.monotonic() + timeout
        while True:
            events, raw = self.read()
            retain(events, raw)
            result = self.associate(metadata)
            if result is not None:
                return result
            if time.monotonic() >= deadline:
                raise TimeoutError("Missing explicit capture-ID/frame-sequence association")
            time.sleep(0.001)
