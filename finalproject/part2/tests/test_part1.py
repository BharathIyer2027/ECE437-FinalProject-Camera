"""Offline protocol/statistics checks; no FrontPanel SDK or board required."""
import json
from pathlib import Path
import struct
import sys
import unittest
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import part1  # installs project-local import/dependency paths
import numpy as np
from cmv300 import CMV300
from part1_camera import Part1Camera,eye_window
from part1_analysis import pair_stats,qe_estimate,linear_fit


class OfflineTests(unittest.TestCase):
    def test_full_frame_packed_lane_order(self):
        rows,cols=np.indices((488,648))
        expected=((17*rows+13*cols)%4096).astype(np.uint16)
        g=np.stack((expected[0::2,:324],expected[0::2,324:],expected[1::2,:324],expected[1::2,324:]),axis=-1).ravel()
        raw=np.zeros(475136,dtype=np.uint8)
        even,odd=g[0::2],g[1::2]
        triples=np.column_stack((even&255,(even>>8)|((odd&15)<<4),odd>>4)).astype(np.uint8).ravel()
        raw[:len(triples)]=triples
        cam=CMV300(open_now=False);cam._lvds=True
        decoded=cam.unpack_frame(raw,488)
        np.testing.assert_array_equal(decoded,expected)
        self.assertEqual(cam.frame_blocks(488),464)
        self.assertEqual(len(raw)-len(triples),800)

    def test_parallel_unpack_does_not_deinterleave(self):
        flat=np.arange(1296,dtype=np.uint16)%1024
        cam=CMV300(open_now=False);cam._lvds=False
        np.testing.assert_array_equal(cam._frame_from_flat(np,flat,2),flat.reshape(2,648))

    def test_unsigned_subtraction_and_spatial_noise(self):
        a=np.zeros((100,100),dtype=np.uint16)
        b=np.tile(np.arange(100,dtype=np.uint16),(100,1))
        stats=pair_stats(a,b)
        self.assertAlmostEqual(stats["mean_dn"],24.75)
        self.assertAlmostEqual(stats["temporal_noise_dn"],np.std(b.astype(float),ddof=1)/np.sqrt(2))
        self.assertAlmostEqual(stats["spatial_spread_dn"],np.std(b.astype(float)/2,ddof=1))

    def test_eye_interval_not_circular_and_span_not_sample_count(self):
        result=eye_window([True]*3+[False]*10+[True]*7+[False]*12)
        self.assertEqual((result["first"],result["last"],result["center"]),(13,19,16))
        self.assertEqual(result["span_ps"],6*78.125)
        self.assertIsNone(eye_window([False]*32))
        result=eye_window([True]*32)
        self.assertTrue(result["scan_limited_left"] and result["scan_limited_right"])

    def camera_with_metadata(self,records,short=False):
        payload=b"".join(struct.pack("<4I",*r) for r in records)
        class Device:
            def ReadFromPipeOut(self,ep,buf):
                if ep!=0xA2:raise AssertionError("wrong endpoint")
                buf[:]=payload
                return len(payload)-4 if short else len(payload)
        cam=Part1Camera.__new__(Part1Camera);cam.dev=Device();cam.rows=488;cam.last_sequence=None
        cam.wire_out=lambda ep:4*len(records);cam.guard=lambda:None
        return cam

    def test_metadata_32bit_sequences_and_gaps(self):
        cam=self.camera_with_metadata([(0xC3010001,255,316224,464),(0xC3010001,513,316224,464)])
        records=cam.metadata(2)
        self.assertEqual(records[1]["gap_before"],257)
        self.assertEqual(records[1]["sequence"],513)

    def test_metadata_duplicate_rejected(self):
        cam=self.camera_with_metadata([(0xC3010001,5,316224,464)]*2)
        with self.assertRaisesRegex(RuntimeError,"out-of-order"):cam.metadata(2)

    def test_metadata_bad_magic_geometry_and_short_read(self):
        for record in ((0,1,316224,464),(0xC3010001,1,123,464),(0xC3010001,1,316224,463)):
            with self.assertRaises(RuntimeError):self.camera_with_metadata([record]).metadata(1)
        with self.assertRaisesRegex(RuntimeError,"Short"):self.camera_with_metadata([(0xC3010001,1,316224,464)],True).metadata(1)

    def test_metadata_rollover(self):
        cam=self.camera_with_metadata([(0xC3010001,0xFFFFFFFF,316224,464),(0xC3010001,0,316224,464)])
        self.assertEqual(cam.metadata(2)[1]["gap_before"],0)

    def test_manual_read_waits_for_new_metadata_before_image(self):
        cam=Part1Camera.__new__(Part1Camera);cam.rows=488;cam._lvds=True
        events=[];cam.guard=lambda:None;cam.wire_out=lambda ep:1<<5
        cam.cam_trigger=lambda bit:events.append(("trigger",bit))
        def metadata(n):
            events.append(("metadata",n))
            return [dict(sequence=300,gap_before=0,pixels=316224,blocks=464)]
        def read(ep,n):
            events.append(("image",ep));return bytearray(n)
        cam.metadata=metadata;cam.read_btpipe=read
        pixels,info=cam.frame()
        self.assertEqual(events,[("trigger",6),("metadata",1),("image",0xA1),("trigger",7)])
        self.assertEqual(pixels.shape,(488,648));self.assertEqual(info["sequence"],300)

    def test_clock40_preserved_in_reused_start(self):
        cam=CMV300(open_now=False);cam._lvds=True;cam.clk_in_hz=40e6
        writes=[]
        for name in ("wait_ddr3","power_up","configure","lvds_scan","lvds_wait_lock","spi_write16"):
            setattr(cam,name,lambda *a,**kw:None)
        cam.wire_in=lambda *a:writes.append(a)
        with patch("cmv300.time.sleep"):
            cam.acq_start(clk40=True,free_run=True)
        self.assertTrue(writes[-1][1]&4)

    def test_linear_fit_known_units(self):
        fit=linear_fit(np.arange(10),3*np.arange(10)+7)
        self.assertAlmostEqual(fit["slope"],3);self.assertAlmostEqual(fit["intercept"],7)
        self.assertAlmostEqual(fit["r_squared"],1)
        with self.assertRaises(ValueError):linear_fit([1,1,1],[2,3,4])

    def test_qe_scales_with_exposure_lux_and_gain(self):
        optics=dict(lux=100,reflectance=.9,transmission=.8,f_number=2.8,efficacy_lm_w=300,wavelength_nm=550,pixel_um=7.4)
        q=qe_estimate(500,4,.01,optics)
        self.assertGreater(q["qe"],0)
        self.assertAlmostEqual(qe_estimate(500,8,.01,optics)["qe"],2*q["qe"])
        self.assertAlmostEqual(qe_estimate(500,4,.02,optics)["qe"],q["qe"]/2)
        with self.assertRaises(ValueError):qe_estimate(500,4,.01,{**optics,"lux":0})


if __name__=="__main__":unittest.main(verbosity=2)
