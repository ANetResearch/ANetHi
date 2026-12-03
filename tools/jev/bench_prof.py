import sys, time, torch
from jevlib import *
from jevlib import Tok, bb_dir, collate, encode_rows, load_jsonl, head_loss
from trainlib import make_net
bb, cut, nt = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
torch.set_num_threads(nt)
tok = Tok(bb_dir(bb) / "prune")
rows = load_jsonl("/data60T/anethi-jev/data-prelim/split/train.jsonl")[:64]
ids, y = encode_rows(tok, rows)
net = make_net(bb, cut, lora_r=16); net.train()
params = [p for p in net.parameters() if p.requires_grad]
opt = torch.optim.AdamW(params, lr=1e-4)
def step(s):
    ii, am, pos = collate(ids[s*32:(s+1)*32], tok.pad_id)
    lg = net(ii, am, pos); loss = head_loss(lg, y[s*32:(s+1)*32]); opt.zero_grad(); loss.backward(); opt.step()
step(0)
from torch.profiler import profile, ProfilerActivity
with profile(activities=[ProfilerActivity.CPU]) as p:
    step(1)
print(p.key_averages().table(sort_by="self_cpu_time_total", row_limit=14, max_name_column_width=50))
