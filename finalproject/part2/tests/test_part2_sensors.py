"""Offline telemetry/configuration tests. Synthetic fixtures are not board evidence."""
from pathlib import Path
import struct
import sys
import json
import uuid
import shutil
from argparse import Namespace
import unittest
from unittest.mock import patch

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"python"))
from part2_sensors import (CLOCK_HZ, PERIODS, MAGIC, SensorRecord, Part2Sensors,
                           decode_records, convert, hts_calibration, summarize)
from sensor_board import SensorBoard
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import part2


def packet(sid=0, seq=0, ts=2**32+15, late=7, payload=b"\xff\x80", flags=4, status=0, ack=0):
    p=payload.ljust(8,b"\0")
    return struct.pack("<8I",MAGIC,(sid<<24)|(len(payload)<<20)|(ack<<16)|(status<<8)|flags,
                       seq,ts&0xFFFFFFFF,ts>>32,int.from_bytes(p[:4],"big"),int.from_bytes(p[4:],"big"),late)


def calibration_bytes():
    raw=bytearray(16)
    raw[0:4]=bytes((40,80,80,160))
    for pos,value in ((6,-100),(10,100),(12,300),(14,500)):
        raw[pos:pos+2]=value.to_bytes(2,"little",signed=True)
    return raw


class FakeDevice:
    def __init__(self,board):self.board=board;self.short=False;self.read_sizes=[]
    def ReadFromPipeOut(self,endpoint,buffer):
        assert endpoint==0xA3
        self.read_sizes.append(len(buffer))
        if self.short:return len(buffer)-4
        buffer[:]=self.board.raw[:len(buffer)];self.board.raw=self.board.raw[len(buffer):]
        return len(buffer)


class FakeBoard:
    def __init__(self):
        self.raw=b"";self.mask=0;self.active=False;self.fault=False;self.missed=0;self.error_count=0
        self.selected=0;self.pending=0;self.periods=list(PERIODS);self.writes=[];self.bad=None
        self.dev=FakeDevice(self);self.regs={};self.triggers=[]
        for bus,addr,reg,value in ((0,0x48,0x0B,0xCB),(0,0x5F,0x0F,0xBC),(0,0x5C,0x0F,0xB1)):
            self.regs[(bus,addr,reg)]=value
        for i,b in enumerate(b"H43"):self.regs[(1,0x1E,0x0A+i)]=b
        for i,b in enumerate(calibration_bytes()):self.regs[(0,0x5F,0x30+i)]=b
    def wire_outs(self,*ep):
        return [(0x21000000|(self.active<<23)|(self.mask<<17)|(self.fault<<16)|(len(self.raw)//4))
                if e==0x31 else self.missed if e==0x32 else self.error_count if e==0x33 else 0 for e in ep]
    def wire_in(self,ep,v,update=True):
        self.writes.append((ep,v))
        if ep==8:self.mask=(v>>8)&63 if v&1 else 0
        elif ep==9:self.selected=v&7
        elif ep==10:self.pending=v
    def wire_out(self,ep):
        assert ep==0x35
        return self.periods[self.selected]
    def trigger(self,bit):
        self.triggers.append(bit)
        if bit==2:self.periods[self.selected]=self.pending or PERIODS[self.selected]
    def status(self):return {"busy":False}
    def i2c_read(self,addr,reg,nbytes=1,bus=0):
        base=reg&127 if addr in (0x5F,0x19) else reg
        value=[self.regs.get((bus,addr,base+i),0) for i in range(nbytes)]
        return value,{"error":False,"acks":1 if self.bad==(bus,addr,base) else 0}
    def i2c_write(self,addr,reg,data,bus=0):
        self.regs[(bus,addr,reg)]=data
        return {"error":False,"acks":0}


class Records(unittest.TestCase):
    def test_transport_word_order_and_64_bit_time(self):
        r=decode_records(packet())[0]
        self.assertEqual((r.ticks,r.lateness,r.payload),(2**32+15,7,b"\xff\x80"))
        self.assertEqual(convert(r)["temperature_c"],-1)

    def test_reject_corrupt_frame_length_version_and_padding(self):
        raw=packet()
        for corrupted in (raw[:-1],b"BAD!"+raw[4:],raw[:24]+b"\1\0\0\0"+raw[28:]):
            with self.assertRaises(ValueError):decode_records(corrupted)

    def test_failure_records_do_not_become_measurements(self):
        r=decode_records(packet(payload=b"",flags=0x22,ack=1))[0]
        self.assertTrue(r.failed);self.assertFalse(r.fresh);self.assertIsNone(convert(r))
        with self.assertRaises(ValueError):decode_records(packet(payload=b"",flags=0x26,ack=1))
        with self.assertRaises(ValueError):decode_records(packet(flags=4,ack=1))

    def test_endianness_and_axis_order(self):
        mag=SensorRecord(4,0,0,0,1,0,4,struct.pack(">hhh",1100,980,-1100))
        v=convert(mag);self.assertEqual((v["x_ut"],v["y_ut"],v["z_ut"]),(100,-100,100))
        acc=SensorRecord(5,0,0,0,8,0,4,struct.pack("<hhh",16000,-16000,0))
        self.assertEqual(convert(acc),{"x_g":1,"y_g":-1,"z_g":0})
        pressure=SensorRecord(2,0,0,0,1,0,4,(4096000).to_bytes(3,"little"))
        self.assertEqual(convert(pressure)["pressure_hpa"],1000)

    def test_humidity_uses_factory_coefficients_and_signed_raw(self):
        cal=hts_calibration(calibration_bytes())
        r=SensorRecord(1,0,0,0,3,0,4,struct.pack("<hh",0,400))
        self.assertEqual(convert(r,cal)["humidity_percent"],30)
        self.assertEqual(convert(r,cal)["temperature_c"],15)
        with self.assertRaises(ValueError):hts_calibration(bytes(16))

    def test_capacitance_retains_raw_units(self):
        r=SensorRecord(3,0,0,0,0x50,0,4,b"\xab\xc0\x12\x30")
        self.assertEqual(convert(r)["channel1_raw12"],0xABC)
        self.assertEqual(convert(r)["channel2_raw12"],0x123)
        self.assertNotIn("pf",convert(r))

    def test_rates_require_thirty_seconds_and_fresh_data(self):
        rows=[SensorRecord(0,i,i*PERIODS[0],0,0,0,4,b"\0\0") for i in range(131)]
        s=summarize(rows)["temperature"]
        self.assertTrue(s["rate_check_pass"]);self.assertAlmostEqual(s["read_hz"],1/.24)
        self.assertFalse(summarize(rows[:10])["temperature"]["rate_check_pass"])
        stale=[SensorRecord(0,r.sequence,r.ticks,0,128,0,0,r.payload) for r in rows]
        s=summarize(stale)["temperature"]
        self.assertTrue(s["read_rate_check_pass"]);self.assertFalse(s["rate_check_pass"])

    def test_sequence_wrap_gaps_and_duplicates(self):
        rows=[SensorRecord(0,(0xFFFFFFFE+i)&0xFFFFFFFF,i*PERIODS[0],0,0,0,4,b"\0\0") for i in range(5)]
        self.assertFalse(summarize(rows)["temperature"]["bad_order"])
        self.assertEqual(summarize(rows[:2]+rows[3:])["temperature"]["sequence_gaps"],1)
        self.assertTrue(summarize(rows+[rows[-1]])["temperature"]["bad_order"])


class Control(unittest.TestCase):
    def test_cli_rejects_invalid_duration_before_opening_hardware(self):
        for duration in (float("nan"),float("inf"),0,121):
            with self.assertRaises(ValueError):
                part2.acquire(Namespace(seconds=duration))

    def test_cli_failure_stops_sensors_closes_board_and_retains_error(self):
        b=FakeBoard();b.serial="SIMULATED";b.model="test double";b.closed=False
        b.close=lambda:setattr(b,"closed",True)
        b.bad=(0,0x48,0x0B)
        test_parent=Path(__file__).resolve().parents[1]/"build/host_test_tmp"
        test_parent.mkdir(parents=True,exist_ok=True)
        # Windows restricted-token tests cannot enter mkdtemp's owner-only ACL.
        # Use an ordinary workspace directory, with a checked cleanup boundary.
        tmp=test_parent/uuid.uuid4().hex;tmp.mkdir()
        try:
            bit=tmp/"synthetic.bit";bit.write_bytes(b"not a hardware bitstream")
            out=tmp/"run"
            args=Namespace(seconds=1,batch=8,exposure_ms=1,out=str(out),video=False,
                           bitfile=str(bit),temperature_100hz=False)
            with patch("sensor_board.SensorBoard",return_value=b):
                with self.assertRaises(IOError):part2.acquire(args)
            saved=json.loads((out/"run.json").read_text())
            self.assertTrue(b.closed);self.assertEqual(b.writes[-1],(8,0))
            self.assertFalse(saved["completed"]);self.assertFalse(saved["hardware_evidence"])
            self.assertIn("error",saved)
        finally:
            assert tmp.resolve().parent==test_parent.resolve()
            shutil.rmtree(tmp)

    def test_camera_cleanup_still_closes_after_stop_write_fails(self):
        b=FakeBoard();b.serial="SIMULATED";b.model="test double";b.closed=False;b.lvds=False
        b.close=lambda:setattr(b,"closed",True)
        b.identity=lambda:{};b.exposure=lambda ms:None
        def failed_shutdown():raise IOError("simulated USB failure during camera stop")
        b.shutdown=failed_shutdown;b.bad=(0,0x48,0x0B)
        parent=Path(__file__).resolve().parents[1]/"build/host_test_tmp"
        parent.mkdir(parents=True,exist_ok=True);tmp=parent/uuid.uuid4().hex;tmp.mkdir()
        try:
            bit=tmp/"synthetic.bit";bit.write_bytes(b"not a hardware bitstream")
            args=Namespace(seconds=1,batch=8,exposure_ms=1,out=str(tmp/"run"),video=True,clock=25,
                           bitfile=str(bit),temperature_100hz=False)
            with patch("part1_camera.Part1Camera",return_value=b):
                with self.assertRaises(IOError):part2.acquire(args)
            self.assertTrue(b.closed)
            self.assertIn("board_cleanup_error",json.loads((tmp/"run/run.json").read_text()))
        finally:
            assert tmp.resolve().parent==parent.resolve()
            shutil.rmtree(tmp)

    def test_period_write_is_explicit_trigger_and_readback(self):
        b=FakeBoard();s=Part2Sensors(b)
        self.assertEqual(b.writes,[])
        s.period(4,123456);self.assertEqual(b.triggers,[2]);self.assertEqual(s.periods[4],123456)
        b.mask=1
        with self.assertRaises(RuntimeError):s.period(0,100)
        for sid,p in ((6,100),(0,-1),(0,2**31),(0,15)):
            with self.assertRaises(ValueError):s.period(sid,p)

    def test_only_complete_records_are_read_and_short_read_fails(self):
        b=FakeBoard();b.raw=packet()+packet(seq=1)+b"\0"*4;s=Part2Sensors(b)
        rows,raw=s.read(1);self.assertEqual(len(rows),1);self.assertEqual(len(raw),32)
        rows,raw=s.read();self.assertEqual(len(rows),1);self.assertEqual(len(b.raw),4)
        b.raw=packet();b.dev.short=True
        with self.assertRaises(IOError):s.read()

    def test_configuration_id_checks_readback_and_preserved_reserved_bits(self):
        b=FakeBoard();s=Part2Sensors(b)
        with patch("part2_sensors.time.sleep"):
            cfg=s.configure()
        self.assertEqual(b.regs[(1,0x48,0x10)],0x40) # mandatory bit 6 retained
        self.assertEqual(b.regs[(1,0x19,0x20)],0x77)
        self.assertEqual(b.regs[(1,0x1E,0x00)],0x1C)
        self.assertEqual(cfg["hts221_calibration"]["h0_out"],-100)
        self.assertEqual(b.triggers,[2]*6)

    def test_configuration_nack_is_not_accepted(self):
        b=FakeBoard();s=Part2Sensors(b);b.bad=(0,0x48,0x0B)
        with self.assertRaises(IOError):s.configure()

    def test_start_stop_and_fault_gate(self):
        b=FakeBoard();s=Part2Sensors(b);s.start();self.assertEqual(b.mask,63)
        b.raw=packet();rows,raw=s.stop();self.assertEqual(b.mask,0);self.assertEqual(len(rows),1)
        b.fault=True
        with self.assertRaises(RuntimeError):s.start()

    def test_camera_start_override_cannot_hijack_i2c(self):
        class CameraLike:
            def set_params(self,*a):pass
            def start(self):raise AssertionError("wrong camera start called")
            def trigger(self,bit):self.bit=bit
            def wait_done(self,timeout):pass
            def results(self):return (0,0xCB000000,0)
        cam=CameraLike()
        self.assertEqual(SensorBoard.run(cam),(0,0xCB000000,0));self.assertEqual(cam.bit,0)


if __name__=="__main__":unittest.main()
