import os,json,pickle,torch
os.environ["CUDA_VISIBLE_DEVICES"]=""
from transformers import AutoModelForTokenClassification, AutoTokenizer
CK="/root/privacy-codec/train-work/ckpt-xlmr-s12"
tk=AutoTokenizer.from_pretrained(CK); m=AutoModelForTokenClassification.from_pretrained(CK,dtype=torch.float32).eval()
docs=json.load(open("bench_docs.json"))["documents"]
out=[]
for d in docs:
    e=tk(d["text"],return_offsets_mapping=True,truncation=True,max_length=512,stride=128,return_overflowing_tokens=True,padding=False)
    ws=[]
    for ids,off in zip(e["input_ids"],e["offset_mapping"]):
        with torch.no_grad():
            p=torch.softmax(m(input_ids=torch.tensor([ids])).logits,-1)[0].numpy()
        ws.append((ids,off,p))
    out.append({"id":d["id"],"text":d["text"],"finance":d["finance"],"windows":ws})
pickle.dump(out,open("ref_fp32.pkl","wb")); print(len(out),sum(len(o["windows"]) for o in out))
