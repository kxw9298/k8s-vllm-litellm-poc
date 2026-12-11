"""Copy a Hugging Face model snapshot into GCS, once.

Idempotent: exits early if gs://$BUCKET/$PREFIX/_SUCCESS exists. Writes _SOURCE.json with the
resolved commit SHA so every run is traceable, then _SUCCESS last (vLLM pods wait for it).
Auth to GCS comes from Workload Identity (no keys).
"""

import json
import os
import pathlib
import sys
import time

from google.cloud import storage
from google.cloud.storage import transfer_manager
from huggingface_hub import HfApi, snapshot_download

MODEL_ID = os.environ["MODEL_ID"]
REVISION = os.environ.get("MODEL_REVISION", "main")
BUCKET = os.environ["BUCKET"]
PREFIX = os.environ["PREFIX"].strip("/")
TOKEN = os.environ.get("HF_TOKEN") or None
LOCAL = pathlib.Path(os.environ.get("WORK_DIR", "/work")) / "model"

# Safetensors + configs/tokenizer only. Pickle formats (.bin/.pt/.pth) can execute code on load.
IGNORE = ["*.bin", "*.pt", "*.pth", "*.gguf", "*.onnx", "*.h5", "*.msgpack", "original/*", ".gitattributes"]


def log(msg: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def main() -> int:
    bucket = storage.Client().bucket(BUCKET)
    marker = bucket.blob(f"{PREFIX}/_SUCCESS")
    if marker.exists():
        log(f"gs://{BUCKET}/{PREFIX} already populated ({marker.download_as_text().strip()}); nothing to do.")
        return 0

    info = HfApi(token=TOKEN).model_info(MODEL_ID, revision=REVISION)
    log(f"Resolved {MODEL_ID}@{REVISION} -> commit {info.sha}")
    if REVISION != info.sha:
        log(f"Tip: set model_revision = \"{info.sha}\" to pin this exact snapshot.")

    t0 = time.time()
    snapshot_download(
        repo_id=MODEL_ID,
        revision=info.sha,
        local_dir=str(LOCAL),
        token=TOKEN,
        ignore_patterns=IGNORE,
        max_workers=8,
    )
    files = sorted(
        str(p.relative_to(LOCAL))
        for p in LOCAL.rglob("*")
        if p.is_file() and ".cache" not in p.relative_to(LOCAL).parts
    )
    size_gb = sum((LOCAL / f).stat().st_size for f in files) / 1e9
    log(f"Downloaded {len(files)} files, {size_gb:.1f} GB in {time.time() - t0:.0f}s")
    if not any(f.endswith(".safetensors") for f in files):
        log("ERROR: no .safetensors files found; the Run:ai streamer needs safetensors.")
        return 1

    t1 = time.time()
    results = transfer_manager.upload_many_from_filenames(
        bucket,
        files,
        source_directory=str(LOCAL),
        blob_name_prefix=f"{PREFIX}/",
        max_workers=8,
        worker_type=transfer_manager.THREAD,
    )
    failed = [(f, r) for f, r in zip(files, results) if isinstance(r, Exception)]
    if failed:
        for f, err in failed:
            log(f"upload failed: {f}: {err}")
        return 1
    log(f"Uploaded to gs://{BUCKET}/{PREFIX}/ in {time.time() - t1:.0f}s")

    bucket.blob(f"{PREFIX}/_SOURCE.json").upload_from_string(
        json.dumps({"model_id": MODEL_ID, "requested_revision": REVISION, "commit": info.sha,
                    "files": len(files), "size_gb": round(size_gb, 2)}, indent=2),
        content_type="application/json",
    )
    marker.upload_from_string(info.sha)  # written last: the signal vLLM waits for
    log("Done.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
