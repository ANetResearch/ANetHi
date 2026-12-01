import os,sys,time,json,re
os.environ["CUDA_VISIBLE_DEVICES"]=""
import torch, numpy as np, coremltools as ct
import torch.nn.functional as F
from transformers import AutoModelForTokenClassification, AutoTokenizer
mode=sys.argv[1]   # full | pruned
shapes=sys.argv[2] # e.g. 512 or 128,256,512
CK="/root/privacy-codec/train-work/ckpt-xlmr-s12"; W_="/root/anethi-coreml/"
m=AutoModelForTokenClassification.from_pretrained(CK,dtype=torch.float32,attn_implementation="eager").eval()
tag=mode
if mode=="pruned":
    tk=AutoTokenizer.from_pretrained(CK); inv={i:t for t,i in tk.get_vocab().items()}
    seen=set()
    for f in ["synth-1.json","synth-2.json"]:   # train only: benchmark tokens NOT used, keeps eval honest
        for d in json.load(open(W_+f))["documents"]: seen.update(tk(d["text"],add_special_tokens=False)["input_ids"])
    cjk=re.compile(r'^▁?[㐀-鿿　-〿＀-￯]+$'); asc=re.compile(r'^▁?[\x20-\x7e]{1,3}$')
    keep=sorted(set(range(4))|seen|{i for i,t in inv.items() if cjk.match(t) or asc.match(t)})
    print("kept vocab",len(keep),flush=True)
    old2new=np.full(250002,3,dtype=np.int32)  # 3 = <unk>
    for n,o in enumerate(keep): old2new[o]=n
    np.save(W_+"old2new.npy",old2new); json.dump(keep,open(W_+"keep_pruned.json","w"))
    E=m.roberta.embeddings.word_embeddings
    E.weight=torch.nn.Parameter(E.weight.data[keep].clone()); E.num_embeddings=len(keep)
class Wr(torch.nn.Module):
    def __init__(s,m): super().__init__(); s.m=m
    def forward(s,input_ids,attention_mask):
        r=s.m.roberta; e=r.embeddings; mk=attention_mask
        pos=(torch.cumsum(mk,1)*mk+1)
        x=e.LayerNorm(e.word_embeddings(input_ids)+e.position_embeddings(pos)+e.token_type_embeddings.weight[0])
        add=(1.0-mk.to(x.dtype))[:,None,None,:]*-10000.0
        for ly in r.encoder.layer:
            a=ly.attention.self
            q=a.query(x).view(1,-1,16,64).transpose(1,2); k=a.key(x).view(1,-1,16,64).transpose(1,2); v=a.value(x).view(1,-1,16,64).transpose(1,2)
            sc=torch.matmul(q,k.transpose(-1,-2))/8.0+add
            c=torch.matmul(torch.softmax(sc,-1),v).transpose(1,2).reshape(1,-1,1024)
            x=ly.attention.output.LayerNorm(ly.attention.output.dense(c)+x)
            x=ly.output.LayerNorm(ly.output.dense(F.gelu(ly.intermediate.dense(x)))+x)
        return torch.softmax(s.m.classifier(x),-1)
w=Wr(m).eval()
Ls=[int(x) for x in shapes.split(",")]
L0=max(Ls)
ids=torch.randint(5,1000,(1,L0)); mask=torch.ones(1,L0,dtype=torch.long)
with torch.no_grad(): tr=torch.jit.trace(w,(ids,mask),strict=False)
if len(Ls)==1: shp=ct.Shape((1,L0))
else: shp=ct.EnumeratedShapes(shapes=[(1,l) for l in Ls],default=(1,L0))
t=time.time()
ml=ct.convert(tr,inputs=[ct.TensorType("input_ids",shape=shp,dtype=np.int32),ct.TensorType("attention_mask",shape=shp,dtype=np.int32)],
  outputs=[ct.TensorType("probs")],convert_to="mlprogram",minimum_deployment_target=ct.target.iOS18,compute_precision=ct.precision.FLOAT16)
name=f"{tag}_{shapes.replace(',','-')}"
ml.save(f"{W_}{name}_fp16.mlpackage"); print("fp16 saved",time.time()-t,flush=True)
