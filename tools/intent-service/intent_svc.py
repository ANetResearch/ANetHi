"""intent_svc.py - HiIntent v2 (the model shipped in ANet Hi) as an ANet capability backend.

    POST /classify  {"text": "...", "via"?: "...", "stage"?: "...", "agents"?: "..."}
        -> {"mode", "p", "acted_on", "probs", "where", "affirm", "model", "ms"}
    GET  /health

The anet daemon (`modules.service`) calls this program on a Unix domain socket with a bearer token
(argument 2). Properties kept on purpose, as in ANet's deploy/examples/service-files/adapter.py:

  * It listens on the Unix socket only, never on a TCP port (the unit also sets PrivateNetwork).
  * It writes no file and logs nothing about a call: the text stays in memory for the request only.
  * A busy model answers 429 with Retry-After, which the daemon turns into UNAVAILABLE / busy.

Bundle (argument 3): model.pt (cfg + weights), jev.json, tokenizer.json, handlm.py, serialize.py.
Device: env HI_INTENT_DEVICE (default "cpu"; e.g. "cuda:2"). Threads on CPU: HI_INTENT_THREADS (default 4).

usage: intent_svc.py SOCKET TOKEN_FILE BUNDLE_DIR
"""
import hmac
import json
import math
import os
import socket
import socketserver
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler

MAX_BODY = 8192
TEXT_MAX_CHARS = 1000
MODES = ["note", "remind", "recall", "chat", "task", "reply", "app"]
SAFER = ["recall", "chat", "note", "remind", "reply", "app", "task"]   # spec 8.2: earlier is safer
DESCRIPTION = {
    "note": "keep it as a note", "remind": "set a reminder", "recall": "answer from the owner's memory",
    "chat": "talk / answer a question", "task": "start an agent task", "reply": "answer what is on screen (approval / agent question)",
    "app": "a command for the app itself",
}


class Model:
    def __init__(self, bundle, device, threads):
        sys.path.insert(0, bundle)
        import numpy as np
        import torch
        from tokenizers import Tokenizer
        from handlm import HandLM
        import serialize as ser
        self.np, self.torch, self.ser = np, torch, ser
        torch.set_num_threads(threads)
        self.j = json.load(open(os.path.join(bundle, "jev.json")))
        self.tok = Tokenizer.from_file(os.path.join(bundle, "tokenizer.json"))
        ck = torch.load(os.path.join(bundle, "model.pt"), map_location="cpu", weights_only=False)
        cfg = dict(ck["cfg"])
        cfg["alpha"] = self.j.get("residual_scale", 1.0)
        self.device = torch.device(device)
        self.m = HandLM(cfg, ck["base_sd"], ck["head_sd"], self.j["norm_eps"]).eval().to(self.device)
        self.heads = {h["name"]: h for h in self.j["heads"]}
        self.lock = threading.Lock()
        self.classify({"text": "warm up"})

    def encode(self, body):
        j = self.j
        ids = self.tok.encode(body, add_special_tokens=False).ids
        room = j["max_len"] - len(j["prefix_ids"]) - len(j["suffix_ids"])
        if len(ids) > room:
            ids = ids[:64] + ids[-(room - 64):]
        return j["prefix_ids"] + ids + j["suffix_ids"]

    def softmax(self, x, t):
        x = [v / t for v in x]
        m = max(x)
        e = [math.exp(v - m) for v in x]
        s = sum(e)
        return [v / s for v in e]

    def classify(self, args):
        np, torch = self.np, self.torch
        stage = args.get("stage", "none")
        ctx = {"via": args.get("via", "typed"), "stage": stage, "stage_age": "now" if stage != "none" else "old",
               "last": "none", "last_age": "old", "agents": args.get("agents", "phone"),
               "att": [], "ocr": "", "scene": [], "link": "", "text": args["text"]}
        bad = self.ser.validate(ctx)
        if bad:
            raise ValueError("bad_args")
        ids = self.encode(self.ser.serialize(ctx))
        L = next((s for s in self.j["shapes"] if s >= len(ids)), self.j["shapes"][-1])
        ids = ids[-L:]
        a = np.full((1, L), self.j["pad_id"], dtype=np.int64)
        msk = np.zeros((1, L), dtype=np.int64)
        a[0, L - len(ids):] = ids
        msk[0, L - len(ids):] = 1
        t0 = time.perf_counter()
        with self.lock, torch.inference_mode():
            out = self.m(torch.from_numpy(a).to(self.device), torch.from_numpy(msk).to(self.device))
            out = [o.float().cpu().reshape(-1).tolist() for o in out]
        ms = (time.perf_counter() - t0) * 1000
        lg = dict(zip(("mode", "where", "affirm"), out))
        pr = {n: dict(zip(h["labels"], self.softmax(lg[n], h["temperature"]))) for n, h in self.heads.items()}
        # The phone's policy (spec 8.2): reply only when something is on screen to answer; below the mode's
        # threshold, the safer of the top two.
        p = dict(pr["mode"])
        if stage == "none":
            p["reply"] = 0.0
            s = sum(p.values())
            p = {k: v / s for k, v in p.items()}
        order = sorted(MODES, key=lambda m: -p[m])
        top, second = order[0], order[1]
        if p[top] >= self.j["thresholds"][top]:
            mode, acted = top, "top"
        else:
            mode, acted = min((top, second), key=SAFER.index), "safer"
        r = lambda d: {k: round(v, 4) for k, v in d.items()}
        return {"mode": mode, "meaning": DESCRIPTION[mode], "p": round(p[mode], 4), "acted_on": acted,
                "probs": r(p), "where": r(pr["where"]), "affirm": r(pr["affirm"]),
                "model": "hi-intent-v2 (Gemma-3-270M, 10 layers)", "ms": round(ms, 2)}


ALLOWED = {"text", "via", "stage", "agents"}


def make_handler(token, model, gate):
    class H(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def _send(self, code, obj, extra=None):
            body = json.dumps(obj, ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            for k, v in (extra or {}).items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body)

        def _authorized(self):
            got = self.headers.get("Authorization", "")
            return hmac.compare_digest(got.encode(), ("Bearer " + token).encode())

        def do_GET(self):
            if self.path == "/health" and self._authorized():
                return self._send(200, {"status": "ok", "device": str(model.device)})
            self._send(404, {"error": "not_found"})

        def do_POST(self):
            if not self._authorized():
                return self._send(401, {"error": "unauthorized"})
            if self.path != "/classify":
                return self._send(404, {"error": "not_found"})
            try:
                n = int(self.headers.get("Content-Length", ""))
            except ValueError:
                return self._send(400, {"error": "bad_request"})
            if n < 0 or n > MAX_BODY:
                return self._send(413, {"error": "too_large"})
            try:
                args = json.loads(self.rfile.read(n))
                if not isinstance(args, dict) or set(args) - ALLOWED:
                    raise ValueError
                text = args.get("text")
                if not isinstance(text, str) or not text.strip():
                    raise ValueError
                if any(k in args and not isinstance(args[k], str) for k in ("via", "stage", "agents")):
                    raise ValueError
            except Exception:
                return self._send(400, {"error": "bad_args"})
            if len(text) > TEXT_MAX_CHARS:
                return self._send(400, {"error": "text_too_long"})
            if not gate.acquire(blocking=False):
                return self._send(429, {"error": "busy"}, {"Retry-After": "2"})
            try:
                return self._send(200, model.classify(args))
            except ValueError:
                return self._send(400, {"error": "bad_args"})
            except Exception:
                return self._send(500, {"error": "backend_failed"})
            finally:
                gate.release()

        def log_message(self, *a):
            pass

    return H


class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    sock, token_file, bundle = sys.argv[1:]
    token = open(token_file).read().strip()
    model = Model(bundle, os.environ.get("HI_INTENT_DEVICE", "cpu"), int(os.environ.get("HI_INTENT_THREADS", "4")))
    gate = threading.BoundedSemaphore(int(os.environ.get("HI_INTENT_QUEUE", "8")))
    try:
        os.unlink(sock)
    except FileNotFoundError:
        pass
    srv = Server(sock, make_handler(token, model, gate))
    os.chmod(sock, 0o600)
    srv.serve_forever()


if __name__ == "__main__":
    main()
