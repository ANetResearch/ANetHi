import sys,time,json,pickle,numpy as np,coremltools as ct
sys.path.insert(0,".")
from spans import spans_from,char_scores,LABELS
name,units=sys.argv[1],sys.argv[2]
prune=name.startswith("pruned")
o2n=np.load("old2new.npy") if prune else None
cu={"CPU":ct.ComputeUnit.CPU_ONLY,"ALL":ct.ComputeUnit.ALL,"CPUGPU":ct.ComputeUnit.CPU_AND_GPU,"ANE":ct.ComputeUnit.CPU_AND_NE}[units]
t=time.time()
m=ct.models.MLModel(f"{name}.mlpackage",compute_units=cu); load=time.time()-t
ref=pickle.load(open("ref_fp32.pkl","rb"))
SH=[128,256,512]
agree=tot=0; lat={s:[] for s in SH}; maxdiff=0
preds_ref={};preds_ml={};docs=[]
for d in ref:
    n=len(d["text"]); P=np.zeros((n,16),np.float32);C=np.zeros(n,np.float32);R=np.zeros((n,16),np.float32)
    for ids,off,p in d["windows"]:
        L=len(ids); s=next(x for x in SH if x>=L)
        a=np.array(ids,np.int32)
        if prune: a=o2n[a]
        x=np.ones(s,np.int32)  # pad id: use pad (new id of 1 stays 1)
        x[:L]=a; mk=np.zeros(s,np.int32); mk[:L]=1
        t=time.time(); y=m.predict({"input_ids":x[None],"attention_mask":mk[None]})["probs"][0,:L]; lat[s].append(time.time()-t)
        agree+=int((y.argmax(1)==p.argmax(1)).sum()); tot+=L; maxdiff=max(maxdiff,float(np.abs(y-p).max()))
        for (a_,b_),yy,pp in zip(off,y,p):
            if a_==b_: continue
            P[a_:b_]+=yy;R[a_:b_]+=pp;C[a_:b_]+=1
    for Q in(P,R):
        Q[C>0]/=C[C>0,None]; Q[C==0,0]=1
    docs.append(d); preds_ml[d["id"]]=spans_from(d["text"],P,0.5); preds_ref[d["id"]]=spans_from(d["text"],R,0.5)
sc_ml=char_scores(docs,preds_ml); sc_ref=char_scores(docs,preds_ref)
# char-level agreement between predicted masks
def mask(pr,d):
    s=set();[s.update(range(x["start"],x["end"])) for x in pr[d["id"]]];return s
tp=fp=fn=0
for d in docs:
    a,b=mask(preds_ml,d),mask(preds_ref,d);tp+=len(a&b);fp+=len(a-b);fn+=len(b-a)
res={"name":name,"units":units,"load_s":round(load,1),"token_agree":agree/tot,"tokens":tot,"max_prob_diff":maxdiff,
 "f1_ml":sc_ml,"f1_ref":sc_ref,"char_mask_vs_ref_f1":2*tp/(2*tp+fp+fn),
 "lat_ms":{str(s):[round(1000*np.median(v),1),len(v)] for s,v in lat.items() if v}}
print(json.dumps(res)); open("results.jsonl","a").write(json.dumps(res)+"\n")
