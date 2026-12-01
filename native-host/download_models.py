#!/usr/bin/env python3
"""
Download GGUF model files for the Local LLM PDF Assistant.

Run this ONCE after installation:
    python download_models.py

Downloads quantised (Q4_K_M) GGUF models from Hugging Face into
native-host/models/.  After this, the extension works fully offline.
"""

import os
import sys
import urllib.request

MODELS_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "models")

MODELS = [
    {
        "filename": "llama-2-7b-chat.Q4_K_M.gguf",
        "url": "https://huggingface.co/TheBloke/Llama-2-7B-Chat-GGUF/resolve/main/llama-2-7b-chat.Q4_K_M.gguf",
        "size_hint": "~3.8 GB",
    },
    {
        "filename": "Qwen3-VL-8B-Instruct-Q4_K_M.gguf",
        "url": "https://huggingface.co/lmstudio-community/Qwen3-VL-8B-Instruct-GGUF/resolve/main/Qwen3-VL-8B-Instruct-Q4_K_M.gguf",
        "size_hint": "~5.0 GB",
    },
]


def download(url, dest, label):
    if os.path.isfile(dest):
        print(f"  ✓ Already exists: {label}")
        return

    print(f"  ↓ Downloading {label} ...")
    print(f"    {url}")
    tmp = dest + ".part"

    def progress(block, block_size, total):
        done = block * block_size
        if total > 0:
            pct = min(100, done * 100 // total)
            sys.stdout.write(f"\r    {done / 1e6:.0f} / {total / 1e6:.0f} MB  ({pct}%)")
        else:
            sys.stdout.write(f"\r    {done / 1e6:.0f} MB")
        sys.stdout.flush()

    try:
        urllib.request.urlretrieve(url, tmp, reporthook=progress)
        print()
        os.rename(tmp, dest)
        print(f"  ✓ Saved: {os.path.basename(dest)}")
    except Exception as e:
        print(f"\n  ✗ Failed: {e}")
        if os.path.isfile(tmp):
            os.unlink(tmp)
        raise


def main():
    os.makedirs(MODELS_DIR, exist_ok=True)
    print(f"Model directory: {MODELS_DIR}\n")

    for m in MODELS:
        download(m["url"], os.path.join(MODELS_DIR, m["filename"]),
                 f"{m['filename']} ({m['size_hint']})")

    print("\n✅ All models downloaded. The extension is ready to use offline.")


if __name__ == "__main__":
    main()
