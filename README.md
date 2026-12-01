# Local LLM PDF Assistant

A Firefox extension for correcting grammar, paraphrasing selected text, and applying custom writing prompts to webpages and PDFs. A Python native messaging host runs GGUF language models locally using `llama-cpp-python`; no hosted inference API or API key is required.

The project also includes a PDF.js viewer and an experimental chart analysis action using Qwen3-VL.

## Features

- **Grammar correction** and **paraphrasing** with LLaMA 2 7B Chat (Q4_K_M).
- **Custom prompts** applied to selected text.
- **PDF viewer** bundled with the extension.
- **Experimental chart analysis:** select a rectangular region and send it to the local Qwen3-VL model.

> Chart analysis is a work in progress. The current downloader fetches the Qwen language model only, and the host does not configure a vision projector or multimodal chat handler. Downloading the model alone does not establish working image analysis.

## Requirements

- Desktop Firefox **140 or newer**, as specified in `manifest.json`.
- **Python 3.10+**, available as `python3` on macOS, or `python`, `python3`, or `py -3` on Windows.
- macOS or Windows for the supplied installers. Linux and Android installation are not covered by these scripts.
- Internet access for dependencies and model downloads during setup.
- Approximately **10 GB for model downloads**, plus space for Python dependencies and temporary downloads. Keep additional space available if copying existing models from the source folder.
- Enough available memory to load the models and their context buffers. **16 GB system RAM is a practical starting point**, not a tested minimum; requirements and speed depend on hardware and which models are loaded.
- A C/C++ build toolchain if `llama-cpp-python` needs to compile locally.

## Installation

### 1. Download the project and signed extension

Download the repository using **Code → Download ZIP**, then extract it. Alternatively, clone your copy of the repository:

```bash
git clone https://github.com/YOUR_USERNAME/local-llm-pdf-helper.git
cd local-llm-pdf-helper
```

Replace `YOUR_USERNAME` with the repository owner's GitHub username.

Download **`llm-pdf-helper-signed.xpi`** from the repository's GitHub Releases and put it in the project root, next to `manifest.json` and the installers:

```text
local-llm-pdf-helper/
├── install_mac.sh
├── install_windows.ps1
├── llm-pdf-helper-signed.xpi
├── manifest.json
└── native-host/
```

**A source ZIP or Git clone does not include the signed XPI**, because `.gitignore` excludes `*.xpi`. The maintainer must upload this file as a release asset. Both installers require it; if no signed release is available yet, the standard installation cannot be completed.

Open Firefox at least once to create a profile, then close it completely before running the installer. The installers copy the extension into every Firefox profile they find in the standard profile directory.

### 2. Run the installer

#### macOS

In Terminal, change to the extracted or cloned project folder, then run:

```bash
python3 --version
bash install_mac.sh
```

If installation fails while compiling `llama-cpp-python`, install Apple's Command Line Tools with `xcode-select --install`, then retry after their installation finishes.

#### Windows

Install Python with **Add Python to PATH** enabled. Open PowerShell in the project folder and run:

```powershell
python --version
.\install_windows.ps1
```

If PowerShell blocks the script, allow scripts for the current terminal session and retry:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\install_windows.ps1
```

If dependency compilation fails, install Visual Studio Build Tools with the **Desktop development with C++** workload and CMake support, then retry from a new terminal.

### 3. Enable the extension in Firefox

1. Reopen Firefox and approve the extension if prompted.
2. Open `about:addons` and confirm **Local LLM PDF Assistant** is enabled.
3. If it is missing, use the gear menu → **Install Add-on From File…** and select `llm-pdf-helper-signed.xpi`. Approve the installation.
4. Open a normal webpage, select a short English sentence, and right-click → **Fix grammar with LLM**.

The first request loads the model and can take considerably longer than later requests. Loading time and generation speed depend on your computer.

### What gets installed

The installers copy the Python host into a stable, per-user runtime folder, create a virtual environment there, install dependencies, download models, register the `llm_pdf_helper` native messaging host, and copy the signed extension into Firefox profiles. They do **not** build or sign an extension from the current source.

| Item | macOS | Windows |
| --- | --- | --- |
| Runtime folder | `~/Library/Application Support/LocalLLMPDFAssistant/native-host/` | `%LOCALAPPDATA%\LocalLLMPDFAssistant\native-host\` |
| Models | `models/` inside the runtime folder | `models\` inside the runtime folder |
| Host log | `~/Library/Logs/local-llm-pdf-helper-host.log` | `%LOCALAPPDATA%\LocalLLMPDFAssistant\logs\local-llm-pdf-helper-host.log` |
| Firefox registration | `~/Library/Application Support/Mozilla/NativeMessagingHosts/llm_pdf_helper.json` | `HKCU\Software\Mozilla\NativeMessagingHosts\llm_pdf_helper` |

Downloaded model filenames:

```text
llama-2-7b-chat.Q4_K_M.gguf
Qwen3-VL-8B-Instruct-Q4_K_M.gguf
```

## Usage

- **Rewrite text:** select text on a webpage, right-click, and choose **Fix grammar with LLM**, **Paraphrase with LLM**, or **Custom prompt with LLM**.
- **Read a PDF:** open a PDF URL and click the extension's toolbar button to open the bundled PDF.js viewer. Select text and use the context menu.
- **Try chart analysis:** choose **Analyze chart / graph (Qwen)** and drag over a chart. This feature has the vision setup limitation described above.

Results appear in the extension's result panel or notification, depending on the page. Firefox restricts extension access to some pages, including internal browser pages; use an ordinary webpage for the initial test.

## Updating

Download the updated source and matching signed XPI, place the XPI in the project root, close Firefox, and run:

```bash
# macOS
bash install_mac.sh --update
```

```powershell
# Windows
.\install_windows.ps1 -Update
```

Update mode refreshes the host and extension and skips model downloads. It still runs dependency installation, which may need internet access. `--skip-models` on macOS and `-SkipModels` on Windows also skip downloads; use these only when the runtime already contains the required models.

## Troubleshooting

| Problem | What to check |
| --- | --- |
| Signed extension not found | Put `llm-pdf-helper-signed.xpi` beside the installer before running it. |
| Extension absent after installation | Install the signed XPI manually through `about:addons`. |
| Native host connection error | Rerun the installer for the current user, restart Firefox, and inspect the host log. |
| Model not found or download interrupted | Rerun the full installer without the update/skip flags. Existing completed model files are skipped. |
| Python dependency installation fails | Read the terminal error and check Python, compiler, and CMake availability. |
| First response is slow or memory runs out | Allow time for model loading, close memory-heavy applications, and start with a short selection. |
| Chart analysis errors or ignores the chart | The current host lacks the complete Qwen vision configuration; see the limitation above. |
| Source edits do not appear in Firefox | The installer uses the supplied signed XPI, not the JavaScript source files. Rebuild and sign a matching extension for distribution. |

Inspect logs with:

```bash
# macOS
tail -f "$HOME/Library/Logs/local-llm-pdf-helper-host.log"
```

```powershell
# Windows
Get-Content "$env:LOCALAPPDATA\LocalLLMPDFAssistant\logs\local-llm-pdf-helper-host.log" -Wait
```

## Architecture and privacy

```text
Firefox extension → Firefox Native Messaging → Python host → llama-cpp-python → local GGUF models
```

Selected text and chart captures are passed to the local host for inference. No cloud inference service is configured in the host. Setup downloads packages and models; browsing remote webpages and PDFs still uses the network. The extension requests broad webpage and file access, plus native messaging, tabs, context menus, and notifications; see `manifest.json` for the exact permissions.

## Project structure

```text
├── manifest.json                 # Extension metadata and permissions
├── background.js                 # Context menus and native messaging client
├── content_script.js             # Webpage result interface
├── viewer_llm_panel.js            # PDF viewer result panel and chart selection
├── pdfjs/                        # Bundled PDF.js viewer and assets
├── wllama/                       # Bundled browser inference assets
├── native-host/
│   ├── llm_host.py                # Local inference and native messaging protocol
│   ├── download_models.py         # GGUF download URLs and filenames
│   └── requirements.txt           # Python dependencies
├── install_mac.sh
└── install_windows.ps1
```

## Publishing this project on GitHub

1. Create an empty GitHub repository named `local-llm-pdf-helper` without initializing a README.
2. From this project folder, run the following, replacing `YOUR_USERNAME`:

   ```bash
   git init
   git branch -M main
   git add .
   git status
   git commit -m "Initial project and installation documentation"
   git remote add origin https://github.com/YOUR_USERNAME/local-llm-pdf-helper.git
   git push -u origin main
   ```

3. Create a GitHub Release and attach `llm-pdf-helper-signed.xpi` as a release asset. Use a signed package built from the same source revision you publish.
4. Replace the clone URL placeholder in this README with the real repository URL.

Before committing, review the staged files. `.gitignore` excludes models, virtual environments, generated native-host launchers, logs, and extension packages. Keep model downloads out of Git; the installer downloads them separately.

For source testing, Firefox's `about:debugging#/runtime/this-firefox` → **Load Temporary Add-on…** can load the root `manifest.json`. Temporary loading does not install Python dependencies or register the native host, and it lasts only for the browser session.

## Licensing

This repository does not currently include a license for the original project code. Add a `LICENSE` file with your chosen terms before presenting it as licensed open-source software.

Bundled third-party components and downloaded models retain their own license terms. PDF.js includes its license in `pdfjs/LICENSE`; review the respective model repositories referenced in `native-host/download_models.py` and the terms for other bundled dependencies before redistribution. Model weights are downloaded separately and are not included in Git.
