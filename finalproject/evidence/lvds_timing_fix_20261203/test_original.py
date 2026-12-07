"""Run the expanded regression against the unmodified deskew snapshot."""
import json
import sys
import tempfile
from pathlib import Path

evidence = Path(__file__).resolve().parent
sys.path.insert(0, str(evidence.parent.parent))
import build

out = evidence / 'original_regression'
out.mkdir(exist_ok=True)
work = Path(tempfile.mkdtemp(prefix='ece437_deskew_original_'))
vivado = build.find_vivado()
sources = [build.ROOT / 'hdl/CMV300_WordAlign.v',
           evidence / 'CMV300_LvdsDeskew_before.v',
           build.ROOT / 'sim/tb_lvds_deskew.sv']
report = {'passed': False, 'hardware_evidence': False,
          'sources_sha256': build.source_manifest(sources),
          'simulation_work_dir': str(work)}
try:
    build.run_process([build.tool(vivado, 'xvlog'), '-sv', *sources], work, out / 'compile.log')
    log = build.run_process([build.tool(vivado, 'xelab'), '-a', '-R', '-O3',
        '-debug', 'typical', '-top', 'tb_lvds_deskew', '-snapshot', 'tb_lvds_deskew'],
        work, out / 'simulate.log')
    if 'RESULT: ALL PASS' not in log or 'TB: FAIL' in log:
        raise RuntimeError('Original deskew did not pass expanded regression')
    report['passed'] = True
    report['result'] = [line for line in log.splitlines() if 'RESULT:' in line]
    print(report['result'])
finally:
    (out / 'result.json').write_text(json.dumps(report, indent=2)+'\n')
