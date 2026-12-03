"""Fetch the pinned official artefacts into $TURN_HOME (default /data60T/anethi-turn).

  python download.py [--no-data]

Layout: $TURN_HOME/art/<model files>, $TURN_HOME/src/smart-turn (git, pinned), HF_HOME for the dataset.
"""
import argparse, os, subprocess, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import pins

HOME = Path(os.environ.get("TURN_HOME", "/data60T/anethi-turn"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-data", action="store_true")
    ap.add_argument("--fallback", action="store_true", help="use the v3.1 test set")
    a = ap.parse_args()
    from huggingface_hub import hf_hub_download, snapshot_download
    art = HOME / "art"; art.mkdir(parents=True, exist_ok=True)
    for f in pins.MODEL_FILES:
        p = hf_hub_download(pins.MODEL_REPO, f, revision=pins.MODEL_REV, local_dir=art)
        print("model", p)
    src = HOME / "src" / "smart-turn"
    if not src.exists():
        src.parent.mkdir(parents=True, exist_ok=True)
        subprocess.check_call(["git", "clone", "-q", pins.CODE_REPO, str(src)])
    subprocess.check_call(["git", "-C", str(src), "checkout", "-q", pins.CODE_REV])
    print("code", src, pins.CODE_REV)
    if not a.no_data:
        repo, rev = ((pins.DATA_FALLBACK_REPO, pins.DATA_FALLBACK_REV) if a.fallback
                     else (pins.DATA_REPO, pins.DATA_REV))
        p = snapshot_download(repo, repo_type="dataset", revision=rev, max_workers=4)
        print("data", p)


if __name__ == "__main__":
    main()
