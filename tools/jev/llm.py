"""DeepSeek（OpenAI 兼容 /chat/completions）的最小客户端。

密钥只从进程环境读取（DEEPSEEK_API_KEY / DEEPSEEK_BASE_URL），
运行方式: set -a; . ~/.config/anethi/secrets.env; set +a; python gen.py
绝不打印、记录或写盘；异常信息经过 scrub()，不会带出 header。
"""
from __future__ import annotations

import json
import os
import random
import re
import time

import httpx

GEN_MODEL = "deepseek-flash"
VERIFY_MODEL = "deepseek-v4-pro"


class LLMError(Exception):
    pass


def _env() -> tuple[str, str]:
    key = os.environ.get("DEEPSEEK_API_KEY", "")
    base = os.environ.get("DEEPSEEK_BASE_URL", "https://api.deepseek.com").rstrip("/")
    if not key:
        raise SystemExit("DEEPSEEK_API_KEY not in environment (source ~/.config/anethi/secrets.env first)")
    return key, base


def scrub(msg: str) -> str:
    key = os.environ.get("DEEPSEEK_API_KEY", "")
    if key:
        msg = msg.replace(key, "***")
    return re.sub(r"sk-[A-Za-z0-9]{8,}", "sk-***", msg)


class Client:
    def __init__(self, timeout: float = 240.0):
        self._key, self._base = _env()
        self._http = httpx.Client(timeout=timeout, limits=httpx.Limits(max_connections=64))

    def chat_json(self, model: str, messages: list[dict], *, temperature: float = 1.0,
                  top_p: float = 0.95, max_tokens: int = 6000, thinking: bool = False,
                  reasoning_effort: str | None = None, retries: int = 7) -> tuple[dict, dict]:
        """返回 (解析后的 JSON, usage)。重试：网络错误、429、5xx、非法 JSON。"""
        body: dict = {"model": model, "messages": messages, "temperature": temperature,
                      "top_p": top_p, "max_tokens": max_tokens,
                      "response_format": {"type": "json_object"}}
        if not thinking:
            body["thinking"] = {"type": "disabled"}
        elif reasoning_effort:
            body["reasoning_effort"] = reasoning_effort
        last = ""
        for attempt in range(retries):
            try:
                r = self._http.post(f"{self._base}/chat/completions", json=body,
                                    headers={"Authorization": f"Bearer {self._key}"})
                if r.status_code == 200:
                    d = r.json()
                    ch = d["choices"][0]
                    content = ch["message"].get("content") or ""
                    if ch.get("finish_reason") == "length":
                        last = "truncated"
                    else:
                        try:
                            return json.loads(content), d.get("usage", {})
                        except json.JSONDecodeError:
                            last = "bad json"
                else:
                    last = f"http {r.status_code}"
            except (httpx.HTTPError, KeyError, ValueError) as e:
                last = scrub(f"{type(e).__name__}")
            time.sleep(min(60.0, 2.0 ** attempt) * (0.5 + random.random()))
        raise LLMError(last)
