"""Smart Turn v3 re-implemented in plain PyTorch (inference only), parameter names identical to the
upstream `SmartTurnV3Model` (HF WhisperEncoder + attention pooling + MLP head), so that
`inner.`-prefixed ONNX initializers map 1:1.

Why not import upstream train.py: it pulls in training/quantisation dependencies and a whole HF stack, and
we want a trace-friendly graph (explicit attention, no dynamic shapes) for Core ML. Parity against the
official fp32 ONNX is checked by `onnx_to_torch.py`.

Architecture (Whisper-Tiny encoder, chunk 8 s -> 800 mel frames -> 400 positions):
  conv1(80->384,k3,p1)+GELU, conv2(384->384,k3,s2,p1)+GELU, +embed_positions(400),
  4 x pre-LN block (6 heads, ffn 1536, GELU exact, k_proj without bias), final LayerNorm(eps 1e-5),
  attention pooling  softmax_t( Linear(384,256)-Tanh-Linear(256,1) ), weighted sum,
  classifier Linear(384,256)-LayerNorm-GELU-Linear(256,64)-GELU-Linear(64,1), sigmoid.
Upstream code: BSD-2-Clause, Copyright (c) 2024-2025 Daily (github.com/pipecat-ai/smart-turn).
"""
import torch
import torch.nn as nn
import torch.nn.functional as F

D, HEADS, FFN, LAYERS, T_IN, T_POS = 384, 6, 1536, 4, 800, 400


class Attn(nn.Module):
    def __init__(self):
        super().__init__()
        self.k_proj = nn.Linear(D, D, bias=False)
        self.v_proj = nn.Linear(D, D)
        self.q_proj = nn.Linear(D, D)
        self.out_proj = nn.Linear(D, D)

    def forward(self, x):
        b, t, _ = x.shape
        hd = D // HEADS
        q = self.q_proj(x).view(b, t, HEADS, hd).transpose(1, 2)
        k = self.k_proj(x).view(b, t, HEADS, hd).transpose(1, 2)
        v = self.v_proj(x).view(b, t, HEADS, hd).transpose(1, 2)
        a = torch.softmax((q * hd ** -0.5) @ k.transpose(-1, -2), dim=-1)
        return self.out_proj((a @ v).transpose(1, 2).reshape(b, t, D))


class Layer(nn.Module):
    def __init__(self):
        super().__init__()
        self.self_attn = Attn()
        self.self_attn_layer_norm = nn.LayerNorm(D)
        self.fc1 = nn.Linear(D, FFN)
        self.fc2 = nn.Linear(FFN, D)
        self.final_layer_norm = nn.LayerNorm(D)

    def forward(self, x):
        x = x + self.self_attn(self.self_attn_layer_norm(x))
        return x + self.fc2(F.gelu(self.fc1(self.final_layer_norm(x))))


class Encoder(nn.Module):
    def __init__(self):
        super().__init__()
        self.conv1 = nn.Conv1d(80, D, 3, padding=1)
        self.conv2 = nn.Conv1d(D, D, 3, stride=2, padding=1)
        self.embed_positions = nn.Embedding(T_POS, D)
        self.layers = nn.ModuleList([Layer() for _ in range(LAYERS)])
        self.layer_norm = nn.LayerNorm(D)

    def forward(self, feats):                       # [B, 80, 800]
        x = F.gelu(self.conv1(feats))
        x = F.gelu(self.conv2(x)).permute(0, 2, 1)  # [B, 400, 384]
        x = x + self.embed_positions.weight
        for l in self.layers:
            x = l(x)
        return self.layer_norm(x)


class SmartTurn(nn.Module):
    def __init__(self):
        super().__init__()
        self.encoder = Encoder()
        self.pool_attention = nn.Sequential(nn.Linear(D, 256), nn.Tanh(), nn.Linear(256, 1))
        self.classifier = nn.Sequential(nn.Linear(D, 256), nn.LayerNorm(256), nn.GELU(), nn.Dropout(0.1),
                                        nn.Linear(256, 64), nn.GELU(), nn.Linear(64, 1))

    def forward(self, feats):                       # -> [B, 1] probability of "turn complete"
        h = self.encoder(feats)
        w = torch.softmax(self.pool_attention(h), dim=1)
        pooled = (h * w).sum(dim=1)
        return torch.sigmoid(self.classifier(pooled))
