"""MODEL-V2 报告的数字表（runs/final-v2/report.md 里的表由此生成，文字结论手写）。

python report_v2.py --dir runs/final-v2/results --out runs/final-v2/results/tables.md
目录里要有 eval-<set>.json（evaltools.py gold 的输出，Core ML int8 在 Mac 上跑的 logits），set = val / gold / goldb；
可选 parity-<units>.json、calibration.json。
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

MODES = ["note", "remind", "recall", "chat", "task", "reply", "app"]
LABEL = {"val": "val (in-distribution, 2,303 rows; the same rows fit T)", "gold": "gold (618 rows; CONTAMINATED: c10 was chosen after seeing gold)",
         "goldb": "gold-B (clean: written after the choice, never used for any decision)"}


def j(p):
    p = Path(p)
    return json.load(open(p)) if p.exists() else None


def f3(x):
    return "-" if x is None else f"{x:.3f}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True)
    ap.add_argument("--out")
    ap.add_argument("--source", default="Core ML int8, macOS CPU", help="what produced the logits (shown in the summary heading)")
    a = ap.parse_args()
    d = Path(a.dir)
    ev = {k: j(d / f"eval-{k}.json") for k in ("val", "gold", "goldb")}
    L = []
    L += [f"### Summary ({a.source})", "",
          "| set | n | macro-F1 | accuracy | where acc | affirm acc | ECE mode | ECE where | ECE affirm | policy macro-F1 | fallback rate | tasks started | wrongly | task precision |",
          "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for k, e in ev.items():
        if not e:
            continue
        p = e["policy"]
        L.append(f"| {k} | {e['n']} | {e['macro_f1']:.4f} | {e['acc']:.4f} | {f3(e['where_acc'])} | {f3(e['affirm_acc'])} | {f3(e.get('ece_mode'))} | {f3(e.get('ece_where'))} | {f3(e.get('ece_affirm'))} | "
                 f"{p['macro_f1']:.4f} | {p['fallback_rate']:.3f} | {p['task_started']} | {p['task_started_wrongly']} | {f3(p['task_precision'])} |")
    L += ["", "### Per-class F1 (mode head)", "", "| set | " + " | ".join(MODES) + " |", "|---|" + "---:|" * len(MODES)]
    for k, e in ev.items():
        if e:
            L.append(f"| {k} | " + " | ".join(f"{e['per_class_f1'][m]:.3f}" for m in MODES) + " |")
    L += ["", "### Per-class F1 under the shipped policy (thresholds + safer fallback + reply needs a stage)", "", "| set | " + " | ".join(MODES) + " |", "|---|" + "---:|" * len(MODES)]
    for k, e in ev.items():
        if e:
            L.append(f"| {k} | " + " | ".join(f"{e['policy']['per_class_f1'][m]:.3f}" for m in MODES) + " |")
    for k, e in ev.items():
        if not e:
            continue
        L += ["", f"### Confusion matrix, {LABEL[k]} (rows gold, columns predicted)", "", "| gold \\ pred | " + " | ".join(MODES) + " | row recall |", "|---|" + "---:|" * (len(MODES) + 1)]
        for i, m in enumerate(MODES):
            row = e["confusion"][i]
            tot = sum(row)
            L.append(f"| {m} | " + " | ".join(str(x) for x in row) + f" | {row[i] / tot:.3f} |" if tot else f"| {m} | " + " | ".join(str(x) for x in row) + " | - |")
        prec = []
        for i in range(len(MODES)):
            col = sum(e["confusion"][r][i] for r in range(len(MODES)))
            prec.append(e["confusion"][i][i] / col if col else 0.0)
        L.append("| precision | " + " | ".join(f"{x:.3f}" for x in prec) + " | |")
    for k, e in ev.items():
        if not e or k == "val":
            continue
        L += ["", f"### Accuracy slices, {k}", ""]
        for key in ("by_lang", "by_via", "by_stage"):
            L.append(f"- {key[3:]}: " + ", ".join(f"{g} {v['acc']:.3f} (n={v['n']})" for g, v in e[key].items()))
    for k, e in ev.items():
        if not e or k == "val":
            continue
        L += ["", f"### Worst confusions, {k}", ""]
        for t in e["top_confusions"][:8]:
            L.append(f"- gold `{t['gold']}` predicted `{t['pred']}`: {t['n']}")
            for x in t["examples"]:
                o = f" (ocr: {x['ocr']!r})" if x.get("ocr") else ""
                L.append(f"    - [{x['stage']}] {x['text']!r}{o}")
    cal = j(d / "calibration.json")
    if cal:
        L += ["", "### Calibration (val, per head)", "", "| head | n | T | ECE before | ECE after | NLL before | NLL after |", "|---|---:|---:|---:|---:|---:|---:|"]
        for h in ("mode", "where", "affirm"):
            L.append(f"| {h} | {cal['n'][h]} | {cal['temperatures'][h]:.3f} | {cal['ece_before'][h]:.4f} | {cal['ece_after'][h]:.4f} | {cal['nll_before'][h]:.3f} | {cal['nll_after'][h]:.3f} |")
        L += ["", "### Thresholds (val, calibrated probabilities)", "", "| mode | found on val | shipped | predicted | acted | precision at threshold | coverage |", "|---|---:|---:|---:|---:|---:|---:|"]
        for m in MODES:
            x = cal["threshold_detail"][m]
            L.append(f"| {m} | {x['found']} | {x['shipped']} | {x['n_pred']} | {x['n_acted']} | {f3(x['precision_at_thr'])} | {x['coverage']:.3f} |")
    L += ["", "### Core ML vs torch fp32 (500 val rows, calibrated probabilities)", "", "| compute units | mode agree | where agree | affirm agree | max abs prob diff (mode) | mean abs prob diff (mode) | macro-F1 Core ML | macro-F1 torch |", "|---|---:|---:|---:|---:|---:|---:|---:|"]
    for u in ("cpu_only", "cpu_and_ne", "cpu_and_gpu"):
        p = j(d / f"parity-{u}.json")
        if p:
            L.append(f"| {u} | {p['mode']['argmax_agree']:.3f} | {p['where']['argmax_agree']:.3f} | {p['affirm']['argmax_agree']:.3f} | {p['mode']['max_abs_prob_diff']:.4f} | {p['mode']['mean_abs_prob_diff']:.5f} | {p['val500_macro_f1_coreml']:.4f} | {p['val500_macro_f1_torch']:.4f} |")
    txt = "\n".join(L) + "\n"
    if a.out:
        Path(a.out).write_text(txt)
    print(txt)


if __name__ == "__main__":
    main()
