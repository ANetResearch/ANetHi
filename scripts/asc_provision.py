#!/usr/bin/env python3
"""用 App Store Connect API 建开发签名所需的一切（在 Mac 上运行，仅用标准库 + openssl）。

xcodebuild -allowProvisioningUpdates 配 API Key 时创建 App ID 会 "Authentication failed"，
所以这里直接调 ASC API：确保 Bundle ID、开启能力、用全部已注册设备 + 开发证书生成描述文件并安装。

App Group 标识符苹果没有提供 API，需在 developer.apple.com 手动创建并关联（见 docs/dev-setup.md）。

推送（docs/design/harness/18-push-and-continuation.md 7.2 第 1 步）：
  - chat.anet.hi 开启 PUSH_NOTIFICATIONS（aps-environment 要求）；通知服务扩展 chat.anet.hi.notify 只需要 App Groups，不需要推送能力。
  - 钥匙串共享组（keychain-access-groups）不是 ASC 的能力项：开发描述文件对显式 App ID 自带 `<TeamID>.*`，不需要额外步骤。
  - 新建 / 刷新 chat.anet.hi.notify 的开发描述文件（"ANetHi Dev chat.anet.hi.notify"，project.yml 里 PROVISIONING_PROFILE_SPECIFIER 用这个名字）；
    其余三个描述文件因为能力变了，也会重建。
  - 分发（App Store / TestFlight）描述文件不在这个脚本里。

用法：python3 asc_provision.py [--app-groups] [--no-push] [--register NAME UDID]
  --register    先注册一台设备（已注册则跳过），再生成包含它的描述文件
  --app-groups  在所有 App ID 上开启 APP_GROUPS（组本身要先在 developer.apple.com 手动关联）
  --no-push     不开启 PUSH_NOTIFICATIONS
环境变量：ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH
"""
import base64, json, os, subprocess, sys, time, urllib.request, urllib.error, uuid, plistlib

KEY_ID = os.environ.get("ASC_KEY_ID", "L53J28JTMM")
ISSUER = os.environ.get("ASC_ISSUER_ID", "725651f6-9ffd-48c9-97a1-94aba408ede6")
KEY_PATH = os.path.expanduser(os.environ.get("ASC_KEY_PATH", f"~/.appstoreconnect/private_keys/AuthKey_{KEY_ID}.p8"))
API = "https://api.appstoreconnect.apple.com/v1/"
TARGETS = [("chat.anet.hi", "ANet Hi"), ("chat.anet.hi.share", "ANet Hi Share"), ("chat.anet.hi.widgets", "ANet Hi Widgets"),
           ("chat.anet.hi.notify", "ANet Hi Notify")]
PUSH_IDS = {"chat.anet.hi"}          # only the app registers for remote notifications; the extensions run inside what the app's pushes start
PROFILE_DIR = os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles")


def b64(b: bytes) -> bytes:
    return base64.urlsafe_b64encode(b).rstrip(b"=")


def token() -> str:
    now = int(time.time())
    h = b64(json.dumps({"alg": "ES256", "kid": KEY_ID, "typ": "JWT"}).encode())
    p = b64(json.dumps({"iss": ISSUER, "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"}).encode())
    msg = h + b"." + p
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", KEY_PATH], input=msg, capture_output=True, check=True).stdout

    def read_int(b, i):
        assert b[i] == 0x02
        n = b[i + 1]
        return b[i + 2:i + 2 + n], i + 2 + n

    i = 2 if der[1] < 0x80 else 3
    r, i = read_int(der, i)
    s, _ = read_int(der, i)
    raw = r.lstrip(b"\0").rjust(32, b"\0") + s.lstrip(b"\0").rjust(32, b"\0")
    return (msg + b"." + b64(raw)).decode()


TOKEN = token()


def call(method: str, path: str, body=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body is not None else None)
    req.add_header("Authorization", "Bearer " + TOKEN)
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            data = r.read()
            return json.loads(data) if data else {}
    except urllib.error.HTTPError as e:
        raise SystemExit(f"{method} {path} -> {e.code}: {e.read().decode()[:600]}")


def ensure_bundle(identifier: str, name: str) -> str:
    found = call("GET", f"bundleIds?filter[identifier]={identifier}&limit=5")["data"]
    found = [b for b in found if b["attributes"]["identifier"] == identifier]
    if found:
        return found[0]["id"]
    d = call("POST", "bundleIds", {"data": {"type": "bundleIds", "attributes": {"identifier": identifier, "name": name, "platform": "IOS"}}})
    print("created bundleId", identifier)
    return d["data"]["id"]


def ensure_capability(bundle_id: str, cap: str):
    caps = call("GET", f"bundleIds/{bundle_id}/bundleIdCapabilities")["data"]
    if any(c["attributes"]["capabilityType"] == cap for c in caps):
        print("already enabled", cap, "on", bundle_id)
        return
    call("POST", "bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities", "attributes": {"capabilityType": cap},
                                                   "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_id}}}}})
    print("enabled", cap, "on", bundle_id)


def remove_local(name: str):
    """Deletes installed profiles called `name` (older runs of this script left them; Xcode may pick a stale one by name)."""
    for f in os.listdir(PROFILE_DIR):
        if not f.endswith(".mobileprovision"):
            continue
        path = os.path.join(PROFILE_DIR, f)
        r = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True)
        try:
            if r.returncode == 0 and plistlib.loads(r.stdout).get("Name") == name:
                os.remove(path)
                print("removed stale local profile", name, f)
        except Exception:
            pass


def main():
    app_groups = "--app-groups" in sys.argv
    push = "--no-push" not in sys.argv
    certs = [c for c in call("GET", "certificates?filter[certificateType]=DEVELOPMENT,IOS_DEVELOPMENT&limit=50")["data"]]
    if not certs:
        raise SystemExit("没有开发证书：先跑一次 xcodebuild -allowProvisioningUpdates（会自动创建 'Apple Development: Created via API'）")
    if "--register" in sys.argv:
        i = sys.argv.index("--register")
        dname, udid = sys.argv[i + 1], sys.argv[i + 2]
        known = call("GET", f"devices?filter[udid]={udid}&limit=5")["data"]
        if known:
            print("device already registered:", known[0]["attributes"]["name"], known[0]["attributes"]["status"])
        else:
            call("POST", "devices", {"data": {"type": "devices", "attributes": {"name": dname, "udid": udid, "platform": "IOS"}}})
            print("registered device", dname)
    devices = [d for d in call("GET", "devices?filter[platform]=IOS&filter[status]=ENABLED&limit=200")["data"]]
    print("certs:", [c["attributes"]["name"] for c in certs], "devices:", [d["attributes"]["name"] for d in devices])
    os.makedirs(PROFILE_DIR, exist_ok=True)
    for identifier, name in TARGETS:
        bid = ensure_bundle(identifier, name)
        if app_groups:
            ensure_capability(bid, "APP_GROUPS")
        if push and identifier in PUSH_IDS:
            ensure_capability(bid, "PUSH_NOTIFICATIONS")      # the profile below is rebuilt, so it carries aps-environment
        pname = f"ANetHi Dev {identifier}"
        for p in call("GET", f"profiles?filter[name]={urllib.parse.quote(pname)}&limit=20")["data"]:
            call("DELETE", f"profiles/{p['id']}")      # 设备/能力变化后重建
        d = call("POST", "profiles", {"data": {"type": "profiles", "attributes": {"name": pname, "profileType": "IOS_APP_DEVELOPMENT"},
                                               "relationships": {
                                                   "bundleId": {"data": {"type": "bundleIds", "id": bid}},
                                                   "certificates": {"data": [{"type": "certificates", "id": c["id"]} for c in certs]},
                                                   "devices": {"data": [{"type": "devices", "id": x["id"]} for x in devices]}}}})
        content = base64.b64decode(d["data"]["attributes"]["profileContent"])
        uid = d["data"]["attributes"]["uuid"]
        remove_local(pname)                          # Xcode picks a profile by name: stale copies of the same name must go
        with open(os.path.join(PROFILE_DIR, f"{uid}.mobileprovision"), "wb") as f:
            f.write(content)
        print("installed profile", pname, uid)


if __name__ == "__main__":
    import urllib.parse
    main()
