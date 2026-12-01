<#
.SYNOPSIS
    Windows installer for Local LLM PDF Assistant

.DESCRIPTION
    1. Prepares native host runtime in a stable AppData location
    2. Creates/updates Python venv and installs llama-cpp-python
    3. Downloads GGUF models (unless -Update or -SkipModels)
    4. Registers Firefox Native Messaging host in HKCU registry
    5. Installs signed extension into Firefox profiles

.USAGE
    .\install_windows.ps1
    .\install_windows.ps1 -Update
    .\install_windows.ps1 -SkipModels
#>

[CmdletBinding()]
param(
    [switch]$Update,
    [switch]$SkipModels,
    [switch]$Help
)

$ErrorActionPreference = "Stop"

if ($Help) {
    Write-Host "Usage:" -ForegroundColor Cyan
    Write-Host "  .\install_windows.ps1 [-Update] [-SkipModels] [-Help]"
    Write-Host ""
    Write-Host "Options:" -ForegroundColor Cyan
    Write-Host "  -Update      Update host + extension without downloading models again"
    Write-Host "  -SkipModels  Skip model download step"
    Write-Host "  -Help        Show this help"
    exit 0
}

$skipModelDownload = $Update -or $SkipModels

$SCRIPT_DIR       = Split-Path -Parent $MyInvocation.MyCommand.Path
$SOURCE_HOST_DIR  = Join-Path $SCRIPT_DIR "native-host"
$INSTALL_BASE     = Join-Path $env:LOCALAPPDATA "LocalLLMPDFAssistant"
$HOST_DIR         = Join-Path $INSTALL_BASE "native-host"
$VENV_DIR         = Join-Path $HOST_DIR ".venv"
$HOST_SCRIPT      = Join-Path $HOST_DIR "llm_host.py"
$LOG_DIR          = Join-Path $INSTALL_BASE "logs"
$HOST_LOG         = Join-Path $LOG_DIR "local-llm-pdf-helper-host.log"
$APP_ID           = "llm_pdf_helper"
$EXT_ID           = "llm-pdf-helper@example.com"

Write-Host ""
Write-Host "======================================" -ForegroundColor Cyan
Write-Host " Local LLM PDF Assistant — Windows Setup" -ForegroundColor Cyan
Write-Host "======================================" -ForegroundColor Cyan
Write-Host ""
if ($skipModelDownload) {
    Write-Host "Mode: UPDATE (model download skipped)" -ForegroundColor Yellow
} else {
    Write-Host "Mode: FULL INSTALL" -ForegroundColor Yellow
}
Write-Host ""

# ------------------------------------------------------------------
# 1. Check Python 3
# ------------------------------------------------------------------
$pythonInvoke = $null
$pythonLabel = $null

try {
    $ver = & python --version 2>&1
    if ($LASTEXITCODE -eq 0 -and $ver -match "Python 3") {
        $pythonInvoke = { param($args) & python @args }
        $pythonLabel = "python"
    }
} catch {}

if (-not $pythonInvoke) {
    try {
        $ver = & python3 --version 2>&1
        if ($LASTEXITCODE -eq 0 -and $ver -match "Python 3") {
            $pythonInvoke = { param($args) & python3 @args }
            $pythonLabel = "python3"
        }
    } catch {}
}

if (-not $pythonInvoke) {
    try {
        $ver = & py -3 --version 2>&1
        if ($LASTEXITCODE -eq 0 -and $ver -match "Python 3") {
            $pythonInvoke = { param($args) & py -3 @args }
            $pythonLabel = "py -3"
        }
    } catch {}
}

if (-not $pythonInvoke) {
    Write-Host "❌ Python 3 not found. Install from https://python.org" -ForegroundColor Red
    exit 1
}

Write-Host "✓ Found Python via '$pythonLabel'" -ForegroundColor Green

# ------------------------------------------------------------------
# 1.5 Prepare native host files in stable AppData location
# ------------------------------------------------------------------
Write-Host ""
Write-Host "→ Preparing native host files in: $HOST_DIR"
New-Item -ItemType Directory -Path $HOST_DIR -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $HOST_DIR "models") -Force | Out-Null
New-Item -ItemType Directory -Path $LOG_DIR -Force | Out-Null

Copy-Item (Join-Path $SOURCE_HOST_DIR "llm_host.py") (Join-Path $HOST_DIR "llm_host.py") -Force
Copy-Item (Join-Path $SOURCE_HOST_DIR "download_models.py") (Join-Path $HOST_DIR "download_models.py") -Force
Copy-Item (Join-Path $SOURCE_HOST_DIR "requirements.txt") (Join-Path $HOST_DIR "requirements.txt") -Force

$sourceModelsDir = Join-Path $SOURCE_HOST_DIR "models"
if (Test-Path $sourceModelsDir) {
    Get-ChildItem -Path $sourceModelsDir -Filter *.gguf -File -ErrorAction SilentlyContinue | ForEach-Object {
        $dest = Join-Path (Join-Path $HOST_DIR "models") $_.Name
        if (-not (Test-Path $dest)) {
            Copy-Item $_.FullName $dest
        }
    }
}

if (-not (Test-Path $HOST_LOG)) {
    New-Item -ItemType File -Path $HOST_LOG -Force | Out-Null
}

Write-Host "✓ Native host files ready" -ForegroundColor Green

# ------------------------------------------------------------------
# 2. Create venv & install llama-cpp-python
# ------------------------------------------------------------------
if (-not (Test-Path $VENV_DIR)) {
    Write-Host ""
    Write-Host "→ Creating Python virtual environment..."
    & $pythonInvoke @("-m", "venv", $VENV_DIR)
}

$pipExe    = Join-Path $VENV_DIR "Scripts\pip.exe"
$pythonExe = Join-Path $VENV_DIR "Scripts\python.exe"

if (-not (Test-Path $pythonExe)) {
    Write-Host "❌ Python venv executable not found: $pythonExe" -ForegroundColor Red
    exit 1
}

Write-Host "→ Installing llama-cpp-python (may take several minutes)..."
& $pipExe install --upgrade pip -q
& $pipExe install -r (Join-Path $HOST_DIR "requirements.txt") -q
Write-Host "✓ llama-cpp-python installed" -ForegroundColor Green

# ------------------------------------------------------------------
# 3. Download models
# ------------------------------------------------------------------
if ($skipModelDownload) {
    Write-Host ""
    Write-Host "→ Skipping model download (-Update / -SkipModels enabled)"

    $llamaModel = Join-Path $HOST_DIR "models\llama-2-7b-chat.Q4_K_M.gguf"
    $qwenModel  = Join-Path $HOST_DIR "models\Qwen3-VL-8B-Instruct-Q4_K_M.gguf"
    if ((-not (Test-Path $llamaModel)) -or (-not (Test-Path $qwenModel))) {
        Write-Host "⚠ Model files are missing in: $(Join-Path $HOST_DIR 'models')" -ForegroundColor Yellow
        Write-Host "  If this is a fresh install, run without -Update." -ForegroundColor Yellow
    }
} else {
    Write-Host ""
    Write-Host "→ Downloading models (~10 GB on first run)..."
    & $pythonExe (Join-Path $HOST_DIR "download_models.py")
}

# ------------------------------------------------------------------
# 4. Create launcher batch file
# ------------------------------------------------------------------
$launcherBat = Join-Path $HOST_DIR "llm_host_launcher.bat"
@"
@echo off
cd /d "$HOST_DIR"
"$pythonExe" "$HOST_SCRIPT" 2>>"$HOST_LOG"
"@ | Set-Content -Path $launcherBat -Encoding ASCII

Write-Host "✓ Created launcher: $launcherBat" -ForegroundColor Green

# ------------------------------------------------------------------
# 5. Register Native Messaging host with Firefox
# ------------------------------------------------------------------
$nmManifestPath = Join-Path $HOST_DIR "$APP_ID.json"

$nmManifest = @{
    name               = $APP_ID
    description        = "Local LLM inference host for PDF Assistant"
    path               = $launcherBat
    type               = "stdio"
    allowed_extensions = @($EXT_ID)
} | ConvertTo-Json -Depth 3

$nmManifest | Set-Content -Path $nmManifestPath -Encoding UTF8
Write-Host "✓ Created native host manifest: $nmManifestPath" -ForegroundColor Green

$regPath = "HKCU:\Software\Mozilla\NativeMessagingHosts\$APP_ID"
if (-not (Test-Path $regPath)) {
    New-Item -Path $regPath -Force | Out-Null
}
Set-Item -Path $regPath -Value $nmManifestPath
Write-Host "✓ Registered in Windows Registry: $regPath" -ForegroundColor Green

# ------------------------------------------------------------------
# 6. Verify signed extension
# ------------------------------------------------------------------
Write-Host ""
$signedXpi = Join-Path $SCRIPT_DIR "llm-pdf-helper-signed.xpi"
if (-not (Test-Path $signedXpi)) {
    Write-Host "❌ Signed extension not found: $signedXpi" -ForegroundColor Red
    Write-Host "   Please ensure llm-pdf-helper-signed.xpi is in the same folder as this script."
    exit 1
}
Write-Host "✓ Found signed extension: $signedXpi" -ForegroundColor Green

# ------------------------------------------------------------------
# 7. Install .xpi into all Firefox profiles
# ------------------------------------------------------------------
Write-Host ""
Write-Host "→ Installing signed extension into Firefox profiles..."

$xpiInstallName = "$EXT_ID.xpi"
$installed = 0

$firefoxProfilesDir = Join-Path $env:APPDATA "Mozilla\Firefox\Profiles"
if (Test-Path $firefoxProfilesDir) {
    Get-ChildItem -Directory $firefoxProfilesDir | ForEach-Object {
        $extDir = Join-Path $_.FullName "extensions"
        if (-not (Test-Path $extDir)) {
            New-Item -ItemType Directory -Path $extDir -Force | Out-Null
        }

        Copy-Item $signedXpi (Join-Path $extDir $xpiInstallName) -Force
        Write-Host "  ✓ Installed into: $($_.Name)" -ForegroundColor Green
        $installed++
    }
}

if ($installed -eq 0) {
    Write-Host "  ⚠ No Firefox profiles found." -ForegroundColor Yellow
    Write-Host "    Install manually: about:addons → gear → Install Add-on From File"
    Write-Host "    Select: $signedXpi"
} else {
    Write-Host "✓ Extension installed into $installed Firefox profile(s)" -ForegroundColor Green
}

# ------------------------------------------------------------------
# 8. Done
# ------------------------------------------------------------------
Write-Host ""
Write-Host "======================================" -ForegroundColor Cyan
Write-Host " ✅ Installation complete!" -ForegroundColor Cyan
Write-Host "======================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Host runtime paths:" -ForegroundColor Yellow
Write-Host "  • Native host directory: $HOST_DIR"
Write-Host "  • Native host log file: $HOST_LOG"
Write-Host "  • Firefox host manifest: $nmManifestPath"
Write-Host ""
Write-Host "Next steps:" -ForegroundColor Yellow
Write-Host "  1. Close Firefox completely if it's running"
Write-Host "  2. Open Firefox"
Write-Host "  3. You'll see a prompt to enable 'Local LLM PDF Assistant' — click Allow"
Write-Host "  4. The extension is ready! Right-click any text or PDF to use it."
Write-Host ""
Write-Host "If needed, watch native host logs live with:" -ForegroundColor Yellow
Write-Host "  Get-Content -Path \"$HOST_LOG\" -Wait"
Write-Host ""
Write-Host "Everything runs 100% offline on your device." -ForegroundColor Green
Write-Host "No server. No internet. No LM Studio." -ForegroundColor Green
Write-Host ""
