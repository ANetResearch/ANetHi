#!/usr/bin/env bash
# 图像服务密钥的防漏检查（文档 31 §3.5）。用法：scripts/lint-keys.sh；退出码 1 = 有违规。从不打印任何密钥值。
#  1. `HiGravitexKey` 只出现在 App/Sources/Cards/CardKey.swift 与 project.yml（以及本脚本）。
#  2. App/Sources/Cards/ 之外的 Swift 文件不得用 `Bundle.main.object(forInfoDictionaryKey:)` 读 `HiGravitex*`。
#  3. `"Bearer "` 在 Swift 源码里只出现在 GravitexClient.swift；已有的 DeepSeek 客户端（HiLLM/ChatClient.swift、HiAgent/Provider/DeepSeekProvider.swift）
#     与测试里的假 key 断言除外。
#  4. 卡片代码不得把密钥写进日志 / print / UserDefaults：Cards 目录里 `activeKey()` 只许出现在 CardKey.swift 与 CardPainterSession.swift。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 -I - <<'PY'
import glob, re, sys
fail = []
swift = [f for d in ("App", "Shared", "Extensions", "Packages") for f in glob.glob(d + "/**/*.swift", recursive=True) if "/.build/" not in f and "/build/" not in f]
others = [f for f in glob.glob("**/*", recursive=True) if f.endswith((".swift", ".yml", ".plist", ".xcconfig", ".sh", ".py", ".json", ".md")) and not f.startswith(("build/", "refs/", "artifacts/", "docs/")) and "/.build/" not in f]
# 1
for f in others:
    if f in ("App/Sources/Cards/CardKey.swift", "project.yml", "scripts/lint-keys.sh"): continue
    try: s = open(f, encoding="utf-8", errors="ignore").read()
    except (IsADirectoryError, FileNotFoundError): continue
    for i, line in enumerate(s.splitlines(), 1):
        if "HiGravitexKey" in line: fail.append(f"{f}:{i}: HiGravitexKey outside CardKey.swift / project.yml")
# 2
for f in swift:
    if f.startswith("App/Sources/Cards/"): continue
    for i, line in enumerate(open(f, encoding="utf-8").read().splitlines(), 1):
        if re.search(r'forInfoDictionaryKey:\s*"HiGravitex', line): fail.append(f"{f}:{i}: reads a HiGravitex Info.plist key outside App/Sources/Cards")
# 3
bearer_ok = {"Packages/HiKit/Sources/HiCore/Cards/GravitexClient.swift", "Packages/HiKit/Sources/HiLLM/ChatClient.swift", "Packages/HiKit/Sources/HiAgent/Provider/DeepSeekProvider.swift"}
for f in swift:
    if f in bearer_ok or "/Tests/" in f or f.startswith("ANetHiTests/"): continue
    for i, line in enumerate(open(f, encoding="utf-8").read().splitlines(), 1):
        if '"Bearer ' in line: fail.append(f"{f}:{i}: \"Bearer \" outside GravitexClient.swift")
# 4
for f in glob.glob("App/Sources/Cards/*.swift") + glob.glob("Packages/HiKit/Sources/*/Cards/*.swift"):
    s = open(f, encoding="utf-8").read()
    if f not in ("App/Sources/Cards/CardKey.swift", "App/Sources/Cards/CardPainterSession.swift") and "activeKey()" in s:
        fail.append(f"{f}: reads the active image key")
    for i, line in enumerate(s.splitlines(), 1):
        code = line.split("//")[0]
        if re.search(r"\b(print|NSLog|debugPrint)\(|Logger\(|\.(debug|info|notice|error|fault)\(", code) and re.search(r"\b(key|activeKey|Authorization|apiKey)\b", code, re.I):
            fail.append(f"{f}:{i}: a log line mentions the key")
        if re.search(r"UserDefaults", code) and re.search(r"set\((value|key|k)\b", code):
            fail.append(f"{f}:{i}: a key value may be written to UserDefaults")
if fail:
    print("lint-keys: FAIL"); print("\n".join(fail)); sys.exit(1)
print(f"lint-keys: ok ({len(swift)} Swift files)")
PY
