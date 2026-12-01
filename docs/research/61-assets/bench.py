import sys,time,json,numpy as np,coremltools as ct
name=sys.argv[1]
CU={"CPU":ct.ComputeUnit.CPU_ONLY,"GPU":ct.ComputeUnit.CPU_AND_GPU,"ANE":ct.ComputeUnit.CPU_AND_NE,"ALL":ct.ComputeUnit.ALL}
out={}
for k,cu in CU.items():
    m=ct.models.MLModel(f"{name}.mlpackage",compute_units=cu); r={}
    for s in (128,256,512):
        x={"input_ids":np.random.randint(5,1000,(1,s)).astype(np.int32),"attention_mask":np.ones((1,s),np.int32)}
        for _ in range(3): m.predict(x)
        ts=[]
        for _ in range(15):
            t=time.time(); m.predict(x); ts.append((time.time()-t)*1000)
        r[s]=round(float(np.median(ts)),1)
    out[k]=r
print(name,json.dumps(out)); open("bench.jsonl","a").write(name+" "+json.dumps(out)+"\n")
