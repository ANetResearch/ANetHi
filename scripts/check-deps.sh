#!/usr/bin/env bash
# 依赖方向检查（规格 1.1 的 6 条规则）。grep 各 Package.swift 与源码里的 import 行。用法：scripts/check-deps.sh
#  1. ANetWire 只 import Foundation、CryptoKit。
#  2. ANetNode 不 import HiCore / HiAgent* / SwiftUI / UIKit / BackgroundTasks / UserNotifications。
#  3. ANetHiBridge 是 ANetKit 里唯一 import HiCore 的目标（含测试）。
#  4. HiAgentCore 只 import Foundation；HiAgent 不 import ANetKit 的任何模块。
#  5. BackgroundTasks 只出现在 App/Sources/Harness；UserNotifications 只出现在 App/Sources/Harness 和已有的 PermissionCoordinator.swift。
#  6. 扩展（Share / Widgets）不链接也不 import ANetKit / HiAgent / HiAgentCore。通知服务扩展（Extensions/Notify）只许 import ANetNotify
#     （ANetKit 里唯一的扩展可链接产品），也不 import HiAgent / HiAgentCore / ANetWire / ANetNode / ANetHiBridge。
#  7. ANetNotify 只 import Foundation、Security、ANetWire（测试另加 Testing）；ANetNode / ANetHiBridge 不 import ANetNotify。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 -I - <<'PY'
import re, glob, os, sys
fail = []

def imports(path):
    out = []
    for i, line in enumerate(open(path, encoding="utf-8"), 1):
        m = re.match(r"\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public\s+|internal\s+|package\s+)?import\s+(?:(?:struct|class|enum|protocol|func|var|let|typealias)\s+)?([A-Za-z_][A-Za-z0-9_]*)", line)
        if m: out.append((i, m.group(1)))
    return out

def swift_files(*dirs):
    return sorted(f for d in dirs for f in glob.glob(d + "/**/*.swift", recursive=True))

def check(files, allowed=None, banned=(), why=""):
    for f in files:
        for i, mod in imports(f):
            if allowed is not None and mod not in allowed and mod != "Testing" and mod != "XCTest":
                fail.append(f"{f}:{i}: import {mod} ({why}: only {sorted(allowed)})")
            if mod in banned:
                fail.append(f"{f}:{i}: import {mod} ({why})")

K = "Packages/ANetKit"
if os.path.isdir(K):
    check(swift_files(f"{K}/Sources/ANetWire"), allowed={"Foundation", "CryptoKit"}, why="rule 1")
    check(swift_files(f"{K}/Tests/ANetWireTests"), allowed={"Foundation", "CryptoKit", "ANetWire"}, why="rule 1 (tests)")
    banned2 = ("HiCore", "HiLLM", "HiAgent", "HiAgentCore", "SwiftUI", "UIKit", "BackgroundTasks", "UserNotifications", "ANetHiBridge")
    check(swift_files(f"{K}/Sources/ANetNode", f"{K}/Tests/ANetNodeTests", f"{K}/Tests/ANetInteropTests"), banned=banned2, why="rule 2")
    check(swift_files(f"{K}/Sources/ANetWire", f"{K}/Tests/ANetWireTests"), banned=("ANetNode", "ANetHiBridge", "HiCore"), why="rule 2 (layering)")
    check(swift_files(f"{K}/Sources/ANetHiBridge", f"{K}/Tests/ANetBridgeTests"), banned=("SwiftUI", "UIKit", "BackgroundTasks", "UserNotifications", "HiAgent", "HiAgentCore"), why="rule 3")
    # rule 7: what the Notification Service Extension links stays small and has no UI, no HiCore, no node.
    check(swift_files(f"{K}/Sources/ANetNotify"), allowed={"Foundation", "Security", "ANetWire"}, why="rule 7")
    check(swift_files(f"{K}/Tests/ANetNotifyTests"), allowed={"Foundation", "Security", "ANetWire", "ANetNotify"}, why="rule 7 (tests)")
    check(swift_files(f"{K}/Sources/ANetNode", f"{K}/Sources/ANetHiBridge", f"{K}/Sources/ANetWire"), banned=("ANetNotify",), why="rule 7 (layering)")
    # rule 3 / manifest: HiCore is a dependency of ANetHiBridge only.
    pk = open(f"{K}/Package.swift", encoding="utf-8").read()
    for m in re.finditer(r"\.(target|testTarget)\(\s*name:\s*\"(\w+)\"(.*?)\)(?=,\s*(?://[^\n]*)?\s*(?:\.|\]))", pk, re.S):
        name, body = m.group(2), m.group(3)
        if "HiCore" in body or '"HiKit"' in body:
            if name != "ANetHiBridge": fail.append(f"{K}/Package.swift: target {name} depends on HiKit/HiCore (rule 3)")
        if name == "ANetWire" and re.search(r"dependencies:\s*\[[^\]]+\]", body): fail.append(f"{K}/Package.swift: ANetWire must have no dependencies (rule 1)")
        if name == "ANetNode" and re.search(r"dependencies:\s*\[(?!\s*\"ANetWire\"\s*\])[^\]]+\]", body): fail.append(f"{K}/Package.swift: ANetNode may depend on ANetWire only (rule 2)")
else:
    fail.append("Packages/ANetKit missing")

H = "Packages/HiKit"
check(swift_files(f"{H}/Sources/HiAgentCore", f"{H}/Tests/HiAgentCoreTests"), allowed={"Foundation", "HiAgentCore"}, why="rule 4")
check(swift_files(f"{H}/Sources/HiAgent", f"{H}/Tests/HiAgentTests"), banned=("ANetWire", "ANetNode", "ANetHiBridge"), why="rule 4")
hk = open(f"{H}/Package.swift", encoding="utf-8").read()
m = re.search(r"\.target\(name:\s*\"HiAgentCore\"([^)]*)\)", hk)
if not m: fail.append(f"{H}/Package.swift: target HiAgentCore missing")
elif "dependencies" in m.group(1): fail.append(f"{H}/Package.swift: HiAgentCore must have no dependencies (rule 4)")
if re.search(r"ANet(Wire|Node|HiBridge|Kit)", hk): fail.append(f"{H}/Package.swift: HiKit must not reference ANetKit (rule 4)")

app = swift_files("App/Sources", "Shared", "Extensions", "Packages/HiKit/Sources", "Packages/HiDesign/Sources")
grand = {"App/Sources/Onboarding/PermissionCoordinator.swift",      # 已有：通知权限引导
         "App/Sources/Intent/ReminderScheduling.swift"}         # 意图 remind：用户明确要的本地提醒（规格 8.3）
for f in app:
    for i, mod in imports(f):
        in_harness = f.startswith("App/Sources/Harness/")
        if mod == "BackgroundTasks" and not in_harness: fail.append(f"{f}:{i}: import BackgroundTasks outside App/Sources/Harness (rule 5)")
        if mod == "UserNotifications" and not in_harness and f not in grand and not f.startswith("Extensions/Notify/"):
            fail.append(f"{f}:{i}: import UserNotifications outside App/Sources/Harness (rule 5)")
for f in swift_files("Extensions", "App/Sources/Intents/Shared"):
    for i, mod in imports(f):
        if mod in ("ANetWire", "ANetNode", "ANetHiBridge", "HiAgent", "HiAgentCore"): fail.append(f"{f}:{i}: extension imports {mod} (rule 6)")
        if mod == "ANetNotify" and not f.startswith("Extensions/Notify/"): fail.append(f"{f}:{i}: only the notification extension may import ANetNotify (rule 6)")
for f in swift_files("Packages/HiKit/Sources/HiCore"):
    for i, mod in imports(f):
        if mod in ("ANetWire", "ANetNode", "ANetHiBridge", "HiAgent", "HiAgentCore"): fail.append(f"{f}:{i}: HiCore imports {mod} (layering)")

# project.yml: Share / Widgets targets carry no ANetKit / HiAgent products.
py = open("project.yml", encoding="utf-8").read()
for tgt in ("HiShare", "HiWidgets"):
    m = re.search(r"^  %s:\n(.*?)(?=^  \w|\Z)" % tgt, py, re.S | re.M)
    if not m: fail.append(f"project.yml: target {tgt} not found"); continue
    if re.search(r"ANetNode|ANetWire|ANetHiBridge|ANetKit|HiAgent", m.group(1)): fail.append(f"project.yml: {tgt} links ANetKit/HiAgent (rule 6)")

m = re.search(r"^  ANetHiNotify:\n(.*?)(?=^  \w|^\w|\Z)", py, re.S | re.M)
if not m: fail.append("project.yml: target ANetHiNotify not found")
else:
    body = m.group(1)
    prods = re.findall(r"product:\s*(\w+)", body)
    if prods != ["ANetNotify"]: fail.append(f"project.yml: ANetHiNotify links {prods}, only ANetNotify is allowed (rule 6)")
    if re.search(r"target:\s*|HiAgent|HiCore|HiDesign", body): fail.append("project.yml: ANetHiNotify depends on more than ANetNotify (rule 6)")

if fail:
    print("check-deps: FAIL"); print("\n".join(fail)); sys.exit(1)
print("check-deps: ok")
PY
