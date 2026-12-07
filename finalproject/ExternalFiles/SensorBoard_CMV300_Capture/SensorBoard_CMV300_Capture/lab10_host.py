#!/usr/bin/env python3
"""Lab 10 demonstrations. Run --help; hardware results are saved under results/.

Uses the supplied python/cmv300.py API. No native SDK is needed for --help,
package, or the offline tests. Install the matching FrontPanel SDK to use a board.
"""
import argparse
import csv
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import shutil
import struct
import sys
import time
import zlib

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "python"))
from cmv300 import CMV300, COLS, save_pgm, stats, tp_check
from sensor_board import DEFAULT_BITFILE, DESIGN_ID, _frontpanel_api


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def delta_counter(new, old, bits):
    return (new - old) & ((1 << bits) - 1)


def validate_frame(pixels, rows, pattern=False, expected_first=None):
    if hasattr(pixels, "shape"):
        require(pixels.shape == (rows, COLS), "Incomplete image: expected %d x %d" % (rows, COLS))
        require(int(pixels.min()) >= 0 and int(pixels.max()) <= 1023, "Parallel pixel outside the 10-bit range")
    else:
        require(len(pixels) == rows and all(len(row) == COLS for row in pixels),
                "Incomplete image: expected %d x %d" % (rows, COLS))
        require(all(0 <= int(p) <= 1023 for row in pixels for p in row),
                "Parallel pixel outside the 10-bit range")
    if pattern:
        bad, first = tp_check(pixels, rows)
        if expected_first is not None and first != expected_first:
            raise RuntimeError("First test pixel is %d, expected %d" % (first, expected_first))
        require(bad == 0, "Test pattern has %d mismatched pixels" % bad)
        return first
    return None


def save_png(path, pixels):
    """Fixed 0..1023 -> 0..255 preview; exposures use the same display scale."""
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    raw = b"".join(b"\0" + bytes(int(p) >> 2 for p in row) for row in pixels)
    header = struct.pack(">IIBBBBB", COLS, len(pixels), 8, 0, 0, 0, 0)
    Path(path).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                           + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def save_image(out, name, pixels):
    save_pgm(str(out / (name + ".pgm")), pixels)
    save_png(out / (name + ".png"), pixels)


def milestone1(cam, args, out, report):
    cam.power_up()
    cam.cam_reset()
    cam.configure(rows=244, skip=1)
    cam.spi_write16(55, 1)
    # The four-pixel packer is in the ring path. The supplied snapshot core
    # has separate packing and assumes the real sensor's first-pixel timing.
    cam.acq_start(rows=244, skip=1, test_pattern=True)
    try:
        pattern, pattern_info = cam.grab_frame(timeout=3)
        geometry = cam.geometry()
    finally:
        if cam.dev is not None:
            cam.acq_stop()
    save_image(out, "test_pattern", pattern)
    report["pattern_geometry"] = geometry
    report["pattern_transport"] = "DDR3 ring; real images below use BRAM snapshot"
    report["pattern_frame"] = pattern_info
    # A newly programmed FPGA starts the generator frame number at zero.
    validate_frame(pattern, 244, pattern=True, expected_first=0)
    require(geometry["pixels_per_row"] == 648 and geometry["rows_per_frame"] == 244,
            "Test-pattern geometry is incorrect: %s" % geometry)
    require(geometry["or_mask"] == 1023 and geometry["and_mask"] == 0,
            "Test-pattern masks are incorrect: %s" % geometry)
    report["pattern_bad_pixels"] = 0
    print("Test-pattern ring frame: all 158112 pixels exact; geometry and masks pass.")

    cam.cam_reset()  # Finish any sensor requests queued during generator testing.
    cam.configure(rows=244, skip=1)
    cam.spi_write16(55, 1)
    captures = []
    for label, ms in (("short", args.short_ms), ("long", args.long_ms)):
        register = cam.set_exposure_ms(ms)
        pixels, info = cam.snapshot(rows=244, timeout=max(3, ms / 1000 + 1))
        validate_frame(pixels, 244)
        save_image(out, label, pixels)
        measurement = dict(stats(pixels), exposure_ms=register * 325 / 25000,
                           exposure_register=register, geometry=info)
        captures.append(measurement)
        print("%s: %.3f ms, mean %.3f DN, range %d..%d; %s" %
              (label, measurement["exposure_ms"], measurement["mean"], measurement["min"],
               measurement["max"], info))
    report["captures"] = dict(zip(("short", "long"), captures))
    report["mean_change_dn"] = captures[1]["mean"] - captures[0]["mean"]
    report["visual_review_required"] = "Confirm a recognizable, unsheared scene and visible exposure response."
    for measurement in captures:
        info = measurement["geometry"]
        require(info["pixels_per_row"] == 648 and info["rows_per_frame"] == 244
                and info["snap_words"] == 52704, "Real snapshot geometry is incorrect")
        require(info["or_mask"] == 1023 and info["and_mask"] == 0,
                "Real-image masks do not meet the rubric; inspect the scene, exposure and signals")
    require(report["mean_change_dn"] > 0,
            "Long exposure did not increase the mean; inspect lighting/saturation and choose exposures again")


def measure_run(cam, args, out, name, free_run=False, target_fps=None, pattern=False):
    cam.acq_start(rows=args.rows, test_pattern=pattern, free_run=free_run,
                  exposure_ms=args.exposure_ms)
    samples = []
    first_image = None
    try:
        for _ in range(3):
            cam.grab_frame(timeout=3)
        start_status = cam.ring_status()
        previous_seq = previous_first = None
        total_gaps = 0
        t0 = time.perf_counter()
        deadline = t0
        for index in range(args.frames):
            read_start = time.perf_counter()
            pixels, info = cam.grab_frame(timeout=max(3, args.exposure_ms / 1000 + 1))
            read_end = time.perf_counter()
            first = validate_frame(pixels, args.rows, pattern=pattern)
            require(info["pixels"] == args.rows * COLS, "Incorrect pixel count")
            require(info["blocks"] == (args.rows * 972 + 1023) // 1024, "Incorrect block count")
            gap = 0
            if previous_seq is not None:
                advance = delta_counter(info["seq"], previous_seq, 8)
                require(advance > 0, "Repeated frame sequence number (or a full 256-frame wrap)")
                gap = advance - 1
                if pattern:
                    require(delta_counter(first, previous_first, 10) == advance,
                            "Test-pattern frame number disagrees with ring sequence")
                if not free_run:
                    require(gap == 0, "Paced mode skipped %d frame(s)" % gap)
            total_gaps += gap
            previous_seq, previous_first = info["seq"], first
            status = cam.ring_status()
            samples.append({"index": index, "elapsed_s": read_end - t0, "seq": info["seq"],
                            "gap_before": gap, "first_pixel": first, "bad_pixels": 0 if pattern else None,
                            "drop_counter": status["frames_dropped"],
                            "stored_counter": status["frames_stored"],
                            "read_unpack_ms": (read_end - read_start) * 1000})
            if index == 0 and not pattern:
                first_image = pixels
            if target_fps:
                deadline += 1 / target_fps
                time.sleep(max(0, deadline - time.perf_counter()))
        elapsed = time.perf_counter() - t0
        end_status = cam.ring_status()
        dropped = delta_counter(end_status["frames_dropped"], start_status["frames_dropped"], 16)
        stored = delta_counter(end_status["frames_stored"], start_status["frames_stored"], 16)
        period = end_status["frame_period_us"]
        require(period > 0, "Sensor frame period was not measured")
        sensor_fps = 1e6 / period if period > 0 else None
        result = {"name": name, "mode": "free_run" if free_run else "paced", "pattern": pattern,
                  "rows": args.rows, "frames_delivered": len(samples), "elapsed_s": elapsed,
                  "delivered_fps": len(samples) / elapsed, "target_host_fps": target_fps,
                  "sensor_period_us": period, "sensor_fps": sensor_fps,
                  "dropped_during_measurement": dropped, "stored_during_measurement": stored,
                  "drop_fraction": dropped / (stored + dropped) if stored + dropped else None,
                  "sequence_gaps": total_gaps, "start_status": start_status, "end_status": end_status,
                  "mean_read_unpack_ms": sum(s["read_unpack_ms"] for s in samples) / len(samples),
                  "fifo_overflow": cam.cam_status()["fifo_overflow"]}
        require(not result["fifo_overflow"], "Pixel FIFO overflow occurred")
        require(free_run or end_status["frames_dropped"] == 0, "Paced mode reported dropped frames")
        if first_image is not None:
            save_image(out, name + "_first", first_image)
        print("%s: %.2f delivered fps, sensor %s fps, %d dropped, %d sequence gaps" %
              (name, result["delivered_fps"], "%.2f" % sensor_fps if sensor_fps else "unknown", dropped, total_gaps))
        return result
    finally:
        if samples:
            with (out / (name + ".csv")).open("w", newline="", encoding="utf-8") as handle:
                writer = csv.DictWriter(handle, fieldnames=list(samples[0]))
                writer.writeheader()
                writer.writerows(samples)
        if cam.dev is not None:
            cam.acq_stop()


def plot_drops(runs, out):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    valid = [r for r in runs if r["sensor_fps"] and r["drop_fraction"] is not None]
    require(len(valid) == len(runs), "Missing sensor period or arrival counts for drop plot")
    delivered = [r["delivered_fps"] for r in valid]
    predicted = [max(0, 1 - r["delivered_fps"] / r["sensor_fps"]) for r in valid]
    fig, ax = plt.subplots()
    ax.scatter(delivered, [r["drop_fraction"] for r in valid], label="Measured: dropped / arrivals")
    ax.plot(delivered, predicted, "x--", label="Steady-state prediction: max(0, 1 - host/sensor)")
    ax.set(xlabel="Delivered host rate (fps)", ylabel="Drop fraction", ylim=(-0.03, 1.03))
    ax.grid(alpha=0.25)
    ax.legend()
    fig.tight_layout()
    fig.savefig(out / "drop_fraction.png", dpi=180)
    fig.savefig(out / "drop_fraction.pdf")
    plt.close(fig)


def positive(value):
    value = float(value)
    if not math.isfinite(value) or value <= 0:
        raise argparse.ArgumentTypeError("must be a finite positive number")
    return value


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bitfile", default=DEFAULT_BITFILE)
    parser.add_argument("--out", type=Path, default=ROOT / "results")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("doctor", help="check the native SDK and list USB boards; do not program one")
    commands.add_parser("package", help="prepare the two named submission files and source hashes")
    m1 = commands.add_parser("m1", help="test-pattern ring frame, then short/long BRAM snapshots")
    m1.add_argument("--short-ms", type=positive, default=2)
    m1.add_argument("--long-ms", type=positive, default=20)
    for name in ("tp", "ring", "bench", "slowdown"):
        sub = commands.add_parser(name, help={"tp": "exact test-pattern ring verification",
            "ring": "real frames through DDR3", "bench": "measure paced and free-run rates",
            "slowdown": "three deliberately slowed host rates, CSVs and a drop plot"}[name])
        sub.add_argument("--rows", type=int, default=488)
        sub.add_argument("--frames", type=int, default=300 if name == "slowdown" else 30)
        sub.add_argument("--exposure-ms", type=positive, default=2)
        if name in ("tp", "ring"):
            sub.add_argument("--free-run", action="store_true")
        if name == "slowdown":
            sub.add_argument("--rates", type=positive, nargs=3, default=[20, 45, 75])
            sub.add_argument("--pattern", action="store_true", help="use counter frames to verify every pixel during drops")
            sub.add_argument("--no-plot", action="store_true", help="save CSV/JSON without requiring matplotlib")
    args = parser.parse_args(argv)
    if hasattr(args, "rows") and not 1 <= args.rows <= 488:
        parser.error("rows must be between 1 and 488")
    if hasattr(args, "frames") and not 1 <= args.frames <= 10000:
        parser.error("frames must be between 1 and 10000")
    if args.command == "m1" and args.long_ms <= args.short_ms:
        parser.error("long exposure must exceed short exposure")
    if args.command == "slowdown" and len(set(args.rates)) != 3:
        parser.error("choose three distinct host rates")
    if args.command == "slowdown" and (args.rows != 488 or any(not 20 <= r <= 75 for r in args.rates)):
        parser.error("the drop experiment uses 488 rows and three rates between 20 and 75 fps")
    return args


def main(argv=None):
    args = parse_args(argv)
    if args.command == "package":
        dest = ROOT / "submission"
        dest.mkdir(exist_ok=True)
        for source, name in ((ROOT / "hdl/CMV300_Capture.v", "lab10_CMV300_Capture.v"),
                             (Path(__file__), "lab10_host.py")):
            shutil.copyfile(source, dest / name)
        hashes = {p.name: digest(p) for p in dest.iterdir() if p.suffix in (".v", ".py")}
        (dest / "sha256.json").write_text(json.dumps(hashes, indent=2), encoding="utf-8")
        print("Submission copies: %s (upload the .v and .py files separately)" % dest)
        return 0
    if args.command == "doctor":
        print("Python: %s\nVersion: %s" % (sys.executable, sys.version.split()[0]))
        api = _frontpanel_api()
        print("FrontPanel API: %s" % api.__file__)
        dev = api.okCFrontPanel()
        count = dev.GetDeviceCount()
        for i in range(count):
            print("Board: %s, serial %s" % (dev.GetBoardModelString(dev.GetDeviceListModel(i)), dev.GetDeviceListSerial(i)))
        require(count > 0, "No FrontPanel board detected; connect and power the XEM7310")
        return 0
    if args.command == "slowdown" and not args.no_plot:
        import importlib.util
        require(importlib.util.find_spec("matplotlib") is not None,
                "Install matplotlib for the drop plot, or use --no-plot")
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S_%fZ")
    out = args.out / (stamp + "_" + args.command)
    out.mkdir(parents=True)
    report = {"command": args.command, "started_utc": stamp, "automatic_checks_passed": False,
              "bitfile": str(Path(args.bitfile).resolve()), "options": vars(args).copy()}
    try:
        report["bitfile_sha256"] = digest(args.bitfile)
        report["capture_sha256"] = digest(ROOT / "hdl/CMV300_Capture.v")
        with CMV300(args.bitfile) as cam:
            require(cam.design_id() == DESIGN_ID, "Unexpected FPGA design ID")
            require(not cam.lvds, "Lab 10 requires the parallel build")
            report.update(board=cam.model, serial=cam.serial, usb_speed=cam.usb_speed())
            if args.command == "m1":
                milestone1(cam, args, out, report)
            elif args.command in ("tp", "ring"):
                report["runs"] = [measure_run(cam, args, out, args.command,
                    free_run=args.free_run, pattern=args.command == "tp")]
            elif args.command == "bench":
                report["runs"] = []
                for name, free in (("paced", False), ("free_run", True)):
                    report["runs"].append(measure_run(cam, args, out, name, free_run=free))
            elif args.command == "slowdown":
                report["runs"] = []
                for rate in args.rates:
                    report["runs"].append(measure_run(cam, args, out, "host_%g_fps" % rate,
                        free_run=True, target_fps=rate, pattern=args.pattern))
                if not args.no_plot:
                    plot_drops(report["runs"], out)
            report["automatic_checks_passed"] = True
        print("Automatic checks passed. Results: %s" % out)
        if args.command == "m1":
            print("Open short.png and long.png to complete the visual scene/exposure checks.")
        return 0
    except Exception as exc:
        report["error"] = str(exc)
        raise
    finally:
        (out / "summary.json").write_text(json.dumps(report, indent=2, default=str), encoding="utf-8")
        print("Recorded: %s" % (out / "summary.json"))


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError, ImportError, TimeoutError) as exc:
        print("ERROR: %s" % exc, file=sys.stderr)
        sys.exit(1)
