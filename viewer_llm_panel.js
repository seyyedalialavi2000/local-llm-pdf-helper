// viewer_llm_panel.js

// This file runs inside pdfjs/web/viewer.html (moz-extension page)

console.log("[LLM PDF Assistant] viewer_llm_panel loaded on", window.location.href);


// -----------------------------
// Floating result / info panel
// -----------------------------

function getOrCreatePanel() {
  let panel = document.getElementById("llm-pdf-helper-panel");
  if (!panel) {
    panel = document.createElement("div");
    panel.id = "llm-pdf-helper-panel";

    Object.assign(panel.style, {
      position: "fixed",
      right: "20px",
      bottom: "20px",
      zIndex: "999999",
      width: "340px",
      maxHeight: "320px",
      overflow: "auto",
      background: "white",
      color: "#000",
      border: "1px solid #ccc",
      borderRadius: "8px",
      padding: "8px",
      fontSize: "13px",
      fontFamily: "sans-serif",
      boxShadow: "0 2px 8px rgba(0,0,0,0.2)"
    });

    document.body.appendChild(panel);
  }
  return panel;
}


// --- DOM helpers (safe, no innerHTML) ---

function clearPanel(panel) {
  while (panel.firstChild) panel.firstChild.remove();
}

function el(tag, styles, text) {
  const node = document.createElement(tag);
  if (styles) Object.assign(node.style, styles);
  if (text !== undefined) node.textContent = text;
  return node;
}

function makeHeader(panel, titleText) {
  const row = el("div", { display: "flex", justifyContent: "space-between", alignItems: "center", marginBottom: "4px" });
  row.appendChild(el("strong", null, titleText));
  const btn = el("button", { border: "none", background: "transparent", cursor: "pointer" }, "✕");
  btn.addEventListener("click", () => panel.remove());
  row.appendChild(btn);
  return row;
}

function modeLabel(mode) {
  if (mode === "grammar") return "Fix grammar";
  if (mode === "paraphrase") return "Paraphrase";
  if (mode === "custom") return "Custom prompt";
  return mode || "LLM";
}


// -----------------------------
// Chart snipping overlay
// -----------------------------

let snipOverlay = null;
let snipBox = null;
let snipStart = null;

function startChartSnip() {
  if (snipOverlay) return; // already active

  snipOverlay = document.createElement("div");
  Object.assign(snipOverlay.style, {
    position: "fixed",
    inset: "0",
    background: "rgba(0,0,0,0.05)",
    cursor: "crosshair",
    zIndex: "1000000"
  });

  snipOverlay.addEventListener("mousedown", onSnipMouseDown);
  document.body.appendChild(snipOverlay);

  // Show small info in panel
  const panel = getOrCreatePanel();
  clearPanel(panel);
  panel.appendChild(makeHeader(panel, "Chart snipping"));
  panel.appendChild(el("div", { fontSize: "12px" }, "Drag a rectangle around the chart or graph you want to analyze."));

  console.log("[LLM PDF Assistant] Chart snip started");
}

function stopChartSnip() {
  if (snipOverlay) {
    snipOverlay.removeEventListener("mousedown", onSnipMouseDown);
    snipOverlay.remove();
    snipOverlay = null;
  }
  if (snipBox) {
    snipBox.remove();
    snipBox = null;
  }
  snipStart = null;
}

function onSnipMouseDown(e) {
  e.preventDefault();
  snipStart = { x: e.clientX, y: e.clientY };

  snipBox = document.createElement("div");
  Object.assign(snipBox.style, {
    position: "fixed",
    border: "2px dashed #007acc",
    background: "rgba(255,255,255,0.3)",
    left: snipStart.x + "px",
    top: snipStart.y + "px",
    width: "0px",
    height: "0px",
    zIndex: "1000001"
  });

  snipOverlay.appendChild(snipBox);

  snipOverlay.addEventListener("mousemove", onSnipMouseMove);
  snipOverlay.addEventListener("mouseup", onSnipMouseUp);
}

function onSnipMouseMove(e) {
  if (!snipStart || !snipBox) return;

  const x1 = Math.min(snipStart.x, e.clientX);
  const y1 = Math.min(snipStart.y, e.clientY);
  const x2 = Math.max(snipStart.x, e.clientX);
  const y2 = Math.max(snipStart.y, e.clientY);

  snipBox.style.left = x1 + "px";
  snipBox.style.top = y1 + "px";
  snipBox.style.width = (x2 - x1) + "px";
  snipBox.style.height = (y2 - y1) + "px";
}

function onSnipMouseUp(e) {
  snipOverlay.removeEventListener("mousemove", onSnipMouseMove);
  snipOverlay.removeEventListener("mouseup", onSnipMouseUp);

  if (!snipStart || !snipBox) {
    stopChartSnip();
    return;
  }

  const rect = snipBox.getBoundingClientRect();
  const result = {
    x: rect.left,
    y: rect.top,
    width: rect.width,
    height: rect.height,
    devicePixelRatio: window.devicePixelRatio || 1
  };

  console.log("[LLM PDF Assistant] Chart snip rect:", result);

  // Let background handle screenshot + Qwen
  browser.runtime
    .sendMessage({
      type: "CHART_SNIP_DONE",
      rect: result
    })
    .catch(() => {});

  // Show quick "processing" message
  const panel = getOrCreatePanel();
  clearPanel(panel);
  panel.appendChild(makeHeader(panel, "Analyzing chart..."));
  panel.appendChild(el("div", { fontSize: "12px" }, "Sending selected region to the local Qwen backend."));

  stopChartSnip();
}


// -----------------------------
// Handle messages from background.js
// -----------------------------

browser.runtime.onMessage.addListener((msg) => {
  console.log("[LLM PDF Assistant] viewer_llm_panel got message:", msg);

  // Start snipping overlay
  if (msg.type === "START_CHART_SNIP") {
    startChartSnip();
    return;
  }

  const panel = getOrCreatePanel();

  if (msg.type === "SHOW_LLM_RESULT") {
    clearPanel(panel);

    panel.appendChild(makeHeader(panel, "Mode: " + modeLabel(msg.mode)));

    panel.appendChild(el("div", { marginBottom: "4px" }));
    panel.lastChild.appendChild(el("strong", null, "Original text:"));

    const origPre = el("pre", { whiteSpace: "pre-wrap", margin: "0 0 8px 0", color: "#000" });
    origPre.textContent = msg.original;
    panel.appendChild(origPre);

    panel.appendChild(el("div", { marginBottom: "4px" }));
    panel.lastChild.appendChild(el("strong", null, "Suggestion:"));

    const sugPre = el("pre", { whiteSpace: "pre-wrap", margin: "0 0 8px 0", color: "#000" });
    sugPre.id = "llm-suggestion";
    sugPre.textContent = msg.suggestion;
    panel.appendChild(sugPre);

    const copyBtn = el("button", { padding: "4px 8px", cursor: "pointer" }, "Copy suggestion");
    copyBtn.addEventListener("click", () => {
      navigator.clipboard.writeText(sugPre.textContent);
    });
    panel.appendChild(copyBtn);
  }

  if (msg.type === "SHOW_CHART_SUMMARY") {
    clearPanel(panel);

    panel.appendChild(makeHeader(panel, "Chart summary (Qwen)"));

    const summaryDiv = el("div", { fontSize: "13px", whiteSpace: "pre-wrap" });
    summaryDiv.textContent = msg.summary;
    panel.appendChild(summaryDiv);
  }

  if (msg.type === "SHOW_LLM_ERROR") {
    clearPanel(panel);

    panel.appendChild(makeHeader(panel, "LLM Error"));

    const errDiv = el("div", { color: "red", whiteSpace: "pre-wrap" });
    errDiv.textContent = msg.error;
    panel.appendChild(errDiv);
  }
});
