"""Reproducible offline verification with retained logs and source hashes."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
from build import ROOT,run_dir,source_manifest


def endpoint_audit():
    """Static count/address/port audit; vendor-IP elaboration is still required."""
    tcl=(ROOT/"vivado/build.tcl").read_text(encoding="utf8")
    top=(ROOT/"hdl/SensorBoard_Top.v").read_text(encoding="utf8")
    expected={"WI":set(range(0x00,0x0F)),
              "WO":set(range(0x20,0x3C))|{0x3F},
              "PO":{0xA0,0xA2,0xA3,0xA4,0xA5},"BTPO":{0xA1}}
    counts={"WI":15,"WO":29,"PO":5,"BTPO":1}
    maps={}
    for kind in expected:
        rows=re.findall(rf"CONFIG\.{kind}\.ADDR_\d+\s+\{{0x([0-9A-Fa-f]+)\}}",tcl)
        addresses={int(x,16) for x in rows}
        match=re.search(rf"CONFIG\.{kind}\.COUNT\s+\{{(\d+)\}}",tcl)
        if addresses!=expected[kind] or not match or int(match.group(1))!=counts[kind] or len(rows)!=len(addresses):
            raise RuntimeError(f"FrontPanel {kind} map/count mismatch: {sorted(addresses)}")
        maps[kind]=[f"{x:02X}" for x in sorted(addresses)]
    for addr in expected["WI"]:
        if f".wi{addr:02x}_ep_dataout" not in top:raise RuntimeError(f"Top missing WireIn 0x{addr:02X}")
    for addr in expected["WO"]:
        if f".wo{addr:02x}_ep_datain" not in top:raise RuntimeError(f"Top missing WireOut 0x{addr:02X}")
    for addr in expected["PO"]:
        if f".poa{addr&15:x}_ep_read" not in top:raise RuntimeError(f"Top missing PipeOut 0x{addr:02X}")
    if ".btpoa1_ep_read" not in top:raise RuntimeError("Top missing BTPipeOut 0xA1")
    return {**maps,"passed":True,"hardware_evidence":False,
            "scope":"Static endpoint-address/count/connection audit only; not vendor-IP elaboration or target implementation.",
            "sources_sha256":source_manifest([ROOT/"vivado/build.tcl",ROOT/"hdl/SensorBoard_Top.v"])}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--rtl",action="store_true",help="Also run all Vivado simulation suites (several minutes)")
    args=p.parse_args();out=run_dir("verification")
    sources=list((ROOT/"hdl").glob("*.v"))+list((ROOT/"python").glob("*.py"))+list((ROOT/"tests").glob("*.py"))
    sources+=list((ROOT/"sim").glob("*.*"))+[ROOT/"build.py",ROOT/"part1.py",ROOT/"part2.py",Path(__file__)]
    report={"hardware_evidence":False,"passed":False,"sources_sha256":source_manifest(sources),"steps":[]}
    audit=endpoint_audit()
    (out/"interface_audit.json").write_text(json.dumps(audit,indent=2)+"\n",encoding="utf8")
    report["endpoint_audit_passed"]=True
    commands=[("host_tests",[sys.executable,"-m","unittest","discover","-s","tests","-v"]),
              ("synthetic_analysis",[sys.executable,"part1.py","synthetic","--out",str(out/"synthetic")]),
              ("cli_help",[sys.executable,"part1.py","--help"]),
              ("part2_cli_help",[sys.executable,"part2.py","--help"])]
    if args.rtl:commands.append(("rtl",[sys.executable,"build.py","--sim"]))
    try:
        for name,cmd in commands:
            print(f"Running {name}; evidence {out}",flush=True)
            with (out/(name+".log")).open("w",encoding="utf-8") as log:
                result=subprocess.run(cmd,cwd=ROOT,stdout=log,stderr=subprocess.STDOUT)
            report["steps"].append({"name":name,"returncode":result.returncode})
            if result.returncode:raise RuntimeError(f"{name} failed; see {out}")
        report["passed"]=True
    finally:
        (out/"result.json").write_text(json.dumps(report,indent=2)+"\n",encoding="utf-8")
    print(f"Offline verification passed: {out}")


if __name__=="__main__":main()
