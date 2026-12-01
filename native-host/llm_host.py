#!/usr/bin/env python3
"""
Native Messaging host for Local LLM PDF Assistant.

Launched automatically by Firefox via Native Messaging.
Loads GGUF models with llama-cpp-python and runs inference
entirely on the local device — no server, no internet, no LM Studio.

Communication: stdin/stdout using Native Messaging wire protocol
(4-byte little-endian length prefix + JSON).
"""

import json
import struct
import sys
import os
import re
from difflib import SequenceMatcher
import base64
import tempfile
import traceback

# ---------------------------------------------------------------------------
# Paths — models live next to this script in ./models/
# ---------------------------------------------------------------------------

HOST_DIR = os.path.dirname(os.path.abspath(__file__))
MODELS_DIR = os.path.join(HOST_DIR, "models")

LLAMA_MODEL_PATH = os.path.join(MODELS_DIR, "llama-2-7b-chat.Q4_K_M.gguf")
QWEN_MODEL_PATH  = os.path.join(MODELS_DIR, "Qwen3-VL-8B-Instruct-Q4_K_M.gguf")

# ---------------------------------------------------------------------------
# Lazy-loaded model singletons (loaded on first use, stay in memory)
# ---------------------------------------------------------------------------

_llama_model = None
_qwen_model  = None


def get_llama():
    global _llama_model
    if _llama_model is None:
        from llama_cpp import Llama
        _llama_model = Llama(
            model_path=LLAMA_MODEL_PATH,
            n_ctx=2048,
            n_threads=max(1, (os.cpu_count() or 4) // 2),
            verbose=False,
        )
    return _llama_model


def get_qwen():
    global _qwen_model
    if _qwen_model is None:
        from llama_cpp import Llama
        _qwen_model = Llama(
            model_path=QWEN_MODEL_PATH,
            n_ctx=4096,
            n_threads=max(1, (os.cpu_count() or 4) // 2),
            verbose=False,
        )
    return _qwen_model


# ---------------------------------------------------------------------------
# Native Messaging I/O
# ---------------------------------------------------------------------------

def read_message():
    """Read one message from stdin (Firefox → host)."""
    raw = sys.stdin.buffer.read(4)
    if not raw or len(raw) < 4:
        return None
    length = struct.unpack("<I", raw)[0]
    if length == 0:
        return None
    data = sys.stdin.buffer.read(length)
    return json.loads(data.decode("utf-8"))


def send_message(obj):
    """Write one message to stdout (host → Firefox)."""
    encoded = json.dumps(obj, ensure_ascii=False).encode("utf-8")
    sys.stdout.buffer.write(struct.pack("<I", len(encoded)))
    sys.stdout.buffer.write(encoded)
    sys.stdout.buffer.flush()


def clean_rewrite_output(text):
    cleaned = (text or "").strip()

    # Remove a common one-line preamble before the actual rewrite.
    lines = cleaned.splitlines()
    if len(lines) >= 2:
        first_line = lines[0].strip().lower()
        if (
            len(first_line) <= 140
            and any(keyword in first_line for keyword in ["corrected", "rewritten", "paraphrased", "grammar", "version"]) 
            and (":" in first_line or first_line.endswith("."))
        ):
            cleaned = "\n".join(lines[1:]).strip()

    # Remove inline labels like "Sure, here is the rewritten text: ..."
    cleaned = re.sub(
        r"^\s*(?:sure|certainly|of course)?[\s,]*"
        r"(?:here(?:\s+is|\s*'\s*s)?\s+)?"
        r"(?:the\s+)?(?:corrected|rewritten|paraphrased)\s+(?:text|version)\s*:\s*",
        "",
        cleaned,
        flags=re.IGNORECASE,
    )

    return cleaned.strip()


def text_similarity(a, b):
    return SequenceMatcher(None, (a or "").strip(), (b or "").strip()).ratio()


# ---------------------------------------------------------------------------
# Inference handlers
# ---------------------------------------------------------------------------

def handle_grammar(text, mode):
    if not os.path.isfile(LLAMA_MODEL_PATH):
        return "[ERROR] LLaMA model not found. Run install script first."

    if mode == "grammar":
        sys_prompt = (
            "You correct grammar, spelling and punctuation for English text. "
            "Keep the same meaning and tone. "
            "Return ONLY the corrected text. "
            "Do not include any preface like 'Sure', 'Here is', labels, quotes, or explanations."
        )
        temperature = 0.2
        max_tokens = 512
    else:
        sys_prompt = (
            "You are a professional paraphraser. Rewrite the text with noticeably different wording and sentence structure, "
            "while preserving the exact meaning and technical accuracy. "
            "Avoid copying phrases unless they are technical terms. "
            "Return ONLY the rewritten text with no preface, no labels, no quotes, and no explanations."
        )
        temperature = 0.55
        max_tokens = 700

    llm = get_llama()
    result = llm.create_chat_completion(
        messages=[
            {"role": "system", "content": sys_prompt},
            {"role": "user",   "content": text},
        ],
        max_tokens=max_tokens,
        temperature=temperature,
    )
    content = result["choices"][0]["message"]["content"]
    cleaned = clean_rewrite_output(content)

    # If paraphrase is too similar, retry once with a stronger instruction.
    if mode != "grammar" and text_similarity(text, cleaned) > 0.92:
        retry_prompt = (
            "Paraphrase the text again with clearly different wording and sentence structure, "
            "while preserving the exact meaning and all technical details. "
            "Do not summarize. Do not omit information. Output only the paraphrased text."
        )
        retry = llm.create_chat_completion(
            messages=[
                {"role": "system", "content": sys_prompt},
                {"role": "user", "content": text},
                {"role": "user", "content": retry_prompt},
            ],
            max_tokens=max_tokens,
            temperature=0.7,
        )
        cleaned_retry = clean_rewrite_output(retry["choices"][0]["message"]["content"])
        if text_similarity(text, cleaned_retry) < text_similarity(text, cleaned):
            cleaned = cleaned_retry

    return cleaned


def handle_chart(image_b64):
    if not os.path.isfile(QWEN_MODEL_PATH):
        return "[ERROR] Qwen model not found. Run install script first."

    analysis_prompt = (
        "You are an expert data analyst. Look at this chart / graph / diagram "
        "and give a concise explanation in plain English. "
        "Describe what the axes or labels represent (if visible), "
        "the overall trend, and 2-3 key insights. "
        "Do NOT talk about 'the image', just about the data."
    )

    # Ensure the data-URL prefix is present for llama-cpp-python
    if not image_b64.startswith("data:"):
        image_b64 = "data:image/png;base64," + image_b64

    llm = get_qwen()
    result = llm.create_chat_completion(
        messages=[
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": analysis_prompt},
                    {"type": "image_url", "image_url": {"url": image_b64}},
                ],
            }
        ],
        max_tokens=1024,
        temperature=0.1,
    )
    return result["choices"][0]["message"]["content"].strip()


def handle_custom_text(text, prompt):
    if not os.path.isfile(LLAMA_MODEL_PATH):
        return "[ERROR] LLaMA model not found. Run install script first."

    user_instruction = (prompt or "").strip()
    source_text = (text or "").strip()

    if not user_instruction:
        return "[ERROR] Custom prompt is empty."
    if not source_text:
        return "[ERROR] Selected text is empty."

    sys_prompt = (
        "You are a precise writing assistant. Follow the user's instruction using only the provided source text. "
        "Preserve factual meaning unless the user explicitly asks otherwise. "
        "Return only the final answer text without prefaces like 'Sure'."
    )

    llm = get_llama()
    result = llm.create_chat_completion(
        messages=[
            {"role": "system", "content": sys_prompt},
            {
                "role": "user",
                "content": (
                    "Instruction:\n"
                    f"{user_instruction}\n\n"
                    "Source text:\n"
                    f"{source_text}"
                ),
            },
        ],
        max_tokens=900,
        temperature=0.45,
    )
    content = result["choices"][0]["message"]["content"]
    return clean_rewrite_output(content)


# ---------------------------------------------------------------------------
# Main loop — runs for the lifetime of the Native Messaging connection
# ---------------------------------------------------------------------------

def main():
    while True:
        msg = read_message()
        if msg is None:
            break  # Firefox closed the port

        req_id = msg.get("id")
        action = msg.get("action", "")

        try:
            if action == "grammar":
                output = handle_grammar(msg.get("text", ""), msg.get("mode", "grammar"))
                send_message({"id": req_id, "output": output})

            elif action == "chart":
                summary = handle_chart(msg.get("image", ""))
                send_message({"id": req_id, "summary": summary})

            elif action == "custom_text":
                output = handle_custom_text(msg.get("text", ""), msg.get("prompt", ""))
                send_message({"id": req_id, "output": output})

            elif action == "health":
                send_message({
                    "id": req_id,
                    "status": "ok",
                    "llama_model": os.path.isfile(LLAMA_MODEL_PATH),
                    "qwen_model":  os.path.isfile(QWEN_MODEL_PATH),
                })

            else:
                send_message({"id": req_id, "error": f"Unknown action: {action}"})

        except Exception as e:
            traceback.print_exc(file=sys.stderr)
            send_message({"id": req_id, "error": str(e)})


if __name__ == "__main__":
    main()
