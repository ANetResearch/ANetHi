#!/usr/bin/env python3
"""把 XLM-R tokenizer.json 导出为 iOS 端用的紧凑二进制 + 金样本。

xlmr-tok.bin 格式（小端）：
  magic "HITK" | u32 version=1 | u32 vocab_size | u32 unk_id | f32 min_score
  | u32 charsmap_len | charsmap bytes（原 precompiled_charsmap，未改动）
  | vocab_size × (u16 piece_len, piece utf8 bytes, f32 score)
  | u32 keep_len | keep_len × u32 old_id（裁剪词表：new_id = 在 keep 中的下标；不在 keep 中 → unk 的 new_id）
golden.json：[{text, ids(new), offsets[[s,e] in UTF-16]}]
用法：python export_tokenizer.py tokenizer.json keep_pruned.json out_dir [extra_texts.json]
"""
import base64, json, struct, sys, os
from tokenizers import Tokenizer

tok_path, keep_path, out = sys.argv[1], sys.argv[2], sys.argv[3]
extra = json.load(open(sys.argv[4])) if len(sys.argv) > 4 else []
os.makedirs(out, exist_ok=True)
t = json.load(open(tok_path))
assert t["normalizer"]["type"] == "Precompiled"
charsmap = base64.b64decode(t["normalizer"]["precompiled_charsmap"])
model = t["model"]
vocab = model["vocab"]
unk = model["unk_id"]
scores = [s for _, s in vocab]
min_score = min(scores)
keep = json.load(open(keep_path))
with open(os.path.join(out, "xlmr-tok.bin"), "wb") as f:
    f.write(b"HITK" + struct.pack("<IIIf", 1, len(vocab), unk, min_score))
    f.write(struct.pack("<I", len(charsmap)) + charsmap)
    for piece, score in vocab:
        b = piece.encode("utf-8")
        f.write(struct.pack("<H", len(b)) + b + struct.pack("<f", score))
    f.write(struct.pack("<I", len(keep)) + struct.pack(f"<{len(keep)}I", *keep))
print("fuse_unk", model.get("fuse_unk"), "byte_fallback", model.get("byte_fallback"), "min_score", min_score)

old2new = {old: i for i, old in enumerate(keep)}
unk_new = old2new[unk]
tk = Tokenizer.from_file(tok_path)
texts = [
    "明天下午三点和 AutoDL 讨论抢占式推理的 KV Cache 共享方案。",
    "My salary is $12,500/month; account 6222 0202 0000 0000 006.",
    "张三的工资卡尾号 8842，本月到账 ￥32,000.00 元，个税 2,315 元。",
    "Ｆｕｌｌｗｉｄｔｈ　ＡＢＣ　１２３ and  double  spaces\tand\ttabs\nnew line",
    "emoji 😀 test ✈️ and combining é (é) Ａ",
    "日本語のテキストと한국어도 섞여 있습니다.",
    "   leading spaces and trailing   ",
    "Invoice #INV-2026-0042 due 2026-12-15, amount USD 4,980.00, IBAN DE89 3704 0044 0532 0130 00",
    "",
    "a",
    "ＫＶ缓存①②③ ™ ﬁ ㍿ ㈱",
]
gold = []
for s in texts + extra:
    e = tk.encode(s)
    # Python 偏移是 Unicode 码点下标；转为 UTF-16 下标
    def cp2u16(i):
        return len(s[:i].encode("utf-16-le")) // 2
    ids = [old2new.get(i, unk_new) for i in e.ids]
    offs = [[cp2u16(a), cp2u16(b)] for a, b in e.offsets]
    gold.append({"text": s, "ids": ids, "offsets": offs, "tokens": e.tokens})
json.dump(gold, open(os.path.join(out, "golden.json"), "w"), ensure_ascii=False)
print("wrote", out, os.path.getsize(os.path.join(out, "xlmr-tok.bin")))
