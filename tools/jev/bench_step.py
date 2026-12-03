import sys, time, torch, json
from jevlib import *
from jevlib import DEV, Tok, bb_dir, collate, encode_rows, load_jsonl, head_loss
from trainlib import make_net
bb, cut, nt, bs = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
mode = sys.argv[5] if len(sys.argv) > 5 else "autocast"
torch.set_num_threads(nt)
tok = Tok(bb_dir(bb) / "prune")
rows = load_jsonl("/data60T/anethi-jev/data-prelim/split/train.jsonl")[:bs * 6]
ids, y = encode_rows(tok, rows)
net = make_net(bb, cut, lora_r=16)
if mode == "bf16":
    net.base.to(torch.bfloat16)
params = [p for p in net.parameters() if p.requires_grad]
opt = torch.optim.AdamW(params, lr=1e-4)
net.train()
ts = []
for s in range(6):
    ii, am, pos = collate(ids[s * bs:(s + 1) * bs], tok.pad_id)
    t = time.time()
    if mode == "bf16":
        h = net.base(input_ids=ii, attention_mask=am, position_ids=pos, use_cache=False).last_hidden_state[:, -1]
        lg = net.head(h.float())
    else:
        lg = net(ii, am, pos)
    loss = head_loss(lg, y[s * bs:(s + 1) * bs])
    opt.zero_grad(); loss.backward(); opt.step()
    ts.append(time.time() - t)
print(bb, cut, "threads", nt, "bs", bs, mode, "L", ii.shape[1], "step s:", [round(x, 2) for x in ts])
