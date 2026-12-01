import sys,time,os
import coremltools as ct
import coremltools.optimize.coreml as cto
src=sys.argv[1]; kind=sys.argv[2]
m=ct.models.MLModel(src,skip_model_load=True)
t=time.time()
if kind=="int8":
    c=cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric",dtype="int8",granularity="per_channel"))
    out=cto.linear_quantize_weights(m,c)
elif kind in("pal6","pal4","pal4t"):
    nb=6 if kind=="pal6" else 4
    cfg=cto.OpPalettizerConfig(mode="kmeans",nbits=nb,granularity="per_tensor" if kind=="pal4t" else "per_grouped_channel",**({} if kind=="pal4t" else {"group_size":16}),num_kmeans_workers=32)
    out=cto.palettize_weights(m,cto.OptimizationConfig(global_config=cfg))
dst=src.replace("_fp16.mlpackage",f"_{kind}.mlpackage"); out.save(dst); print(kind,"done",time.time()-t,flush=True)
# int4 b32 variant was produced inline with:
#   cfg=cto.OpLinearQuantizerConfig(mode="linear_symmetric",dtype="int4",granularity="per_block",block_size=32)
#   cto.linear_quantize_weights(m,cto.OptimizationConfig(global_config=cfg)).save("pruned_128-256-512_int4b32.mlpackage")
