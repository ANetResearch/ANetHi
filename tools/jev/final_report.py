"""汇总 runs/<name> 下的 json，渲染 runs/final/report.md 里的数字表（文字结论由人工补写在模板里）。
python final_report.py --name final --variants int8 int4b32 --ship int8 --out report-tables.md"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

from jevlib import HEADS, MODES, RUNS


def j(p):
    p = Path(p)
    try:
        return json.load(open(p)) if p.exists() else None
    except json.JSONDecodeError:
        return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", default="final")
    ap.add_argument("--variants", nargs="+", default=["int8", "int4b32"])
    ap.add_argument("--ship", default="int8")
    ap.add_argument("--out", default=None)
    a = ap.parse_args()
    d = RUNS / a.name
    mo = d / "macout"
    L = []
    cal = j(d / "calibration.json")
    L += ["## Calibration (val, per head)", "", "| head | n | T | ECE before | ECE after | NLL before | NLL after |", "|---|---:|---:|---:|---:|---:|---:|"]
    for h, _ in HEADS:
        L.append(f"| {h} | {cal['n'][h]} | {cal['temperatures'][h]:.3f} | {cal['ece_before'][h]:.4f} | {cal['ece_after'][h]:.4f} | {cal['nll_before'][h]:.3f} | {cal['nll_after'][h]:.3f} |")
    L += ["", "## Thresholds (val, calibrated probabilities)", "", "| mode | found | shipped | predicted | acted | precision at threshold | coverage |", "|---|---:|---:|---:|---:|---:|---:|"]
    for m in MODES:
        x = cal["threshold_detail"][m]
        pr = "-" if x["precision_at_thr"] is None else f"{x['precision_at_thr']:.3f}"
        L.append(f"| {m} | {x['found']} | {x['shipped']} | {x['n_pred']} | {x['n_acted']} | {pr} | {x['coverage']:.3f} |")
    pt = j(d / "export" / "parity-torch.json")
    if pt:
        L += ["", "## HandLM (hand-written forward) vs HF forward, fp32, 200 val rows", "",
              f"max |logit diff| {pt['vs_hf_fp32']['max_abs_logit_diff']:.2e}, mean {pt['vs_hf_fp32']['mean_abs_logit_diff']:.2e}, mode argmax agreement {pt['vs_hf_fp32']['mode_argmax_agree']:.3f} "
              f"(vs the bf16-autocast logits of training: max {pt['vs_train_bf16_logits']['max_abs_logit_diff']:.3f})"]
    L += ["", "## Core ML vs torch (500 val rows, macOS, calibrated probabilities)", "",
          "| variant | compute units | mode agree | where agree | affirm agree | max abs prob diff (mode) | max abs prob diff (any head) | mean abs prob diff (mode) | macro-F1 Core ML | macro-F1 torch |",
          "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for v in a.variants:
        for u in ("cpu_only", "cpu_and_ne", "cpu_and_gpu"):
            p = j(mo / f"val500-{v}-{u}.jsonl.parity.json")
            if not p:
                continue
            mx = max(p[h]["max_abs_prob_diff"] for h in ("mode", "where", "affirm"))
            L.append(f"| {v} | {u} | {p['mode']['argmax_agree']:.3f} | {p['where']['argmax_agree']:.3f} | {p['affirm']['argmax_agree']:.3f} | {p['mode']['max_abs_prob_diff']:.4f} | {mx:.4f} | {p['mode']['mean_abs_prob_diff']:.5f} | {p['val500_macro_f1_coreml']:.4f} | {p['val500_macro_f1_torch']:.4f} |")
    L += ["", "## Latency on the Mac (ms per prediction, median / p90)", "",
          "| variant | compute units | L=64 | L=128 | L=256 | load s |", "|---|---|---:|---:|---:|---:|"]
    for v in a.variants:
        lat = j(mo / f"lat-{v}.json")
        if not lat:
            continue
        for u in ("cpu_only", "cpu_and_ne", "cpu_and_gpu"):
            x = lat[u]
            L.append(f"| {v} | {u} | " + " | ".join(f"{x[str(s)]['p50_ms']:.1f} / {x[str(s)]['p90_ms']:.1f}" for s in (64, 128, 256)) + f" | {x['load_s']:.1f} |")
    g = j(mo / f"gold-{a.ship}-cpu_only.jsonl.gold.json")
    if g:
        L += ["", f"## Gold ({g['n']} rows, shipping variant {a.ship}, Core ML on macOS CPU)", "",
              f"macro-F1 {g['macro_f1']:.4f}, accuracy {g['acc']:.4f}; where acc {g['where_acc']:.3f}, affirm acc {g['affirm_acc']:.3f}; ECE (T from val) mode {g['ece_mode']:.4f}, where {g.get('ece_where', float('nan')):.4f}, affirm {g.get('ece_affirm', float('nan')):.4f}", "",
              "| " + " | ".join(MODES) + " |", "|" + "---:|" * len(MODES), "| " + " | ".join(f"{g['per_class_f1'][m]:.3f}" for m in MODES) + " | (per-class F1)", "",
              "Confusion matrix (rows gold, columns predicted):", "", "| gold \\ pred | " + " | ".join(MODES) + " |", "|---|" + "---:|" * len(MODES)]
        for i, m in enumerate(MODES):
            L.append(f"| {m} | " + " | ".join(str(x) for x in g["confusion"][i]) + " |")
        p = g["policy"]
        L += ["", f"With the shipped policy (thresholds + safer fallback + reply needs a stage): macro-F1 {p['macro_f1']:.4f}, fallback rate {p['fallback_rate']:.3f}, "
              f"tasks started {p['task_started']} of which wrongly {p['task_started_wrongly']} (task precision {p['task_precision']})", "",
              "Worst confusions:", ""]
        for c in g["top_confusions"][:8]:
            L.append(f"- gold `{c['gold']}` predicted `{c['pred']}`: {c['n']}")
            for e in c["examples"][:2]:
                L.append(f"    - [{e['stage']}] {e['text']!r}" + (f" (ocr: {e['ocr']!r})" if e["ocr"] else ""))
        for key in ("by_lang", "by_via", "by_stage"):
            L += ["", f"Accuracy {key[3:]}:", "", "| " + key[3:] + " | n | acc |", "|---|---:|---:|"]
            for k, v in g[key].items():
                L.append(f"| {k} | {v['n']} | {v['acc']:.3f} |")
    out = "\n".join(L) + "\n"
    if a.out:
        Path(a.out).write_text(out)
    print(out)


if __name__ == "__main__":
    main()
