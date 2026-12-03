"""手写前向（Qwen3 / Gemma3 文本模型 + Jev 头），用于 Core ML 转换（docs/research/61：HF 模型 trace 会撞
attention-mask 里的 new_ones 等算子）。

- 输入 input_ids / attention_mask: [1, L]（Int32，左填充），L 取枚举形状，所以全程不使用 L 常量：
  位置 = cumsum(mask)-1，因果 mask 由 cumsum 下标比较得到，reshape 用 -1。
- RMSNorm 用“先除以最大绝对值再求均方”的 fp16 安全写法（数学上等价；Qwen 残差流里有很大的离群激活，
  直接平方求和会在 fp16 溢出）。
- 注意力显式写 matmul+softmax（不依赖 SDPA 算子），GQA 通过复制 kv 头实现。
- 输出三个头的原始 logits：mode[1,7] where[1,2] affirm[1,3]（未除温度；温度在 jev.json）。
"""
from __future__ import annotations

import math

import torch
import torch.nn as nn
import torch.nn.functional as F

NEG = -30000.0


def safe_rms(x, w, eps, offset):
    s = x.abs().amax(dim=-1, keepdim=True).clamp(min=1e-3)
    u = x / s
    r = torch.rsqrt((u * u).mean(dim=-1, keepdim=True) + eps / (s * s))
    return u * r * (w + offset) if offset else u * r * w


def rope_tables(theta, hd, n_pos=256):
    inv = 1.0 / (theta ** (torch.arange(0, hd, 2, dtype=torch.float32) / hd))
    f = torch.arange(n_pos, dtype=torch.float32)[:, None] * inv[None, :]
    emb = torch.cat([f, f], dim=-1)
    return emb.cos(), emb.sin()


def rot_half(x):
    h = x.shape[-1] // 2
    return torch.cat([-x[..., h:], x[..., :h]], dim=-1)


class HandLM(nn.Module):
    def __init__(self, cfg: dict, sd: dict, head_sd: dict, head_eps: float):
        """cfg: family, H, nh, nkv, hd, n_layers, eps, thetas(list per layer), attn_scale, embed_scale,
        norm_offset, act ('silu'|'gelu_tanh')。sd: HF 基座 state_dict（键如 layers.0.self_attn.q_proj.weight）。"""
        super().__init__()
        self.cfg = cfg
        c = cfg
        self.gemma = c["family"] == "gemma"
        self.register_buffer("emb", sd["embed_tokens.weight"].float())
        self.layers = []
        thetas = sorted(set(c["thetas"]))
        for i, th in enumerate(thetas):
            cos, sin = rope_tables(th, c["hd"])
            self.register_buffer(f"cos{i}", cos)
            self.register_buffer(f"sin{i}", sin)
        self.theta_idx = [thetas.index(t) for t in c["thetas"]]
        for li in range(c["n_layers"]):
            p = f"layers.{li}."
            d = {k: sd[k].float() for k in sd if k.startswith(p)}
            L = nn.ParameterDict()
            for k, v in d.items():
                L[k[len(p):].replace(".", "__")] = nn.Parameter(v, requires_grad=False)
            self.layers.append(L)
        self.layer_params = nn.ModuleList()  # 仅为了让 ParameterDict 被注册
        for L in self.layers:
            m = nn.Module()
            m.p = L
            self.layer_params.append(m)
        self.hn = nn.Parameter(head_sd["norm.weight"].float(), requires_grad=False)
        self.fc_w = nn.Parameter(head_sd["fc.weight"].float(), requires_grad=False)
        self.fc_b = nn.Parameter(head_sd["fc.bias"].float(), requires_grad=False)
        self.head_eps = head_eps
        self._apply_alpha(c.get("alpha", 1.0))
        self.probe = None  # dict -> 记录各处最大绝对值（fp16 溢出排查）

    def _apply_alpha(self, alpha):
        """残差流整体缩放 alpha（数学等价）：Qwen 缩 embedding / o_proj / down_proj；Gemma 缩 embedding 和两个 post-norm
        的有效权重 (1+w)；面向残差流的 RMSNorm 的 eps 乘 alpha^2。用来避开 fp16 的 65504 上限（Gemma/Qwen 残差流有 1e5 量级的离群激活）。"""
        self.alpha = alpha
        self.eps_res = self.cfg["eps"] * alpha * alpha
        self.head_eps_res = self.head_eps * alpha * alpha
        if alpha == 1.0:
            return
        with torch.no_grad():
            self.emb.mul_(alpha)
            for lp in self.layer_params:
                P = lp.p
                if self.gemma:
                    for k in ("post_attention_layernorm__weight", "post_feedforward_layernorm__weight"):
                        P[k].copy_(alpha * (1.0 + P[k]) - 1.0)
                else:
                    P["self_attn__o_proj__weight"].mul_(alpha)
                    P["mlp__down_proj__weight"].mul_(alpha)

    def _pr(self, name, t):
        if self.probe is not None:
            self.probe[name] = max(self.probe.get(name, 0.0), float(t.abs().max()))

    def _act(self, x):
        return F.gelu(x, approximate="tanh") if self.cfg["act"] == "gelu_tanh" else F.silu(x)

    def forward(self, input_ids, attention_mask):
        c = self.cfg
        nh, nkv, hd, rep = c["nh"], c["nkv"], c["hd"], c["nh"] // c["nkv"]
        eps, off = c["eps"], c["norm_offset"]
        ids = input_ids.long()
        dt = self.emb.dtype
        m = attention_mask.to(dt)
        h = F.embedding(ids, self.emb)
        if c["embed_scale"] != 1.0:
            h = h * c["embed_scale"]
        ones = torch.ones_like(m)
        idx = ones.cumsum(dim=1)                       # 1..L
        pos = (m.cumsum(dim=1) - 1.0).clamp(min=0.0).long()
        # 因果 + key padding 的加性偏置 [1,1,L,L]
        causal = (idx[:, None, None, :] <= idx[:, None, :, None]).to(dt)
        keyok = m[:, None, None, :]
        bias = (1.0 - causal * keyok) * NEG
        coss = [F.embedding(pos, getattr(self, f"cos{i}")).unsqueeze(1) for i in range(len(set(c["thetas"])))]
        sins = [F.embedding(pos, getattr(self, f"sin{i}")).unsqueeze(1) for i in range(len(set(c["thetas"])))]
        for li, lp in enumerate(self.layer_params):
            P = lp.p
            ti = self.theta_idx[li]
            cos, sin = coss[ti], sins[ti]
            x = safe_rms(h, P["input_layernorm__weight"], self.eps_res, off)
            q = F.linear(x, P["self_attn__q_proj__weight"]).view(1, -1, nh, hd).transpose(1, 2)
            k = F.linear(x, P["self_attn__k_proj__weight"]).view(1, -1, nkv, hd).transpose(1, 2)
            v = F.linear(x, P["self_attn__v_proj__weight"]).view(1, -1, nkv, hd).transpose(1, 2)
            if "self_attn__q_norm__weight" in P:
                q = safe_rms(q, P["self_attn__q_norm__weight"], eps, off)
                k = safe_rms(k, P["self_attn__k_norm__weight"], eps, off)
            self._pr(f'L{li}.qk_in', torch.maximum(q.abs().max(), k.abs().max()))
            q = q * cos + rot_half(q) * sin
            k = k * cos + rot_half(k) * sin
            if rep > 1:
                k = torch.cat([k.unsqueeze(2)] * rep, dim=2).reshape(1, nh, -1, hd)
                v = torch.cat([v.unsqueeze(2)] * rep, dim=2).reshape(1, nh, -1, hd)
            s = torch.matmul(q * c["attn_scale"], k.transpose(-1, -2)) + bias
            self._pr(f'L{li}.scores', (s * (bias > -1.0)))
            a = torch.softmax(s, dim=-1)
            o = torch.matmul(a, v).transpose(1, 2).reshape(1, -1, nh * hd)
            self._pr(f'L{li}.attn_ctx', o)
            o = F.linear(o, P["self_attn__o_proj__weight"])
            self._pr(f'L{li}.o_proj_out', o)
            if self.gemma:
                o = safe_rms(o, P["post_attention_layernorm__weight"], eps, off)
                h = h + o
                self._pr(f'L{li}.resid_mid', h)
                x = safe_rms(h, P["pre_feedforward_layernorm__weight"], self.eps_res, off)
            else:
                h = h + o
                self._pr(f'L{li}.resid_mid', h)
                x = safe_rms(h, P["post_attention_layernorm__weight"], self.eps_res, off)
            g = self._act(F.linear(x, P["mlp__gate_proj__weight"])) * F.linear(x, P["mlp__up_proj__weight"])
            self._pr(f'L{li}.mlp_act', g)
            y = F.linear(g, P["mlp__down_proj__weight"])
            self._pr(f'L{li}.down_out', y)
            if self.gemma:
                y = safe_rms(y, P["post_feedforward_layernorm__weight"], eps, off)
            h = h + y
            self._pr(f'L{li}.resid', h)
        last = h[:, -1, :]
        z = safe_rms(last, self.hn, self.head_eps_res, off)
        lg = F.linear(z, self.fc_w, self.fc_b)
        return lg[:, 0:7], lg[:, 7:9], lg[:, 9:12]


def cfg_from_hf(bb_cfg_dir, family: str, n_layers: int) -> dict:
    """从 HF config.json 取出手写前向需要的超参。"""
    import json
    c = json.load(open(f"{bb_cfg_dir}/config.json"))
    c = c.get("text_config", c)
    H, nh, nkv = c["hidden_size"], c["num_attention_heads"], c["num_key_value_heads"]
    hd = c.get("head_dim", H // nh)
    if family == "gemma":
        lt = c["layer_types"][:n_layers]
        thetas = [c.get("rope_theta", 1e6) if t == "full_attention" else c.get("rope_local_base_freq", 1e4) for t in lt]
        return dict(family=family, H=H, nh=nh, nkv=nkv, hd=hd, n_layers=n_layers, eps=c["rms_norm_eps"],
                    thetas=thetas, attn_scale=c["query_pre_attn_scalar"] ** -0.5, embed_scale=math.sqrt(H),
                    norm_offset=1.0, act="gelu_tanh")
    return dict(family=family, H=H, nh=nh, nkv=nkv, hd=hd, n_layers=n_layers, eps=c["rms_norm_eps"],
                thetas=[float(c["rope_theta"])] * n_layers, attn_scale=hd ** -0.5, embed_scale=1.0,
                norm_offset=0.0, act="silu")
