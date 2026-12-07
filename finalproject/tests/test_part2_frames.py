"""Synthetic timeline fixtures: no hardware measurements."""
from pathlib import Path
import struct
import sys
import unittest
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"python"))
from part2_frames import FrameTimeline, decode_events, counter_delta16


def boundary(cid, ticks, accepted=1):
    return struct.pack("<8I",0xEC420101,accepted,cid,ticks&0xffffffff,ticks>>32,0,0,0)


def delivery(cid, seq, pixels=4, blocks=1):
    return struct.pack("<8I",0xEC420102,0,cid,0,0,seq,pixels,blocks)


class Board:
    def __init__(self):
        self.dev=self;self.raw=b"";self.fault=False;self.short=False;self.post_fault=False
    def wire_out(self, address):
        assert address==0x37
        return 0x22000000 | (int(self.fault)<<16) | (len(self.raw)//4)
    def ReadFromPipeOut(self,address,buffer):
        assert address==0xA4
        buffer[:]=self.raw;self.raw=b"";self.fault=self.post_fault
        return len(buffer)-int(self.short)


class Frames(unittest.TestCase):
    def test_ring_drop_counter_wrap(self):
        self.assertEqual(counter_delta16(65534,2),4)
        with self.assertRaises(ValueError):counter_delta16(-1,0)
    def test_interleaving_and_explicit_sequence_gaps(self):
        b=Board();t=FrameTimeline(b)
        b.raw=delivery(2,500)+boundary(0,2**32-3)+boundary(1,2**32+1)
        t.read()
        meta=[dict(sequence=500,pixels=4,blocks=1,gap_before=3)]
        self.assertIsNone(t.associate(meta))
        b.raw=boundary(2,2**32+100);t.read()
        self.assertEqual(t.associate(meta)[0]["capture_eof_ticks"],2**32+100)
        self.assertEqual(t.associate(meta)[0]["capture_id"],2)

    def test_fault_before_or_during_read(self):
        for post in (False,True):
            b=Board();t=FrameTimeline(b);b.raw=boundary(0,5)
            b.fault=not post;b.post_fault=post
            with self.assertRaisesRegex(RuntimeError,"invalid"):t.read()
            self.assertFalse(t.boundaries)

    def test_decode_invalid_short_and_reserved(self):
        for raw in (b"abc",bytes(32),boundary(0,1,2),delivery(0,0,blocks=0)):
            with self.assertRaises(ValueError):decode_events(raw)
        b=Board();t=FrameTimeline(b);b.raw=boundary(0,1);b.short=True
        with self.assertRaises(IOError):t.read()

    def test_loss_duplicate_reset_and_rejected_boundary(self):
        for raw in (boundary(2,30),boundary(0,30),boundary(1,10),boundary(1,30,0)):
            t=FrameTimeline(Board());t.ingest(decode_events(boundary(0,20)))
            with self.assertRaises(RuntimeError):t.ingest(decode_events(raw))

    def test_rollover_and_duplicate_delivery(self):
        t=FrameTimeline(Board())
        t.last_boundary=0xfffffffe
        t.ingest(decode_events(boundary(0xffffffff,10)+boundary(0,20)+delivery(0xffffffff,0xffffffff)+delivery(0,0)))
        with self.assertRaises(RuntimeError):t.ingest(decode_events(delivery(0,0)))

    def test_geometry_mismatch_and_missing_mapping(self):
        t=FrameTimeline(Board());t.ingest(decode_events(boundary(0,10)+delivery(0,3)))
        with self.assertRaises(RuntimeError):t.associate([dict(sequence=3,pixels=8,blocks=1)])
        with self.assertRaises(TimeoutError):t.collect([dict(sequence=4,pixels=4,blocks=1)],lambda *args:None,timeout=0)

    def test_capability_required(self):
        b=Board();b.wire_out=lambda address:0
        with self.assertRaisesRegex(RuntimeError,"capability"):FrameTimeline(b)


if __name__=="__main__":unittest.main()
