"""Assemble report numbers (markdown fragments + json) from probabilities. Pure numpy; runs anywhere.

  python report.py --work <dir with meta.jsonl, probs-*.npy, macout/*.npy> --out <dir>

Inputs (in --work): meta.jsonl, probs-onnx-cpu.npy, probs-onnx-gpu.npy, probs-torch-fp32.npy, probs-emu-<variant>.npy,
macout/parity-<variant>-<units>.npy + macdata/subset_idx.json (real Core ML on the Mac), bench-*.json.
"""
import argparse, json
from pathlib import Path
import numpy as np
import metrics as M


def auc(y, p):
    y = np.asarray(y, bool); o = np.argsort(p); r = np.empty(len(p)); r[o] = np.arange(1, len(p) + 1)
    # average ranks for ties
    ps = np.asarray(p)[o]; i = 0
    while i < len(ps):
        j = i
        while j + 1 < len(ps) and ps[j + 1] == ps[i]: j += 1
        if j > i: r[o[i:j + 1]] = (i + 1 + j + 1) / 2
        i = j + 1
    n1 = y.sum(); n0 = len(y) - n1
    return float((r[y].sum() - n1 * (n1 + 1) / 2) / (n1 * n0))


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--work", required=True); ap.add_argument("--out", required=True)
    a = ap.parse_args(); W = Path(a.work); out = Path(a.out); out.mkdir(parents=True, exist_ok=True)
    meta = [json.loads(l) for l in open(W / "meta.jsonl")]
    for m in meta:
        m["lang_syn"] = f"{m['language']}|{'syn' if m['synthetic'] else 'human'}"
        m["fill"] = f"{'COMPLETE' if m['endpoint_bool'] else 'incomplete'} midfiller={m['midfiller']} endfiller={m['endfiller']}"
    y = np.array([m["endpoint_bool"] for m in meta])
    P = {p.stem[len("probs-"):]: np.load(p) for p in sorted(W.glob("probs-*.npy"))}
    res = {}
    for k, p in P.items():
        res[k] = {"language": M.table(meta, p, "language"), "dataset": M.table(meta, p, "dataset")}
    json.dump(res, open(out / "metrics_all.json", "w"), indent=1)
    md = []
    # overall table across variants
    md.append("| variant | n | acc % | P | R | F1 | zho acc % | zho P | zho R | zho F1 | eng acc % | eng F1 | AUC all | AUC zho |")
    md.append("|:--|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|")
    zs = np.array([m["language"] == "zho" for m in meta])
    for k, r in res.items():
        a_, z, e = r["language"]["ALL"], r["language"]["zho"], r["language"]["eng"]
        md.append(f"| {k} | {a_['n']:,} | {a_['acc']:.2f} | {a_['precision']:.3f} | {a_['recall']:.3f} | {a_['f1']:.3f} | "
                  f"{z['acc']:.2f} | {z['precision']:.3f} | {z['recall']:.3f} | {z['f1']:.3f} | {e['acc']:.2f} | {e['f1']:.3f} | "
                  f"{auc(y, P[k]):.4f} | {auc(y[zs], P[k][zs]):.4f} |")
    (out / "variants.md").write_text("\n".join(md) + "\n")
    for k in res:
        if True:
            (out / f"lang-{k}.md").write_text(M.md_table(res[k]["language"], "language", M.LANG_NAMES) + "\n")
    # Chinese breakdown for gpu fp32
    base = "onnx-gpu" if "onnx-gpu" in P else list(P)[0]
    zi = [i for i, z in enumerate(zs) if z]; zm = [meta[i] for i in zi]
    z = []
    for key in ("dataset", "lang_syn"):
        t = M.table(zm, P[base][zi], key); z.append(M.md_table(t, f"Chinese by {key} ({base})"))
    for lang in ("zho", "eng"):
        ii = [i for i, m in enumerate(meta) if m["language"] == lang]
        t = M.table([meta[i] for i in ii], P[base][ii], "fill")
        rows = ["| " + lang + " ground truth / filler flags | n | correct % (at 0.5) | mean prob |", "|:--|--:|--:|--:|"]
        for k in sorted(t):
            if k == "ALL": continue
            sel = [i for i in ii if meta[i]["fill"] == k]
            pk = P[base][sel]; lab = meta[sel[0]]["endpoint_bool"]
            rows.append(f"| {k} | {len(sel)} | {100 * np.mean((pk > .5) == lab):.1f} | {pk.mean():.3f} |")
        z.append("\n".join(rows))
    (out / "zho-breakdown.md").write_text("\n\n".join(z) + "\n")
    for k in ("onnx-gpu", "onnx-cpu"):
        if k in res:
            (out / f"dataset-{k}.md").write_text(M.md_table(res[k]["dataset"], "dataset") + "\n")
    ii = [i for i, m in enumerate(meta) if m["language"] == "eng"]
    t = M.table([meta[i] for i in ii], P[base][ii], "synthetic")
    (out / "eng-synth.md").write_text(M.md_table({str(k): v for k, v in t.items()}, "English, synthetic?") + "\n")
    t2 = M.table(meta, P[base], "synthetic")
    (out / "all-synth.md").write_text(M.md_table({str(k): v for k, v in t2.items()}, "all languages, synthetic?") + "\n")
    # threshold sweep for zho / eng / all on base
    lines = ["| thr | all acc | all FPR % | all FNR % | zho acc | zho FPR % | zho FNR % | eng acc | eng FPR % | eng FNR % |", "|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|"]
    es = np.array([m["language"] == "eng" for m in meta])
    for thr in (0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9):
        row = [f"{thr:.1f}"]
        for s in (np.ones(len(y), bool), zs, es):
            r = M.prf(y[s], P[base][s], thr); row += [f"{r['acc']:.2f}", f"{r['fpr']:.2f}", f"{r['fnr']:.2f}"]
        lines.append("| " + " | ".join(row) + " |")
    (out / "threshold.md").write_text("\n".join(lines) + "\n")
    # parity vs ONNX on the 500-clip subset, real Core ML on the Mac
    sub = W / "macdata" / "subset_idx.json"
    if sub.exists():
        si = json.load(open(sub)); idx = si["idx"]
        lines = ["| variant | units | n | max abs diff vs onnx-fp32 | mean abs diff | decision agree vs onnx-fp32 (0.5) | max abs diff vs onnx-int8 | agree vs onnx-int8 | acc % on 500 |", "|:--|:--|--:|--:|--:|--:|--:|--:|--:|"]
        ref = np.array(si["ref"]["onnx-gpu"]); ref8 = np.array(si["ref"]["onnx-cpu"]); yy = np.array([m["endpoint_bool"] for m in si["meta"]])
        for f in sorted((W / "macout").glob("parity-*.npy")):
            _, v, u = f.stem.split("-", 2)
            p = np.load(f)
            lines.append(f"| {v} | {u} | {len(p)} | {np.abs(p - ref).max():.5f} | {np.abs(p - ref).mean():.5f} | "
                         f"{100 * np.mean((p > .5) == (ref > .5)):.2f}% ({int(((p > .5) != (ref > .5)).sum())} differ) | {np.abs(p - ref8).max():.5f} | "
                         f"{100 * np.mean((p > .5) == (ref8 > .5)):.2f}% | {100 * np.mean((p > .5) == yy):.2f} |")
        lines.append(f"| (onnx-int8 vs onnx-fp32) | - | {len(ref)} | {np.abs(ref8 - ref).max():.5f} | {np.abs(ref8 - ref).mean():.5f} | {100 * np.mean((ref8 > .5) == (ref > .5)):.2f}% | - | - | {100 * np.mean((ref8 > .5) == yy):.2f} |")
        # emulation vs ONNX over all 31,527
        for k in sorted(P):
            if k.startswith("emu-"):
                p = P[k]; r0 = P["onnx-gpu"]
                lines.append(f"| {k} (weights-exact emulation, all clips) | torch fp32 | {len(p):,} | {np.abs(p - r0).max():.5f} | {np.abs(p - r0).mean():.5f} | {100 * np.mean((p > .5) == (r0 > .5)):.2f}% | - | - | {100 * np.mean((p > .5) == y):.2f} |")
        (out / "parity.md").write_text("\n".join(lines) + "\n")
    # bench
    bl = ["| variant | size MB | units | load s (first) | first predict ms | p50 ms | p90 ms | mean ms |", "|:--|--:|:--|--:|--:|--:|--:|--:|"]
    for f in sorted((W / "macout").glob("bench-*.json")):
        b = json.load(open(f))
        for u, r in b["units"].items():
            bl.append(f"| {b['variant']} | {b['size_mb']:.1f} | {u} | {r['load_s']:.2f} | {r['first_predict_ms']:.1f} | {r['p50_ms']:.2f} | {r['p90_ms']:.2f} | {r['mean_ms']:.2f} |")
    (out / "bench.md").write_text("\n".join(bl) + "\n")
    print("REPORT_PARTS", sorted(p.name for p in out.glob("*")))


if __name__ == "__main__":
    main()
