"""统计 gold.jsonl 的分布并输出 markdown 表（README 里的表即由此生成）。"""
import json, sys, re, unicodedata
from collections import Counter, defaultdict
sys.path.insert(0, __file__.rsplit("/", 1)[0])
from validate import MODES

def load(p): return [json.loads(l) for l in open(p, encoding="utf-8")]

def short(t, lang):
    t = t.strip()
    if not t: return False
    cjk = sum(1 for ch in t if "一" <= ch <= "鿿")
    words = len(re.findall(r"[A-Za-z0-9']+", t))
    return cjk + words <= 4 and len(t.replace(" ", "")) <= (4 if cjk else 24) and (cjk + words) <= 4

def main(p="gold.jsonl"):
    rows = load(p); n = len(rows)
    pct = lambda x: f"{100*x/n:.1f}%"
    print(f"rows: {n}\n")
    ml = Counter((r["mode"], r["lang"]) for r in rows)
    print("| mode | rows | zh | en | mixed | voice | media | stage!=none | short |\n|---|---|---|---|---|---|---|---|---|")
    order = ["note", "remind", "recall", "chat", "task", "reply", "app"]
    for m in order:
        rs = [r for r in rows if r["mode"] == m]
        print(f"| {m} | {len(rs)} | {ml[(m,'zh')]} | {ml[(m,'en')]} | {ml[(m,'mixed')]} | "
              f"{sum(r['ctx']['via']=='voice' for r in rs)} | {sum(bool(r['ctx']['att']) for r in rs)} | "
              f"{sum(r['ctx']['stage']!='none' for r in rs)} | {sum(short(r['ctx']['text'], r['lang']) for r in rs)} |")
    print(f"| all | {n} | {sum(r['lang']=='zh' for r in rows)} | {sum(r['lang']=='en' for r in rows)} | "
          f"{sum(r['lang']=='mixed' for r in rows)} | {sum(r['ctx']['via']=='voice' for r in rows)} | "
          f"{sum(bool(r['ctx']['att']) for r in rows)} | {sum(r['ctx']['stage']!='none' for r in rows)} | "
          f"{sum(short(r['ctx']['text'], r['lang']) for r in rows)} |\n")
    for name, f in [("lang", lambda r: r["lang"]), ("via", lambda r: r["ctx"]["via"]),
                    ("stage", lambda r: r["ctx"]["stage"]), ("agents", lambda r: r["ctx"]["agents"]),
                    ("last", lambda r: r["ctx"]["last"])]:
        c = Counter(f(r) for r in rows)
        print(f"{name}: " + ", ".join(f"{k} {v} ({pct(v)})" for k, v in sorted(c.items(), key=lambda x: -x[1])))
    print("where: " + ", ".join(f"{k} {v}" for k, v in Counter(r["where"] for r in rows if r["mode"] == "task").items()))
    print("affirm: " + ", ".join(f"{k} {v}" for k, v in Counter(r["affirm"] for r in rows if r["mode"] == "reply").items()))
    att = Counter(a.split("*")[0] for r in rows for a in r["ctx"]["att"])
    print("att kinds: " + ", ".join(f"{k} {v}" for k, v in att.most_common()))
    # 对照组：note 里 "contrast: ids"，用连通分量计数，且要求组内标签不全相同
    by = {r["id"]: r for r in rows}
    seen, groups = set(), []
    for r in rows:
        m = re.search(r"contrast: ([g\d,]+)", r["note"])
        if not m or r["id"] in seen: continue
        ids = [r["id"]] + m.group(1).split(",")
        seen.update(ids); groups.append(ids)
    diff = [g for g in groups if len({(by[i]["mode"], by[i]["where"], by[i]["affirm"]) for i in g}) > 1]
    sizes = Counter(len(g) for g in groups)
    print(f"contrast groups: {len(groups)} (sizes {dict(sizes)}), with differing labels: {len(diff)}, rows in groups: {len(seen)}")

if __name__ == "__main__":
    main(*(sys.argv[1:2]))
