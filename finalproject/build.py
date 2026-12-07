#!/usr/bin/env python3
"""Final project entry point. Examples:
  python build.py --sim             # digital LVDS tests + inherited parallel regression
  python build.py --sim align       # one focused suite
  python build.py --check           # FPGA part, source files and vendor IP
  python build.py --build parallel  # inherited camera baseline using working hdl/

Both build modes require the actual Artix-7 board part and routed timing checks.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import uuid
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent
LAB10 = ROOT / "ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture"
LAB9 = ROOT / "ExternalFiles/Lab9_SensorBoard_CMV300/SensorBoard_CMV300"
IP_SUFFIX = "opalkelly/ip_repos/FrontPanel-Vivado-IP-Dist-v1.0.6/FrontPanel-Subsystem-v1.0.6"
SUITES = ("align", "capture", "deskew", "metadata", "sequence", "packer", "parallel", "lvds", "i2c", "i2c_faults", "sensors", "timeline", "motor")


def find_vivado(explicit=None):
    launcher = "vivado.bat" if os.name == "nt" else "vivado"
    explicit = explicit or os.environ.get("VIVADO_ROOT")
    if explicit:
        root = Path(explicit).resolve()
        if not (root / "bin" / launcher).is_file():
            raise RuntimeError(f"Vivado launcher missing under {root}")
        return root
    found = shutil.which(launcher)
    if found:
        return Path(found).resolve().parent.parent
    for base in (Path("C:/Xilinx/Vivado"), Path("C:/AMDDesignTools/Vivado")):
        matches = sorted(base.glob(f"*/bin/{launcher}"), reverse=True)
        if matches:
            return matches[0].parent.parent
    raise RuntimeError("Use --vivado-root PATH or set VIVADO_ROOT.")


def run_dir(category):
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S_%fZ")
    directory = ROOT / "build" / category / f"{stamp}_{uuid.uuid4().hex[:6]}"
    directory.mkdir(parents=True)
    return directory


def run_process(args, cwd, logfile, env=None):
    # Argument lists preserve paths containing spaces. No shell-generated code.
    with logfile.open("w", encoding="utf-8") as output:
        result = subprocess.run([str(a) for a in args], cwd=cwd, env=env,
                                stdout=output, stderr=subprocess.STDOUT)
    log = logfile.read_text(encoding="utf-8", errors="replace")
    if result.returncode:
        print("\n".join(log.splitlines()[-24:]), flush=True)
        raise RuntimeError(f"Tool exited {result.returncode}; see {logfile}")
    return log


def tool(vivado, name):
    path = vivado / "bin" / (name + (".bat" if os.name == "nt" else ""))
    if not path.is_file():
        raise RuntimeError(f"Tool missing: {path}")
    return path


def source_manifest(paths):
    manifest = {}
    for path in sorted(set(paths)):
        path = path.resolve()
        label = str(path.relative_to(ROOT)) if path.is_relative_to(ROOT) else str(path)
        manifest[label] = hashlib.sha256(path.read_bytes()).hexdigest()
    return manifest


def simulation(vivado, suite):
    directory = run_dir(f"sim/{suite}")
    # Keep thousands of disposable compiler files out of the synced project.
    # Logs/manifests remain here; the cache path is recorded for debugging.
    work = Path(tempfile.mkdtemp(prefix=f"ece437_{suite}_"))
    if suite == "sensors":
        top = "tb_sensor_hub"
        sources = [ROOT / ("hdl/" + name + ".v") for name in
                   ("I2C_Master", "Sensor_Sequencer", "Sensor_TelemetryFifo", "Sensor_Hub")]
        sources += [ROOT / "sim/sensor_i2c_target.sv", ROOT / "sim/tb_sensor_hub.sv"]
    elif suite == "i2c_faults":
        top = "tb_i2c_faults"
        sources = [ROOT / "hdl/I2C_Master.v", ROOT / "sim/tb_i2c_faults.sv"]
    elif suite == "i2c":
        top = "tb_i2c_transmit"
        sources = [ROOT / "hdl/I2C_Master.v", ROOT / "hdl/I2C_Transmit.v",
                   ROOT / "sim/i2c_slave_model.v", ROOT / "sim/tb_i2c_transmit.v"]
    elif suite == "align":
        top = "tb_word_align"
        sources = [ROOT / "hdl/CMV300_WordAlign.v", ROOT / "sim/tb_word_align.sv"]
    elif suite == "motor":
        top = "tb_motor_controller"
        sources = [ROOT / "hdl/Motor_Pwm.v", ROOT / "hdl/Motor_Controller.v",
                   ROOT / "sim/tb_motor_controller.sv"]
    elif suite == "capture":
        top = "tb_lvds_capture"
        sources = [ROOT / "hdl/CMV300_LvdsCapture.v", ROOT / "sim/tb_lvds_capture.sv"]
    elif suite == "deskew":
        top = "tb_lvds_deskew"
        sources = [ROOT / ("hdl/"+name+".v") for name in ("CMV300_WordAlign", "CMV300_LvdsDeskew")]
        sources += [ROOT / "sim/tb_lvds_deskew.sv"]
    elif suite == "sequence":
        top = "tb_ring_sequence"
        sources = [ROOT / "hdl/CMV300_FrameRing.v", ROOT / "sim/tb_ring_sequence.sv"]
    elif suite == "packer":
        top = "tb_cmv300_packer"
        sources = [ROOT / "hdl/CMV300_Capture.v", LAB10 / "sim/tb_cmv300_packer.v"]
    else:
        top = "tb_lab10"
        xpm = vivado / "data/ip/xpm"
        sources = [xpm / f"{name}/hdl/{name}.sv"
                   for name in ("xpm_cdc", "xpm_memory", "xpm_fifo")]
        sources += [vivado / "data/verilog/src/glbl.v"]
        sources += sorted((ROOT / "hdl").glob("*.v"))
        sources += [LAB10 / f"sim/{name}.v" for name in ("cmv300_model", "axi_ram_model")]
        sources += [ROOT / ("sim/tb_lvds_system.sv" if suite=="lvds" else "sim/tb_lab10.v")]
        if suite=="lvds": top="tb_lvds_system"
        if suite=="timeline":
            top="tb_frame_timeline"
            sources[-1]=ROOT / "sim/tb_frame_timeline.sv"
        if suite=="metadata":
            top="tb_frame_metadata"
            sources[-1]=ROOT / "sim/tb_frame_metadata.sv"
    report = {"suite": suite, "passed": False, "hardware_evidence": False,
              "simulation_work_dir": str(work),
              "sources_sha256": source_manifest(sources + [Path(__file__)])}
    print(f"Running {suite}; logs: {directory}", flush=True)
    try:
        defines = ["-d", "CMV_LVDS"] if suite == "lvds" else []
        run_process([tool(vivado,"xvlog"), "-sv", *defines, *sources], work, directory / "compile.log")
        args = [tool(vivado,"xelab"), "-a", "-R", "-O3", "-debug", "typical", "-top", top]
        if suite in ("parallel", "lvds", "metadata", "timeline"):
            args += ["-top", "glbl", "-L", "unisims_ver", "-L", "secureip"]
        args += ["-snapshot", top]
        log = run_process(args, work, directory / "simulate.log")
        if "RESULT: ALL PASS" not in log or re.search(r"RESULT: FAIL|TB: FAIL|FATAL_ERROR|Fatal:|ERROR:|Error:", log):
            raise RuntimeError(f"Missing clean testbench PASS; inspect {directory / 'simulate.log'}")
        report["result"] = [line.strip() for line in log.splitlines() if "RESULT:" in line]
        report["passed"] = True
        print("\n".join(report["result"]), flush=True)
    except Exception as exc:
        report["error"] = str(exc)
        raise
    finally:
        (directory / "result.json").write_text(json.dumps(report, indent=2)+"\n", encoding="utf-8")


def project_check(vivado, build=False, mode="parallel"):
    directory = run_dir(mode if build else "preflight")
    ip = Path(os.environ.get("FRONTPANEL_IP_REPO", str(LAB9 / IP_SUFFIX))).resolve()
    required = [ROOT / "vivado/mig_xem7310_a75.prj", ip / "component.xml",
                ROOT / "constraints/xem7310_parallel.xdc", ROOT / "constraints/sensor_board.xdc",
                ROOT / "vivado/build.tcl", ROOT / "vivado/check_environment.tcl",
                ROOT / "vivado/report_lvds_timing.tcl"]
    missing = [str(p) for p in required if not p.is_file()]
    if missing:
        raise RuntimeError("Missing build inputs: " + ", ".join(missing))
    ET.parse(required[0])
    env = os.environ.copy()
    env["FRONTPANEL_IP_REPO"] = str(ip)
    env["FINAL_PROJECT_RUN_DIR"] = str(directory)
    env["FINAL_PROJECT_MODE"] = mode
    script = ROOT / "vivado" / ("build.tcl" if build else "check_environment.tcl")
    sources = required + list((ROOT / "constraints").glob("*.xdc")) + sorted((ROOT / "hdl").glob("*.v")) + [Path(__file__)]
    report = {"mode": mode, "passed": False, "hardware_evidence": False,
              "sources_sha256": source_manifest(sources)}
    try:
        log = run_process([tool(vivado,"vivado"), "-mode", "batch", "-source", script,
                           "-log", directory / "vivado.log", "-journal", directory / "vivado.jou"],
                          directory, directory / "console.log", env)
        marker = "BUILD COMPLETE" if build else "CHECK PASS: build prerequisites found"
        if marker not in log:
            raise RuntimeError(f"Missing completion marker; see {directory}")
        report["passed"] = True
        print(f"{marker}; reports: {directory}", flush=True)
    except Exception as exc:
        report["error"] = str(exc)
        raise
    finally:
        (directory / "result.json").write_text(json.dumps(report, indent=2)+"\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--vivado-root", help="Vivado directory containing bin/")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--sim", nargs="?", const="all", choices=("all", *SUITES))
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--build", choices=("parallel", "lvds"))
    args = parser.parse_args()
    vivado = find_vivado(args.vivado_root)
    if args.sim:
        for suite in (SUITES if args.sim == "all" else (args.sim,)):
            simulation(vivado, suite)
    else:
        project_check(vivado, build=bool(args.build), mode=args.build or "parallel")


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ET.ParseError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        sys.exit(1)
