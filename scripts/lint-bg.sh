#!/usr/bin/env bash
# 后台运行红线（规格 4.1 的 Forbidden）：静音音频保活、循环里的 beginBackgroundTask、project.yml 里 fetch / processing / remote-notification 之外的新 UIBackgroundModes 值（remote-notification：推送中继的静默唤醒，设计 18）、
# 位置 / VoIP 保活。用法：scripts/lint-bg.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 -I - <<'PY'
import re, glob, sys
fail = []

# 1. UIBackgroundModes：已有 audio（只用于录音）和 screen-capture；其余只允许 fetch、processing、remote-notification（静默推送只做「更早地查一次信箱」，不是保活）。
py = open("project.yml", encoding="utf-8").read()
m = re.search(r"^\s*UIBackgroundModes:\s*\[([^\]]*)\]", py, re.M)
if not m: fail.append("project.yml: UIBackgroundModes missing")
else:
    modes = [x.strip() for x in m.group(1).split(",") if x.strip()]
    for x in modes:
        if x not in ("audio", "screen-capture", "fetch", "processing", "remote-notification"): fail.append(f"project.yml: UIBackgroundModes value '{x}' is not allowed (only fetch, processing and remote-notification may be added)")
    for need in ("fetch", "processing"):
        if need not in modes: fail.append(f"project.yml: UIBackgroundModes lacks '{need}' (spec 4.3)")
    if not re.search(r"audio: recording only", py): fail.append("project.yml: missing the comment 'audio: recording only; never keep-alive'")
if "BGTaskSchedulerPermittedIdentifiers" not in py: fail.append("project.yml: BGTaskSchedulerPermittedIdentifiers missing")

# 2. 源码里的保活模式。
files = [f for d in ("App/Sources", "Shared", "Extensions", "Packages/HiKit/Sources", "Packages/ANetKit/Sources") for f in glob.glob(d + "/**/*.swift", recursive=True)]
for f in files:
    lines = open(f, encoding="utf-8").read().splitlines()
    for i, line in enumerate(lines, 1):
        code = line.split("//")[0]
        # 静音音频保活：AVAudioSession 只允许在录音相关文件里用（VoiceRecorder / Speech / ShowAndTell / SelfTest / 权限）。
        if re.search(r"silent|keep.?alive|keepAlive", code, re.I) and re.search(r"AVAudio|audioEngine|AVAudioPlayer", code):
            fail.append(f"{f}:{i}: silent-audio keep-alive pattern")
        if re.search(r"UIBackgroundModes|voip|CLLocationManager.*allowsBackgroundLocationUpdates|allowsBackgroundLocationUpdates\s*=\s*true", code, re.I) and "Info.plist" not in f:
            if re.search(r"allowsBackgroundLocationUpdates|\bvoip\b", code, re.I): fail.append(f"{f}:{i}: location / VoIP keep-alive")
        if re.search(r"beginBackgroundTask", code):
            # 循环里反复申请 = 链式保活。看前 8 行有没有 while / for / repeat / Timer / sleep 包着。
            ctx = "\n".join(lines[max(0, i - 9):i])
            if re.search(r"\b(while|repeat)\b|\bfor\s+\w+\s+in\b|Timer\.|scheduledTimer|Task\.sleep|asyncAfter", ctx):
                fail.append(f"{f}:{i}: beginBackgroundTask inside a loop or timer (chained background tasks)")
        if re.search(r"BGContinuedProcessingTaskRequest", code) and re.search(r"\b(while|repeat)\b", "\n".join(lines[max(0, i - 6):i])):
            fail.append(f"{f}:{i}: BGContinuedProcessingTaskRequest in a loop (permanent continued task)")
if fail:
    print("lint-bg: FAIL"); print("\n".join(fail)); sys.exit(1)
print(f"lint-bg: ok ({len(files)} files)")
PY
