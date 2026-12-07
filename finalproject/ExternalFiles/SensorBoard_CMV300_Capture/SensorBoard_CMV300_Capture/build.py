#!/usr/bin/env python3
"""ECE 437 Lab 10 - build entry point.

    python build.py --sim     run sim/tb_lab10.v in xsim (seconds). Do this first.
    python build.py           synthesise and generate the bitstream (20-40 min:
                              this design contains a DDR3 controller).

Simulation checks digital behavior. All three milestone demonstrations also
require the physical camera and FPGA; synthesis, timing and DDR3 need a build.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

HERE = Path(__file__).resolve().parent


def find_vivado(root=None):
    name = "vivado.bat" if os.name == "nt" else "vivado"
    root = root or os.environ.get("VIVADO_ROOT")
    if root:
        path = Path(root) / "bin" / name
        if path.is_file():
            return path
        raise RuntimeError("Vivado launcher missing: %s" % path)
    found = shutil.which(name)
    if found:
        return Path(found)
    if os.name == "nt":
        for base in (Path("C:/Xilinx/Vivado"), Path("C:/AMDDesignTools/Vivado")):
            found = sorted(base.glob("*/bin/vivado.bat"), reverse=True)
            if found:
                return found[0]
    raise RuntimeError("Put Vivado on PATH or pass --vivado-root PATH (or set VIVADO_ROOT).")


def main():
    parser = argparse.ArgumentParser(description="Build or simulate the Lab 10 camera project.")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--check", action="store_true", help="check XML, FPGA part and FrontPanel IP")
    modes.add_argument("--sim", action="store_true", help="run supplied integration simulation")
    modes.add_argument("--packer", action="store_true", help="run focused packer simulation (Windows)")
    parser.add_argument("--vivado-root", help="Vivado installation directory, containing bin/")
    args = parser.parse_args()
    vivado = find_vivado(args.vivado_root)
    if os.name != "nt" and args.sim:
        env = os.environ.copy()
        env["PATH"] = str(vivado.parent) + os.pathsep + env.get("PATH", "")
        env["XILINX_VIVADO"] = str(vivado.parent.parent)
        rc = subprocess.call(["bash", str(HERE / "build.sh"), "--sim"], cwd=HERE, env=env)
        log = HERE / "sim/sim.log"
        output = log.read_text(errors="replace") if log.exists() else ""
        return rc or (0 if "RESULT: ALL PASS" in output and "FAIL" not in output else 1)
    if args.sim or args.packer:
        if os.name != "nt":
            parser.error("Use --sim for the Linux integration test.")
        return subprocess.call([
            "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
            str(HERE / "sim/run_sim.ps1"), "-Suite", "packer" if args.packer else "integration",
            "-VivadoRoot", str(vivado.parent.parent),
        ], cwd=HERE)
    ET.parse(HERE / "vivado/mig_xem7310_a75.prj")
    print("CHECK PASS: MIG project is valid XML", flush=True)
    (HERE / "build").mkdir(exist_ok=True)
    script = "check_environment.tcl" if args.check else "build.tcl"
    label = "preflight" if args.check else "vivado"
    return subprocess.call([
        str(vivado), "-mode", "batch", "-source", str(HERE / "vivado" / script),
        "-log", str(HERE / "build" / (label + ".log")),
        "-journal", str(HERE / "build" / (label + ".jou")),
    ], cwd=HERE)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError, ET.ParseError) as exc:
        print("ERROR: %s" % exc, file=sys.stderr)
        sys.exit(1)
