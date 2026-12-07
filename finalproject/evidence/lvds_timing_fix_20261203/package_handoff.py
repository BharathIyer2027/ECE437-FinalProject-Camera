"""Package the changed sources plus actual local evidence; never a bitstream."""
import hashlib
import json
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

evidence = Path(__file__).resolve().parent
root = evidence.parent.parent
changed = [
    'hdl/CMV300_LvdsDeskew.v', 'sim/tb_lvds_deskew.sv', 'build.py',
    'vivado/build.tcl', 'vivado/report_lvds_timing.tcl', 'vivado/inspect_lvds_run.tcl',
    'tests/test_timing_guard.tcl', 'FINAL_PROJECT_LEARNING_NOTES.md', 'LVDS_DEBUG_NOTES.md',
]
paths = {root / p for p in changed}
summary = {'hardware_evidence': False, 'target_board_timing_closed': False,
           'remaining_blocker': 'LVDS serial-input hold; target part unavailable locally',
           'changed_files': changed, 'rtl_suites': []}
for suite in ('align', 'capture', 'deskew', 'metadata', 'sequence', 'packer', 'parallel', 'lvds'):
    results = sorted((root / 'build/sim' / suite).glob('20261203*/result.json'))
    if not results:
        raise RuntimeError(f'{suite}: no completed result')
    result_path = results[-1]
    result = json.loads(result_path.read_text())
    if not result['passed']:
        raise RuntimeError(f'{suite}: did not pass')
    summary['rtl_suites'].append({'suite': suite, 'result': result['result'],
                                 'evidence': result_path.relative_to(root).as_posix()})
    paths.update(p for p in result_path.parent.iterdir() if p.is_file())
for directory in (evidence / 'original_regression',
                  root / 'build/verification/20261203T172516_333325Z_cfa46c',
                  root / 'build/preflight/20261203T171645_554282Z_692bce'):
    paths.update(p for p in directory.iterdir() if p.is_file())
paths.update(p for p in evidence.iterdir() if p.is_file() and p.suffix in ('.rpt', '.log', '.tcl', '.v', '.sv', '.py'))
summary_path = evidence / 'verification_summary.json'
summary_path.write_text(json.dumps(summary, indent=2)+'\n')
paths.add(summary_path)
manifest = {p.relative_to(root).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(paths)}
manifest_path = evidence / 'HANDOFF_MANIFEST.json'
manifest_path.write_text(json.dumps(manifest, indent=2)+'\n')
archive = evidence / 'lvds_timing_fix_sources.zip'
with ZipFile(archive, 'w', ZIP_DEFLATED) as z:
    for path in sorted(paths | {manifest_path}):
        z.write(path, path.relative_to(root).as_posix())
with ZipFile(archive) as z:
    assert z.testzip() is None
    for name, digest in manifest.items():
        assert hashlib.sha256(z.read(name)).hexdigest() == digest, name
    assert not any(name.lower().endswith('.bit') for name in z.namelist())
print(f'PACKAGED AND VERIFIED: {archive}; {archive.stat().st_size} bytes; {len(manifest)} hashed files')
