#!/usr/bin/env python3
"""Part 2 sensor, frame-timeline, and optional tracking acquisition."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import sys
import time

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT/"python"))
if (ROOT/".pythondeps").is_dir():
    sys.path.insert(0, str(ROOT/".pythondeps"))
os.environ.setdefault("MPLCONFIGDIR", str(ROOT/"build/matplotlib_cache"))
from part2_frames import FrameTimeline, counter_delta16
from part2_sensors import CLOCK_HZ, NAMES, Part2Sensors, decode_records, summarize
from part2_tracking import (target_centroid, tracking_control_request, tracking_metrics,
                            associate_motor_events, latency_summary, tracking_overlay)
from part2_motor import MotorController, decode_events as decode_motor_events


def save_json(path, value):
    Path(path).write_text(json.dumps(value, indent=2, allow_nan=False)+"\n", encoding="utf8")


def acquire(args):
    track_enabled=getattr(args,"track",False)
    motor_enabled=getattr(args,"motor",False)
    roi=getattr(args,"roi",None)
    threshold=getattr(args,"threshold",2500)
    display_enabled=getattr(args,"display",False)
    cv2=None;last_preview=0.0
    if not math.isfinite(args.seconds) or not 1<=args.seconds<=120:
        raise ValueError("Duration must be 1..120 seconds; use at least 31 for rate acceptance")
    if not 1<=args.batch<=32:
        raise ValueError("Video batch must be 1..32")
    if not math.isfinite(args.exposure_ms) or args.exposure_ms<=0:
        raise ValueError("Exposure must be finite and positive")
    if track_enabled and (not args.video or roi is None):
        raise ValueError("Tracking requires --video and --roi x0 y0 x1 y1")
    if motor_enabled and not track_enabled:
        raise ValueError("Motor output requires --track")
    if track_enabled and not 0<=threshold<=4095:
        raise ValueError("12-bit LVDS tracking threshold must be in 0..4095")
    if display_enabled and not track_enabled:
        raise ValueError("--display requires --track")
    if display_enabled:
        try:import cv2
        except ImportError as exc:raise RuntimeError("Live preview requires optional opencv-python; install it with python -m pip install opencv-python") from exc
    if track_enabled and args.batch != 1:
        print("Tracking uses one-frame reads to minimize control latency.", flush=True)
        args.batch=1
    out = Path(args.out);out.mkdir(parents=True, exist_ok=False)
    report = {"started_utc": datetime.now(timezone.utc).isoformat(), "arguments": vars(args),
              "hardware_evidence": False, "completed": False, "part2_acceptance_complete": False,
              "frame_markers_implemented": False, "clock_hz": CLOCK_HZ}
    save_json(out/"run.json", report)
    board = sensors = timeline = None
    motor = None
    event_binary = event_json = None
    motor_binary = motor_json = track_json = None
    tracking_rows = []
    rows = [];frames = 0;gaps = 0
    started = None
    try:
        if args.video:
            from part1_camera import Part1Camera
            board = Part1Camera(args.bitfile, clock40=args.clock==40)
            report["camera_identity"] = board.identity()
            if board.lvds:
                if not args.calibration:
                    raise ValueError("LVDS requires --calibration from a verified eye scan of this bitstream")
                board.load_calibration(args.calibration)
            board.exposure(args.exposure_ms)
        else:
            from sensor_board import SensorBoard
            board = SensorBoard(args.bitfile)
        sensors = Part2Sensors(board)
        report["identity"] = {"serial": board.serial, "model": board.model,
                              "bitfile_sha256": hashlib.sha256(Path(args.bitfile).read_bytes()).hexdigest()}
        report["sensor_configuration"] = sensors.configure()
        if args.temperature_100hz:
            sensors.period(0, CLOCK_HZ//100)
        report["period_ticks"] = list(sensors.periods)
        if args.video:
            timeline = FrameTimeline(board)
            event_binary = (out/"frame_events.bin").open("wb")
            event_json = (out/"frame_events.jsonl").open("w", encoding="utf8")
            def retain_events(events, chunk):
                event_binary.write(chunk)
                for event in events:
                    event_json.write(json.dumps(event)+"\n")
            report["frame_markers_implemented"] = True
            if motor_enabled:
                motor=MotorController(board)
                if not motor.status()["mapped"]:
                    raise RuntimeError("This bitstream has no confirmed motor pin mapping; tracking-only mode remains available")
                report["motor_output_enabled"] = True
                motor_binary=(out/"motor_events.bin").open("wb")
                motor_json=(out/"motor_events.jsonl").open("w",encoding="utf8")
            if track_enabled:
                track_json=(out/"tracking.jsonl").open("w",encoding="utf8")
                report["tracking"]={"roi":list(roi),"threshold":threshold,
                    "motor_enabled":bool(motor_enabled),"control_semantics":"proportional image-error request; physical gains require calibration"}
            board.start(streaming=True)
            _, warmup = board.stream(args.batch)
            timeline.collect(warmup, retain_events)  # retain events; exclude warmup from fps
            report["initial_ring"] = board.ring_status()
        sensors.start()
        started = time.perf_counter();last_display = started
        with (out/"sensors.bin").open("wb") as binary, (out/"sensors.jsonl").open("w", encoding="utf8") as decoded, (out/"frames.jsonl").open("w", encoding="utf8") as video:
            def retain(new, chunk):
                binary.write(chunk);rows.extend(new)
                for r in new:
                    decoded.write(json.dumps(r.as_dict(sensors.calibration), allow_nan=False)+"\n")
            while time.perf_counter()-started < args.seconds:
                if args.video:
                    raw_frames, meta = board.stream(args.batch)
                    meta = timeline.collect(meta, retain_events)
                    frames += len(meta);gaps += sum(m["gap_before"] for m in meta)
                    for frame_index,m in enumerate(meta):
                        if track_enabled:
                            frame=board.unpack_frame(raw_frames[frame_index],board.rows)
                            target=target_centroid(frame,roi,threshold,
                                                  min_contrast=args.min_contrast)
                            if display_enabled and time.perf_counter()-last_preview>=1/15:
                                preview=tracking_overlay(frame,target)
                                if target["valid"]:
                                    label=f"seq {m['sequence']} x={target['x']:.1f} err={target['x']-(frame.shape[1]-1)/2:+.1f}px"
                                    cv2.circle(preview,(round(target["x"]),round(target["y"])),5,(255,0,255),1)
                                else:label=f"seq {m['sequence']} target invalid: {target['reason']}"
                                cv2.putText(preview,label,(8,24),cv2.FONT_HERSHEY_SIMPLEX,.55,(255,255,255),1,cv2.LINE_AA)
                                cv2.imshow("Part 2 target tracking",cv2.cvtColor(preview,cv2.COLOR_RGB2BGR))
                                if cv2.waitKey(1)&0xff==ord('q'):raise KeyboardInterrupt("tracking preview stopped by user")
                                last_preview=time.perf_counter()
                            row=dict(m,target=target,valid=target["valid"])
                            if target["valid"]:
                                request=tracking_control_request(target["x"],frame.shape[1],
                                    args.deadband,clock_hz=CLOCK_HZ,
                                    direction_sign=args.direction_sign)
                                row["error_px"]=request["error_px"]
                                row["motor_request"]={k:v for k,v in request.items() if k!="error_px"}
                                if motor is not None:
                                    if request["run"]:
                                        motor.command(request["direction"],request["duty_permille"],
                                                      capture_id=m["capture_id"],continuous=True)
                                    else:
                                        motor.safe_off()
                            else:
                                row["reason"]=target["reason"]
                                row["error_px"]=None
                                row["motor_request"]={"run":False,"reason":"target_invalid"}
                                if motor is not None:motor.safe_off()
                            tracking_rows.append(row)
                            track_json.write(json.dumps(row,allow_nan=False)+"\n")
                        video.write(json.dumps(m)+"\n")
                    if motor is not None:
                        applied,chunk=motor.read_events()
                        motor_binary.write(chunk)
                        for event in applied:
                            motor_json.write(json.dumps(event.__dict__)+"\n")
                retain(*sensors.read())
                now = time.perf_counter()
                if now-last_display>=1:
                    stats = summarize(rows, sensors.periods)
                    last = {r.sensor:r for r in rows}
                    print(f"{now-started:.1f} s | delivered video {frames/(now-started):.1f} fps", flush=True)
                    for sid, name in enumerate(NAMES):
                        hz = stats[name]["read_hz"]
                        value = last[sid].as_dict(sensors.calibration)["values"] if sid in last else None
                        print(f"  {name:14} {hz if hz is not None else 0:8.3f} reads/s | {value}", flush=True)
                    last_display=now;binary.flush();decoded.flush();video.flush()
                if not args.video:
                    time.sleep(0.002)
            elapsed=time.perf_counter()-started
            if args.video:
                report["final_ring"] = board.ring_status()
                report["camera_ring_drop_counter_delta"] = counter_delta16(
                    report["initial_ring"]["frames_dropped"],report["final_ring"]["frames_dropped"])
            retain(*sensors.stop())
            if timeline is not None:
                retain_events(*timeline.read())
                report["frame_timeline"] = {"valid_at_final_check": True,
                    "boundary_events": len(timeline.boundaries),
                    "delivery_events": len(timeline.deliveries),
                    "timestamp_semantics": "capture EOF, synchronized common okClk counter; not exposure time",
                    "recording_window": "first capture boundary through final pre-shutdown drain"}
            if track_enabled:
                report["tracking_metrics"]=tracking_metrics(tracking_rows)
        stats=summarize(rows,sensors.periods)
        status=sensors.status()
        report.update(completed=True, hardware_evidence=bool(rows or frames), duration_seconds=elapsed,
                      sensor_statistics=stats, final_sensor_status=status, delivered_frames=frames,
                      delivered_fps=frames/elapsed if args.video else None, delivered_sequence_gaps=gaps)
        sensor_pass=all(s["rate_check_pass"] for s in stats.values()) and not status["fault"]
        normal_video=bool(args.video and board.lvds and args.clock==40 and frames/elapsed>=350 and elapsed>=30)
        report["sensor_rate_check_pass"]=sensor_pass
        report["concurrent_rate_check_pass"]=sensor_pass and normal_video and not args.temperature_100hz
        report["remaining_acceptance"]="Target frame-timestamp CDC/timing validation, measured bus electrical compliance, physical motor mapping/response, and all optical/tracking characterization remain required."
        print(json.dumps({k:report[k] for k in ("sensor_rate_check_pass","concurrent_rate_check_pass","delivered_fps","delivered_sequence_gaps","camera_ring_drop_counter_delta","final_sensor_status") if k in report},indent=2))
    except BaseException as exc:
        report["error"]=repr(exc)
        report["hardware_evidence"]=bool(rows or frames)
        raise
    finally:
        if board is not None:
            try:
                if motor is not None:motor.safe_off()
                board.wire_in(0x08,0)
            except Exception as exc:
                report["sensor_cleanup_error"]=repr(exc)
            try:
                if args.video:
                    board.shutdown()
                else:
                    board.close()
            except Exception as exc:
                report["board_cleanup_error"]=repr(exc)
                try:
                    board.close()
                except Exception as close_exc:
                    report["board_close_error"]=repr(close_exc)
        for handle in (event_binary, event_json, motor_binary, motor_json, track_json):
            if handle is not None:
                handle.close()
        if display_enabled and cv2 is not None:
            cv2.destroyAllWindows()
        save_json(out/"run.json",report)


def analyze(args):
    directory=Path(args.run)
    run=json.loads((directory/"run.json").read_text(encoding="utf8"))
    rows=decode_records((directory/"sensors.bin").read_bytes())
    stats=summarize(rows,run["period_ticks"],run["clock_hz"])
    save_json(directory/"sensor_analysis.json", {"hardware_evidence":run.get("hardware_evidence",False),
              "acquisition_completed":run.get("completed",False),"sensors":stats})
    selected=[r for r in rows if r.sensor==args.sensor and not r.failed]
    intervals=[(b.ticks-a.ticks)*1000/run["clock_hz"] for a,b in zip(selected,selected[1:])]
    if not intervals:
        raise ValueError("At least two successful readings are needed for an interval histogram")
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig,ax=plt.subplots(figsize=(7,4))
    ax.hist(intervals,bins=min(50,max(1,int(math.sqrt(len(intervals))))))
    ax.set(xlabel="Interval between successful reads (ms)",ylabel="Count",
           title=f"{NAMES[args.sensor]} intervals | "+("hardware acquisition" if run.get("hardware_evidence") else "synthetic / unverified input"))
    fig.tight_layout();fig.savefig(directory/f"sensor_{args.sensor}_intervals.png",dpi=160);plt.close(fig)
    print(json.dumps(stats,indent=2))


def analyze_tracking(args):
    directory=Path(args.run)
    run=json.loads((directory/"run.json").read_text(encoding="utf8"))
    rows=[json.loads(line) for line in (directory/"tracking.jsonl").read_text(encoding="utf8").splitlines() if line]
    raw=(directory/"motor_events.bin").read_bytes() if (directory/"motor_events.bin").exists() else b""
    events=decode_motor_events(raw)
    joined=associate_motor_events(rows,events)
    motor_enabled=bool(run.get("tracking",{}).get("motor_enabled",False))
    report={"hardware_evidence":bool(run.get("hardware_evidence")),
            "tracking":tracking_metrics(rows),"frame_to_applied_command":latency_summary(joined,motor_enabled),
            "event_semantics":"capture EOF to FPGA command-acceptance/core-start edge; excludes exposure-to-EOF and camera-motion delay"}
    save_json(directory/"tracking_analysis.json",report)
    with (directory/"tracking_associated.jsonl").open("w",encoding="utf8") as f:
        for row in joined:f.write(json.dumps(row,allow_nan=False)+"\n")
    print(json.dumps(report,indent=2))


def main(argv=None):
    p=argparse.ArgumentParser(description=__doc__)
    sub=p.add_subparsers(dest="command",required=True)
    q=sub.add_parser("acquire",help="configure/read sensors; optionally interleave camera streaming")
    q.add_argument("--bitfile",required=True);q.add_argument("--out",required=True)
    q.add_argument("--seconds",type=float,default=31);q.add_argument("--video",action="store_true")
    q.add_argument("--clock",type=int,choices=(25,40),default=40)
    q.add_argument("--calibration");q.add_argument("--batch",type=int,default=8)
    q.add_argument("--exposure-ms",type=float,default=1)
    q.add_argument("--temperature-100hz",action="store_true")
    q.add_argument("--track",action="store_true",help="decode each frame and track a bright target in an ROI")
    q.add_argument("--roi",nargs=4,type=int,metavar=("X0","Y0","X1","Y1"))
    q.add_argument("--threshold",type=float,default=400,
                   help="absolute 12-bit brightness floor; tune from a recorded frame")
    q.add_argument("--min-contrast",type=float,default=180,
                   help="peak minus ROI background 95th percentile, in DN")
    q.add_argument("--deadband",type=float,default=8)
    q.add_argument("--direction-sign",type=int,choices=(-1,1),default=1,
                   help="image-error to motor-direction sign; calibrate on the rig")
    q.add_argument("--motor",action="store_true",help="enable bounded motor requests; requires WO38 mapping capability")
    q.add_argument("--display",action="store_true",help="show a throttled 15 Hz target/centerline preview (optional opencv-python)")
    q=sub.add_parser("analyze",help="recompute rates and plot an interval histogram from saved raw telemetry")
    q.add_argument("run");q.add_argument("--sensor",type=int,choices=range(6),default=5)
    q=sub.add_parser("analyze-tracking",help="join capture IDs to applied-command events and summarize image error/latency")
    q.add_argument("run")
    args=p.parse_args(argv)
    if args.command=="acquire":acquire(args)
    elif args.command=="analyze":analyze(args)
    else:analyze_tracking(args)


if __name__=="__main__":
    main()
