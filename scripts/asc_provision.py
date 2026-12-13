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

分发（App Store / TestFlight，scripts/mac.sh archive / testflight）：
  --distribution  确保一张 Apple Distribution 证书的私钥在签名钥匙串（anethi-signing）里：没有就在本机生成 RSA 私钥和 CSR，
                  经 API 签发证书并导入（私钥另存 ~/.config/anethi/signing/，0600，从不打印）；再为四个 bundle id 重建
                  "ANetHi AppStore <bundle id>"（IOS_APP_STORE）并安装。project.yml 的 Release 配置按这个名字取描述文件。
  --testflight [BUILD]  等 CFBundleVersion 为 BUILD（缺省取 project.yml 的 CURRENT_PROJECT_VERSION）的构建处理完，确保内部测试组
                  "ANet Hi Internal"（全部构建可见）并把构建加进去，打印内部测试状态。出口合规不在这里回答：缺合规信息时构建停在
                  MISSING_EXPORT_COMPLIANCE，由 owner 在 App Store Connect 回答。

用法：python3 asc_provision.py [--app-groups] [--no-push] [--register NAME UDID] | --distribution | --testflight [BUILD]
  --register    先注册一台设备（已注册则跳过），再生成包含它的描述文件
  --app-groups  在所有 App ID 上开启 APP_GROUPS（组本身要先在 developer.apple.com 手动关联）
  --no-push     不开启 PUSH_NOTIFICATIONS
环境变量：ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH
"""
import base64, hashlib, json, os, subprocess, sys, time, urllib.request, urllib.error, uuid, plistlib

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


KEYCHAIN = os.path.expanduser("~/Library/Keychains/anethi-signing.keychain-db")
KEYCHAIN_PASS = os.path.expanduser("~/.config/anethi/keychain-pass")
SIGNING_DIR = os.path.expanduser("~/.config/anethi/signing")
APP_BUNDLE = "chat.anet.hi"
INTERNAL_GROUP = "ANet Hi Internal"


def keychain_identities() -> str:
    return subprocess.run(["security", "find-identity", "-v", "-p", "codesigning", KEYCHAIN], capture_output=True, text=True).stdout


def install_profile(pname: str, d: dict):
    content = base64.b64decode(d["data"]["attributes"]["profileContent"])
    uid = d["data"]["attributes"]["uuid"]
    remove_local(pname)
    with open(os.path.join(PROFILE_DIR, f"{uid}.mobileprovision"), "wb") as f:
        f.write(content)
    print("installed profile", pname, uid)


def distribution_certificate() -> dict:
    """An Apple Distribution certificate whose private key is in the signing keychain; created (CSR from a new local key) if none."""
    certs = call("GET", "certificates?filter[certificateType]=DISTRIBUTION&limit=50")["data"]
    have = keychain_identities().upper()                      # one line per identity, with the certificate's SHA-1
    for c in certs:
        der = base64.b64decode(c["attributes"].get("certificateContent") or "")
        if der and hashlib.sha1(der).hexdigest().upper() in have:
            print("distribution certificate in the keychain:", c["attributes"]["name"], c["attributes"]["expirationDate"][:10])
            return c
    os.makedirs(SIGNING_DIR, mode=0o700, exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    key, csr, cer = (os.path.join(SIGNING_DIR, f"distribution-{stamp}.{x}") for x in ("key", "csr", "cer"))
    old = os.umask(0o077)
    try:
        subprocess.run(["openssl", "genrsa", "-out", key, "2048"], check=True, capture_output=True)
        subprocess.run(["openssl", "req", "-new", "-key", key, "-out", csr, "-subj", "/CN=ANet Hi Distribution/C=HK"], check=True, capture_output=True)
    finally:
        os.umask(old)
    d = call("POST", "certificates", {"data": {"type": "certificates", "attributes": {"certificateType": "DISTRIBUTION", "csrContent": open(csr).read()}}})
    with open(cer, "wb") as f:
        f.write(base64.b64decode(d["data"]["attributes"]["certificateContent"]))
    pw = open(KEYCHAIN_PASS).read().strip()
    subprocess.run(["security", "unlock-keychain", "-p", pw, KEYCHAIN], check=True, capture_output=True)
    subprocess.run(["security", "import", key, "-k", KEYCHAIN, "-t", "priv", "-f", "openssl", "-T", "/usr/bin/codesign", "-T", "/usr/bin/security"],
                   check=True, capture_output=True)
    subprocess.run(["security", "import", cer, "-k", KEYCHAIN, "-t", "cert", "-f", "x509"], check=True, capture_output=True)
    subprocess.run(["security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", pw, KEYCHAIN], check=True, capture_output=True)
    os.remove(csr)
    print("created distribution certificate", d["data"]["attributes"]["name"], d["data"]["attributes"]["expirationDate"][:10], "(key kept in", SIGNING_DIR + ")")
    return d["data"]


def distribution():
    cert = distribution_certificate()
    os.makedirs(PROFILE_DIR, exist_ok=True)
    for identifier, name in TARGETS:
        bid = ensure_bundle(identifier, name)
        pname = f"ANetHi AppStore {identifier}"
        for p in call("GET", f"profiles?filter[name]={urllib.parse.quote(pname)}&limit=20")["data"]:
            call("DELETE", f"profiles/{p['id']}")
        d = call("POST", "profiles", {"data": {"type": "profiles", "attributes": {"name": pname, "profileType": "IOS_APP_STORE"},
                                               "relationships": {
                                                   "bundleId": {"data": {"type": "bundleIds", "id": bid}},
                                                   "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}}})
        install_profile(pname, d)


def project_build() -> str:
    here = os.path.dirname(os.path.abspath(__file__))
    for line in open(os.path.join(here, "..", "project.yml")):
        if line.strip().startswith("CURRENT_PROJECT_VERSION:"):
            return line.split(":", 1)[1].strip().strip('"')
    raise SystemExit("no CURRENT_PROJECT_VERSION in project.yml")


def testflight(build_number: str):
    apps = call("GET", f"apps?filter[bundleId]={APP_BUNDLE}&limit=5")["data"]
    if not apps:
        raise SystemExit(f"no App Store Connect app for {APP_BUNDLE}")
    app = apps[0]["id"]
    build = None
    for _ in range(90):                                      # up to 45 minutes: the upload appears, then processes
        found = call("GET", f"builds?filter[app]={app}&filter[version]={build_number}&limit=5")["data"]
        if found:
            build = found[0]
            state = build["attributes"]["processingState"]
            if state != "PROCESSING":
                break
            print("build", build_number, "processing")
        else:
            print("build", build_number, "not yet visible")
        time.sleep(30)
    if build is None:
        raise SystemExit(f"build {build_number} did not appear in App Store Connect")
    state = build["attributes"]["processingState"]
    print("build", build_number, "processing state", state, "usesNonExemptEncryption", build["attributes"].get("usesNonExemptEncryption"))
    if state != "VALID":
        raise SystemExit(f"build {build_number} is {state}")
    groups = call("GET", f"betaGroups?filter[app]={app}&limit=50")["data"]
    group = next((g for g in groups if g["attributes"]["isInternalGroup"] and g["attributes"]["name"] == INTERNAL_GROUP), None)
    if group is None:
        group = call("POST", "betaGroups", {"data": {"type": "betaGroups", "attributes": {"name": INTERNAL_GROUP, "isInternalGroup": True,
                                                                                         "hasAccessToAllBuilds": True},
                                                     "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})["data"]
        print("created internal group", INTERNAL_GROUP)
    if not group["attributes"].get("hasAccessToAllBuilds"):
        call("POST", f"betaGroups/{group['id']}/relationships/builds", {"data": [{"type": "builds", "id": build["id"]}]})
        print("added build", build_number, "to", INTERNAL_GROUP)
    testers = call("GET", f"betaGroups/{group['id']}/betaTesters?limit=200")["data"]
    detail = call("GET", f"builds/{build['id']}/buildBetaDetail")["data"]["attributes"]
    print("internal group", INTERNAL_GROUP, "testers", len(testers), "internal build state", detail.get("internalBuildState"))


if __name__ == "__main__":
    import urllib.parse
    if "--distribution" in sys.argv:
        distribution()
    elif "--testflight" in sys.argv:
        i = sys.argv.index("--testflight")
        testflight(sys.argv[i + 1] if len(sys.argv) > i + 1 else project_build())
    else:
        main()
