"""Summarize isolated routed input timing experiments; never board signoff."""
from pathlib import Path
import csv, hashlib, json, math
root = Path(__file__).resolve().parent
rows = []
selected = {"summarize_probes.py", "summary.json"}
for name in ["direct", "bufh", "bufr", "regional", "regional_fb", "internal"]:
    directory = root if name == "direct" else root/name
    csv_path = directory/"phase_model_sweep.csv"
    samples = list(csv.DictReader(csv_path.open()))
    assert len(samples) == 32, (name, len(samples))
    for sample in samples:
        for key in sample: sample[key] = float(sample[key])
        assert all(math.isfinite(v) for v in sample.values())
    def margin(s): return min(s["setup_slack_ns"], s["hold_slack_ns"])
    best = max(samples, key=margin)
    index = samples.index(best)
    rows.append(dict(topology=name, phase_zero=samples[0], best_balanced=best,
                     both_pass_count=sum(margin(s)>=0 for s in samples),
                     csv_sha256=hashlib.sha256(csv_path.read_bytes()).hexdigest()))
    for filename in ["mmcm_probe.v", "mmcm_probe.tcl", "mmcm_probe.log", "probe_drc.rpt", "phase_model_sweep.csv"]:
        selected.add((directory/filename).relative_to(root).as_posix())
    for step in {0, index}:
        for suffix in ["min", "max", "clocks"]:
            selected.add((directory/f"phase{step}_{suffix}.rpt").relative_to(root).as_posix())
summary = dict(hardware_evidence=False, target_board_signoff=False,
               device="xc7s50csga324-1", vivado="2022.2", external_input_min_ns=-0.6,
               external_input_max_ns=0.6, idelay_modeled_count=0, results=rows,
               selected_publication_files=sorted(selected))
(root/"summary.json").write_text(json.dumps(summary,indent=2)+"\n")
print(json.dumps(rows,indent=2))
