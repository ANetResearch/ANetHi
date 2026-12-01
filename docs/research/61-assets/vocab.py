import json,re,collections
from transformers import AutoTokenizer
tk=AutoTokenizer.from_pretrained("/root/privacy-codec/train-work/ckpt-xlmr-s12")
V=tk.vocab_size if hasattr(tk,'vocab_size') else 250002
seen=collections.Counter()
for f in ["synth-1.json","synth-2.json","bench_docs.json"]:
    docs=json.load(open("/root/anethi-coreml/"+f))["documents"]
    for d in docs:
        seen.update(tk(d["text"],add_special_tokens=False)["input_ids"])
print("docs tokens, unique seen",len(seen))
vocab=tk.get_vocab()
inv={i:t for t,i in vocab.items()}
cjk=re.compile(r'^[▁]?[㐀-鿿　-〿＀-￯]+$')
asc=re.compile(r'^[▁]?[\x20-\x7e]+$')
keep=set(range(4))|set(seen)
print("n total",len(inv))
a=[i for i,t in inv.items() if asc.match(t)]
c=[i for i,t in inv.items() if cjk.match(t)]
print("ascii pieces",len(a),"cjk-only pieces",len(c))
k2=keep|set(a)|set(c)
print("seen only",len(keep),"seen+ascii+cjk",len(k2))
json.dump(sorted(k2),open("/root/anethi-coreml/keep_ids.json","w"))
json.dump(sorted(keep),open("/root/anethi-coreml/keep_seen_only.json","w"))
