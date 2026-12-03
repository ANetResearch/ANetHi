import numpy as np

LANG_NAMES = {"ara": "Arabic", "ben": "Bengali", "zho": "Chinese", "dan": "Danish", "nld": "Dutch", "deu": "German",
              "eng": "English", "fin": "Finnish", "fra": "French", "hin": "Hindi", "ind": "Indonesian",
              "ita": "Italian", "jpn": "Japanese", "kor": "Korean", "mar": "Marathi", "nor": "Norwegian",
              "pol": "Polish", "por": "Portuguese", "rus": "Russian", "spa": "Spanish", "tur": "Turkish",
              "ukr": "Ukrainian", "vie": "Vietnamese"}


def prf(y, p, thr=0.5):
    y = np.asarray(y, bool); pr = np.asarray(p) > thr
    tp = int((y & pr).sum()); fp = int((~y & pr).sum()); fn = int((y & ~pr).sum()); tn = int((~y & ~pr).sum())
    n = len(y)
    prec = tp / (tp + fp) if tp + fp else 0.0
    rec = tp / (tp + fn) if tp + fn else 0.0
    f1 = 2 * prec * rec / (prec + rec) if prec + rec else 0.0
    return dict(n=n, acc=100 * (tp + tn) / max(n, 1), precision=prec, recall=rec, f1=f1,
                fpr=100 * fp / max(fp + tn, 1), fnr=100 * fn / max(fn + tp, 1), tp=tp, fp=fp, fn=fn, tn=tn)


def table(meta, probs, key="language", thr=0.5):
    """meta: list of dict rows (aligned with probs). returns {group: metrics}, plus 'ALL'."""
    y = np.array([m["endpoint_bool"] for m in meta]); probs = np.asarray(probs)
    out = {"ALL": prf(y, probs, thr)}
    keys = np.array([m[key] for m in meta])
    for k in sorted(set(keys)):
        s = keys == k
        out[k] = prf(y[s], probs[s], thr)
    return out


def md_table(res, label, names=None, order="n"):
    rows = [(k, v) for k, v in res.items() if k != "ALL"]
    rows.sort(key=lambda kv: -kv[1]["acc"])
    lines = [f"| {label} | n | acc % | precision | recall | F1 | FPR % | FNR % |", "|:--|--:|--:|--:|--:|--:|--:|--:|"]
    for k, v in [("ALL", res["ALL"])] + rows:
        nm = (names or {}).get(k, k)
        lines.append(f"| {nm} | {v['n']:,} | {v['acc']:.2f} | {v['precision']:.3f} | {v['recall']:.3f} | {v['f1']:.3f} | {v['fpr']:.2f} | {v['fnr']:.2f} |")
    return "\n".join(lines)
