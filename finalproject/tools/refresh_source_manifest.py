"""Refresh SOURCE_MANIFEST.json from tracked and nonignored worktree files."""
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import subprocess

ROOT=Path(__file__).resolve().parents[1]
REPO=Path(subprocess.check_output(["git","-C",str(ROOT),"rev-parse","--show-toplevel"],text=True).strip())
REL=ROOT.relative_to(REPO).as_posix()+"/"
paths=subprocess.check_output(["git","-C",str(REPO),"ls-files","-c","-o","--exclude-standard","-z","--",REL]).split(b"\0")
files={}
for raw in paths:
    if not raw:continue
    name=raw.decode("utf8")
    if not name.startswith(REL):continue
    relative=name[len(REL):]
    if relative.endswith("SOURCE_MANIFEST.json"):continue
    p=REPO.joinpath(*name.split("/"))
    if os.name=="nt":p=Path("\\\\?\\"+str(p))
    files[relative]=hashlib.sha256(p.read_bytes()).hexdigest()
branch=subprocess.check_output(["git","-C",str(REPO),"branch","--show-current"],text=True).strip()
manifest={"description":"Part 2 source inventory; excludes ignored build/dependency caches. This is not hardware validation.",
          "branch":branch,"generated_utc":datetime.now(timezone.utc).isoformat(),
          "hardware_evidence":False,"files_sha256":dict(sorted(files.items()))}
(ROOT/"SOURCE_MANIFEST.json").write_text(json.dumps(manifest,indent=2)+"\n",encoding="utf8")
print(f"Wrote {len(files)} hashes to {ROOT/'SOURCE_MANIFEST.json'}")
