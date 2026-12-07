"""Package both LVDS repair passes, actual evidence and unchanged-RTL hashes."""
import hashlib
import json
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

here = Path(__file__).resolve().parent
root = here.parent.parent
old = root / 'build/lvds_timing_fix_20261203'
changed = [
    'hdl/CMV300_LvdsDeskew.v', 'sim/tb_lvds_deskew.sv', 'build.py',
    'vivado/build.tcl', 'vivado/report_lvds_timing.tcl', 'vivado/inspect_lvds_run.tcl',
    'tests/test_timing_guard.tcl', 'FINAL_PROJECT_LEARNING_NOTES.md', 'LVDS_DEBUG_NOTES.md',
    'python/part1_camera.py', 'part1.py', 'tests/test_lvds_calibration.py',
    'vivado/sweep_lvds_timing.tcl',
]
paths = {root / p for p in changed}
summary = dict(hardware_evidence=False, target_board_timing_closed=False,
               remaining_blocker='Serial-input hold/model; target Artix-7 part unavailable locally',
               changed_files=changed, rtl_suites=[])

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def checked_result(path):
    result = json.loads(path.read_text())
    assert result['passed'], path
    differences = []
    for name, expected in result['sources_sha256'].items():
        if digest(root / name) != expected:
            # The first four suites started before a preflight-only dependency
            # was added. Reconstruct and hash the EXACT original launcher; its
            # simulation code is identical. Never exempt HDL/model/bench changes.
            assert name == 'build.py', f'Source changed since test: {name}'
            current = (root / name).read_bytes()
            previous = current.replace(b',\r\n                ROOT / "vivado/report_lvds_timing.tcl"', b'')
            previous = previous.replace(b',\n                ROOT / "vivado/report_lvds_timing.tcl"', b'')
            assert hashlib.sha256(previous).hexdigest() == expected, 'Unexpected launcher change'
            differences.append('build.py: only target preflight required-file list added report helper')
    result['verified_non_simulation_differences'] = differences
    paths.update(p for p in path.parent.iterdir() if p.is_file())
    return result

for suite in ('align', 'capture', 'deskew', 'metadata', 'sequence', 'packer', 'parallel', 'lvds'):
    path = sorted((root / 'build/sim' / suite).glob('20261203*/result.json'))[-1]
    result = checked_result(path)
    summary['rtl_suites'].append(dict(suite=suite, passed=True, all_hdl_and_testbench_hashes_match=True,
                                    verified_non_simulation_differences=result['verified_non_simulation_differences'],
                                    evidence=path.relative_to(root).as_posix(), result=result['result']))
host = root / 'build/verification/20261203T182405_536101Z_2d3798/result.json'
checked_result(host)
summary['host_verification'] = dict(passed=True, tests=24, all_source_hashes_match=True,
                                   evidence=host.relative_to(root).as_posix())
sweep_bytes = (here / 'check_sweep_console.log').read_bytes()
sweep_log = sweep_bytes.decode('utf-16' if sweep_bytes.startswith((b'\xff\xfe', b'\xfe\xff')) else 'utf-8')
assert 'SWEEP TEST PASS: 32 modeled settings; normal/failure restoration' in sweep_log
summary['tap_model_diagnostic_test'] = dict(passed=True, part='xc7s50csga324-1',
    evidence='build/lvds_audit_20261203/check_sweep_console.log', hardware_evidence=False)
for directory in (old, old / 'original_regression',
                  root / 'build/preflight/20261203T171645_554282Z_692bce'):
    paths.update(p for p in directory.iterdir() if p.is_file() and
                 p.suffix in ('.rpt', '.log', '.tcl', '.v', '.sv', '.py', '.json')
                 and p.name not in ('HANDOFF_MANIFEST.json', 'verification_summary.json'))
paths.update(p for p in here.rglob('*') if p.is_file() and
             p.suffix in ('.rpt', '.log', '.tcl', '.v', '.sv', '.py', '.csv')
             and not p.name.endswith('.backup.log'))
summary_path = here / 'verification_summary.json'
summary_path.write_text(json.dumps(summary, indent=2)+'\n')
paths.add(summary_path)
manifest = {p.relative_to(root).as_posix(): digest(p) for p in sorted(paths)}
manifest_path = here / 'HANDOFF_MANIFEST.json'
manifest_path.write_text(json.dumps(manifest, indent=2)+'\n')
archive = here / 'lvds_audit_sources.zip'
with ZipFile(archive, 'w', ZIP_DEFLATED) as zipped:
    for path in sorted(paths | {manifest_path}):
        zipped.write(path, path.relative_to(root).as_posix())
with ZipFile(archive) as zipped:
    assert zipped.testzip() is None
    for name, expected in manifest.items():
        assert hashlib.sha256(zipped.read(name)).hexdigest() == expected, name
    assert not any(name.lower().endswith(('.bit', '.dcp', '.xpr')) for name in zipped.namelist())
print(f'PACKAGED AND VERIFIED: {archive}; {archive.stat().st_size} bytes; {len(manifest)} hashed files')
