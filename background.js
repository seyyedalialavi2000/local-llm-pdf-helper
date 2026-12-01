// background.js
//
// Communicates with the local native host (llm_host.py) via
// Firefox Native Messaging.  No server, no HTTP — models run
// directly on the device.

// ------------------------------------
// Native Messaging connection
// ------------------------------------

const NATIVE_HOST = "llm_pdf_helper";     // must match the registered host name
let nativePort = null;
let pendingRequests = {};                  // id → { resolve, reject }
let nextRequestId = 1;

function connectNativeHost() {
  if (nativePort) return nativePort;

  nativePort = browser.runtime.connectNative(NATIVE_HOST);

  nativePort.onMessage.addListener((msg) => {
    const id = msg.id;
    if (id && pendingRequests[id]) {
      pendingRequests[id].resolve(msg);
      delete pendingRequests[id];
    }
  });

  nativePort.onDisconnect.addListener((p) => {
    const error = p.error || browser.runtime.lastError;
    console.error("[LLM PDF Assistant] Native host disconnected:", error);

    // Reject all pending requests
    for (const id of Object.keys(pendingRequests)) {
      pendingRequests[id].reject(
        new Error("Native host disconnected: " + (error ? error.message : "unknown"))
      );
    }
    pendingRequests = {};
    nativePort = null;
  });

  return nativePort;
}

/**
 * Send a request to the native host and return a Promise for the response.
 */
function sendNativeRequest(payload) {
  return new Promise((resolve, reject) => {
    const id = nextRequestId++;
    payload.id = id;
    pendingRequests[id] = { resolve, reject };

    try {
      const port = connectNativeHost();
      port.postMessage(payload);
    } catch (err) {
      delete pendingRequests[id];
      reject(err);
    }

    // Timeout after 5 minutes (model inference can be slow)
    setTimeout(() => {
      if (pendingRequests[id]) {
        pendingRequests[id].reject(new Error("Request timed out (5 min)"));
        delete pendingRequests[id];
      }
    }, 5 * 60 * 1000);
  });
}


// ------------------------------------
// Context menus
// ------------------------------------

browser.runtime.onInstalled.addListener(() => {
  createMenus();
});

function createMenus() {
  browser.contextMenus.removeAll().then(() => {
    browser.contextMenus.create({
      id: "llm-fix-grammar",
      title: "Fix grammar with LLM",
      contexts: ["all"]
    });

    browser.contextMenus.create({
      id: "llm-paraphrase",
      title: "Paraphrase with LLM",
      contexts: ["all"]
    });

    browser.contextMenus.create({
      id: "llm-analyze-chart",
      title: "Analyze chart / graph (Qwen)",
      contexts: ["all"]
    });

    browser.contextMenus.create({
      id: "llm-custom-prompt",
      title: "Custom prompt with LLM",
      contexts: ["all"]
    });
  });
}

// Also call once on load (for temporary add-on reloads)
createMenus();


// ------------------------------------
// Notifications helper
// ------------------------------------

function showSuggestionNotification(mode, suggestion) {
  const title =
    mode === "grammar"
      ? "Grammar suggestion"
      : mode === "paraphrase"
      ? "Paraphrase suggestion"
      : mode === "custom"
      ? "Custom prompt result"
      : "LLM result";

  const message =
    suggestion.length > 180
      ? suggestion.slice(0, 177) + "..."
      : suggestion;

  browser.notifications.create({
    type: "basic",
    title: title,
    message: message
  });
}


// ------------------------------------
// Context menu click handler
// ------------------------------------

browser.contextMenus.onClicked.addListener((info, tab) => {
  if (!tab || !tab.id) return;

  // 1) Chart analysis — start snipping overlay
  if (info.menuItemId === "llm-analyze-chart") {
    browser.tabs
      .sendMessage(tab.id, { type: "START_CHART_SNIP" })
      .catch((err) => {
        console.error("Could not start chart snip:", err);
      });
    return;
  }

  // 2) Custom prompt mode
  if (info.menuItemId === "llm-custom-prompt") {
    browser.tabs
      .executeScript(tab.id, {
        code: "window.getSelection().toString();"
      })
      .then((results) => {
        const selectedText = (results && results[0] ? results[0] : "").trim();
        if (!selectedText) {
          throw new Error("No selected text found. Please select text first.");
        }

        return browser.tabs
          .executeScript(tab.id, {
            code:
              "window.prompt('Enter your custom prompt for the selected text:', 'Rewrite this clearly and professionally.');"
          })
          .then((promptResults) => {
            const customPrompt = promptResults && promptResults[0] ? String(promptResults[0]).trim() : "";
            if (!customPrompt) {
              throw new Error("Custom prompt was cancelled or empty.");
            }

            return sendNativeRequest({
              action: "custom_text",
              text: selectedText,
              prompt: customPrompt
            }).then((data) => {
              const suggestion = data.output || data.error || "";

              browser.tabs
                .sendMessage(tab.id, {
                  type: "SHOW_LLM_RESULT",
                  mode: "custom",
                  original: selectedText,
                  suggestion: suggestion
                })
                .catch(() => {});

              showSuggestionNotification("custom", suggestion);
            });
          });
      })
      .catch((err) => {
        console.error("Error in custom prompt flow:", err);
        browser.tabs
          .sendMessage(tab.id, {
            type: "SHOW_LLM_ERROR",
            error: err.toString()
          })
          .catch(() => {});
      });
    return;
  }

  // 3) Text modes (grammar / paraphrase)
  const mode =
    info.menuItemId === "llm-fix-grammar" ? "grammar" : "paraphrase";

  browser.tabs
    .executeScript(tab.id, {
      code: "window.getSelection().toString();"
    })
    .then((results) => {
      const selectedText = (results && results[0] ? results[0] : "").trim();
      console.log("Selected text from page:", selectedText);

      if (!selectedText) {
        console.log("No selection found in page.");
        return;
      }

      // Send to native host (no HTTP, no server)
      return sendNativeRequest({
        action: "grammar",
        text: selectedText,
        mode: mode
      }).then((data) => {
        const suggestion = data.output || data.error || "";
        console.log("LLM suggestion:", suggestion);

        browser.tabs
          .sendMessage(tab.id, {
            type: "SHOW_LLM_RESULT",
            mode: mode,
            original: selectedText,
            suggestion: suggestion
          })
          .catch(() => {});

        showSuggestionNotification(mode, suggestion);
      });
    })
    .catch((err) => {
      console.error("Error getting selection or calling native host:", err);
      browser.tabs
        .sendMessage(tab.id, {
          type: "SHOW_LLM_ERROR",
          error: err.toString()
        })
        .catch(() => {});
    });
});


// ------------------------------------
// Chart snip → screenshot → Qwen (native)
// ------------------------------------

function cropDataUrlToRect(dataUrl, rect) {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => {
      try {
        const scale = rect.devicePixelRatio || 1;

        const sx = Math.max(0, Math.round(rect.x * scale));
        const sy = Math.max(0, Math.round(rect.y * scale));
        const sw = Math.max(
          1,
          Math.min(img.width - sx, Math.round(rect.width * scale))
        );
        const sh = Math.max(
          1,
          Math.min(img.height - sy, Math.round(rect.height * scale))
        );

        const canvas = document.createElement("canvas");
        canvas.width = sw;
        canvas.height = sh;

        const ctx = canvas.getContext("2d");
        ctx.drawImage(img, sx, sy, sw, sh, 0, 0, sw, sh);

        const cropped = canvas.toDataURL("image/png");
        resolve(cropped);
      } catch (e) {
        reject(e);
      }
    };
    img.onerror = (e) => reject(e);
    img.src = dataUrl;
  });
}

browser.runtime.onMessage.addListener((msg, sender) => {
  if (msg.type !== "CHART_SNIP_DONE") return;

  const rect = msg.rect;
  const tab = sender.tab;
  if (!tab || !rect) {
    console.error("CHART_SNIP_DONE without tab/rect");
    return;
  }

  console.log("[LLM PDF Assistant] Received snip rect from tab:", rect);

  browser.tabs
    .captureVisibleTab(tab.windowId, { format: "png" })
    .then((dataUrl) => cropDataUrlToRect(dataUrl, rect))
    .then((croppedDataUrl) => {
      console.log("[LLM PDF Assistant] Cropped image length:", croppedDataUrl.length);

      // Send to native host (no HTTP, no server)
      return sendNativeRequest({
        action: "chart",
        image: croppedDataUrl
      });
    })
    .then((data) => {
      const summary = data.summary || data.error || "No summary returned.";
      console.log("[LLM PDF Assistant] Chart summary:", summary);

      if (tab.id) {
        browser.tabs
          .sendMessage(tab.id, {
            type: "SHOW_CHART_SUMMARY",
            summary
          })
          .catch((err) => {
            console.error("Could not send chart summary to tab:", err);
          });
      }

      showSuggestionNotification("chart", summary);
    })
    .catch((err) => {
      console.error("Error handling chart snip:", err);
      if (tab.id) {
        browser.tabs
          .sendMessage(tab.id, {
            type: "SHOW_LLM_ERROR",
            error: err.toString()
          })
          .catch(() => {});
      }
    });
});


// ------------------------------------
// Toolbar button: open built-in pdf.js viewer
// ------------------------------------

browser.browserAction.onClicked.addListener((tab) => {
  if (!tab || !tab.url) return;

  const url = tab.url;
  const isHttp = url.startsWith("http:") || url.startsWith("https:");
  const looksLikePdf = /\.pdf(\?|#|$)/i.test(url);

  let viewerUrl = browser.runtime.getURL("pdfjs/web/viewer.html");

  if (isHttp && looksLikePdf) {
    viewerUrl += "?file=" + encodeURIComponent(url);
  }

  browser.tabs.create({ url: viewerUrl });
});
