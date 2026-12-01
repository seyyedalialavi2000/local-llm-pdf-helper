#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# install_mac.sh — macOS installer for Local LLM PDF Assistant
#
# What it does:
#   1. Creates a Python venv in native-host/.venv
#   2. Installs llama-cpp-python
#   3. Downloads the GGUF model files (~10 GB total)
#   4. Registers the Native Messaging host with Firefox
#   5. Installs the signed extension into Firefox
#
# Usage:
#   cd local-llm-pdf-helper
#   chmod +x install_mac.sh
#   ./install_mac.sh
#   ./install_mac.sh --update        # update host/extension, keep existing models
#   ./install_mac.sh --skip-models   # explicit: skip model download
# ============================================================================

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE_HOST_DIR="$SCRIPT_DIR/native-host"
INSTALL_BASE="$HOME/Library/Application Support/LocalLLMPDFAssistant"
HOST_DIR="$INSTALL_BASE/native-host"
VENV_DIR="$HOST_DIR/.venv"
HOST_SCRIPT="$HOST_DIR/llm_host.py"
HOST_LOG="$HOME/Library/Logs/local-llm-pdf-helper-host.log"
APP_ID="llm_pdf_helper"
EXT_ID="llm-pdf-helper@example.com"
SKIP_MODELS=0

print_usage() {
    echo "Usage:"
    echo "  ./install_mac.sh [--update] [--skip-models] [--help]"
    echo ""
    echo "Options:"
    echo "  --update       Update host + extension without downloading models again"
    echo "  --skip-models  Skip model download step"
    echo "  --help         Show this help message"
}

for arg in "$@"; do
    case "$arg" in
        --update)
            SKIP_MODELS=1
            ;;
        --skip-models)
            SKIP_MODELS=1
            ;;
        --help|-h)
            print_usage
            exit 0
            ;;
        *)
            echo "❌ Unknown option: $arg"
            echo ""
            print_usage
            exit 1
            ;;
    esac
done

echo "======================================"
echo " Local LLM PDF Assistant — macOS Setup"
echo "======================================"
echo ""
if [ "$SKIP_MODELS" -eq 1 ]; then
    echo "Mode: UPDATE (model download skipped)"
else
    echo "Mode: FULL INSTALL"
fi
echo ""

# ------------------------------------------------------------------
# 1. Check Python 3
# ------------------------------------------------------------------
if ! command -v python3 &>/dev/null; then
    echo "❌ python3 not found. Please install Python 3.10+ from https://python.org"
    exit 1
fi

PY_VER=$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')
echo "✓ Found Python $PY_VER"

# ------------------------------------------------------------------
# 1.5 Copy native host files to macOS-safe location
# ------------------------------------------------------------------
echo ""
echo "→ Preparing native host files in: $HOST_DIR"
mkdir -p "$INSTALL_BASE"
mkdir -p "$HOST_DIR"
mkdir -p "$HOST_DIR/models"

# Copy only required runtime source files (avoid re-copying multi-GB model files)
cp -f "$SOURCE_HOST_DIR/llm_host.py" "$HOST_DIR/llm_host.py"
cp -f "$SOURCE_HOST_DIR/download_models.py" "$HOST_DIR/download_models.py"
cp -f "$SOURCE_HOST_DIR/requirements.txt" "$HOST_DIR/requirements.txt"

# Reuse existing models from source path if present, without overwriting existing host models.
if [ -d "$SOURCE_HOST_DIR/models" ]; then
    for model_file in "$SOURCE_HOST_DIR/models"/*.gguf; do
        if [ -f "$model_file" ]; then
            cp -n "$model_file" "$HOST_DIR/models/" || true
        fi
    done
fi
echo "✓ Native host files ready"

# ------------------------------------------------------------------
# 2. Create venv & install llama-cpp-python
# ------------------------------------------------------------------
if [ ! -d "$VENV_DIR" ]; then
    echo ""
    echo "→ Creating Python virtual environment..."
    python3 -m venv "$VENV_DIR"
fi

echo "→ Installing llama-cpp-python (this may take a few minutes)..."
"$VENV_DIR/bin/pip" install --upgrade pip -q
"$VENV_DIR/bin/pip" install -r "$HOST_DIR/requirements.txt" -q
echo "✓ llama-cpp-python installed"

# ------------------------------------------------------------------
# 3. Download models
# ------------------------------------------------------------------
if [ "$SKIP_MODELS" -eq 1 ]; then
    echo ""
    echo "→ Skipping model download (--update/--skip-models enabled)"

    LLAMA_MODEL="$HOST_DIR/models/llama-2-7b-chat.Q4_K_M.gguf"
    QWEN_MODEL="$HOST_DIR/models/Qwen3-VL-8B-Instruct-Q4_K_M.gguf"
    if [ ! -f "$LLAMA_MODEL" ] || [ ! -f "$QWEN_MODEL" ]; then
        echo "⚠ Model files are missing in: $HOST_DIR/models"
        echo "  If this is a fresh install, run without --update to download models."
    fi
else
    echo ""
    echo "→ Downloading models (this will download ~10 GB on first run)..."
    "$VENV_DIR/bin/python" "$HOST_DIR/download_models.py"
fi

# ------------------------------------------------------------------
# 4. Create the launcher wrapper (uses the venv Python)
# ------------------------------------------------------------------
LAUNCHER="$HOST_DIR/llm_host_launcher.sh"
cat > "$LAUNCHER" << LAUNCHER_EOF
#!/usr/bin/env bash
set -euo pipefail
cd "$HOST_DIR"
exec "$VENV_DIR/bin/python" "$HOST_SCRIPT" 2>>"$HOST_LOG"
LAUNCHER_EOF
chmod +x "$LAUNCHER"
xattr -dr com.apple.quarantine "$HOST_DIR" 2>/dev/null || true
xattr -d com.apple.provenance "$LAUNCHER" 2>/dev/null || true
echo "✓ Created launcher: $LAUNCHER"

# ------------------------------------------------------------------
# 5. Register Native Messaging host manifest with Firefox
# ------------------------------------------------------------------
# Firefox looks for host manifests here on macOS:
NM_DIR="$HOME/Library/Application Support/Mozilla/NativeMessagingHosts"
mkdir -p "$NM_DIR"

NM_MANIFEST="$NM_DIR/$APP_ID.json"
cat > "$NM_MANIFEST" << NM_EOF
{
  "name": "$APP_ID",
  "description": "Local LLM inference host for PDF Assistant",
  "path": "$LAUNCHER",
  "type": "stdio",
  "allowed_extensions": ["$EXT_ID"]
}
NM_EOF

echo "✓ Registered native host: $NM_MANIFEST"

# ------------------------------------------------------------------
# 6. Verify signed extension
# ------------------------------------------------------------------
echo ""
SIGNED_XPI="$SCRIPT_DIR/llm-pdf-helper-signed.xpi"
if [ ! -f "$SIGNED_XPI" ]; then
    echo "❌ Signed extension not found: $SIGNED_XPI"
    echo "   Please ensure llm-pdf-helper-signed.xpi is in the same folder as this script."
    exit 1
fi
echo "✓ Found signed extension: $SIGNED_XPI"

# ------------------------------------------------------------------
# 7. Install .xpi into all Firefox profiles automatically
# ------------------------------------------------------------------
echo ""
echo "→ Installing signed extension into Firefox profiles..."

# The .xpi filename inside the extensions folder MUST be the extension ID
XPI_INSTALL_NAME="$EXT_ID.xpi"
INSTALLED=0

FIREFOX_PROFILES_DIR="$HOME/Library/Application Support/Firefox/Profiles"
if [ -d "$FIREFOX_PROFILES_DIR" ]; then
    for PROFILE_DIR in "$FIREFOX_PROFILES_DIR"/*/; do
        if [ -d "$PROFILE_DIR" ]; then
            EXT_DIR="$PROFILE_DIR/extensions"
            mkdir -p "$EXT_DIR"
            cp "$SIGNED_XPI" "$EXT_DIR/$XPI_INSTALL_NAME"
            echo "  ✓ Installed into: $(basename "$PROFILE_DIR")"
            INSTALLED=$((INSTALLED + 1))
        fi
    done
fi

if [ "$INSTALLED" -eq 0 ]; then
    echo "  ⚠ No Firefox profiles found. You can install manually:"
    echo "    Open Firefox → about:addons → gear ⚙ → Install Add-on From File"
    echo "    Select: $SIGNED_XPI"
else
    echo "✓ Extension installed into $INSTALLED Firefox profile(s)"
fi

# ------------------------------------------------------------------
# 8. Done
# ------------------------------------------------------------------
echo ""
echo "======================================"
echo " ✅ Installation complete!"
echo "======================================"
echo ""
echo "Host runtime paths:"
echo "  • Native host directory: $HOST_DIR"
echo "  • Native host log file: $HOST_LOG"
echo "  • Firefox host manifest: $NM_MANIFEST"
echo ""
echo "Next steps:"
echo "  1. Close Firefox completely if it's running"
echo "  2. Open Firefox"
echo "  3. You'll see a prompt to enable 'Local LLM PDF Assistant' — click Allow"
echo "  4. The extension is ready! Right-click any text or PDF to use it."
echo ""
echo "If needed, watch native host logs live with:"
echo "  tail -f \"$HOST_LOG\""
echo ""
echo "Everything runs 100% offline on your device."
echo "No server. No internet. No LM Studio."
echo ""
