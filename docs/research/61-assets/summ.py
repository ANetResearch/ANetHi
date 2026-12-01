import json
for l in open("results.jsonl"):
    r=json.loads(l);f=r["f1_ml"]
    print(r["name"],r["units"],"agree %.4f"%r["token_agree"],"F1 %.4f P %.3f R %.3f"%(f["f1"],f["precision"],f["recall"]),"refF1 %.4f"%r["f1_ref"]["f1"],"mask %.4f"%r["char_mask_vs_ref_f1"],r["lat_ms"],"load",r["load_s"],"maxdiff %.3f"%r["max_prob_diff"])
