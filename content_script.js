// content_script.js

// Just to verify the script is loaded on this page:
console.log("[LLM PDF Assistant] content_script loaded on", window.location.href);

// Create or reuse the floating result panel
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

// Listen for messages from background.js
browser.runtime.onMessage.addListener((msg) => {
  console.log("[LLM PDF Assistant] content_script got message:", msg);

  const panel = getOrCreatePanel();

  if (msg.type === "SHOW_LLM_RESULT") {
    clearPanel(panel);

    panel.appendChild(makeHeader(panel, "Mode: " + modeLabel(msg.mode)));

    panel.appendChild(el("div", { marginBottom: "4px" }));
    panel.lastChild.appendChild(el("strong", null, "Original text:"));

    const origPre = el("pre", { whiteSpace: "pre-wrap", margin: "0 0 8px 0" });
    origPre.textContent = msg.original;
    panel.appendChild(origPre);

    panel.appendChild(el("div", { marginBottom: "4px" }));
    panel.lastChild.appendChild(el("strong", null, "Suggestion:"));

    const sugPre = el("pre", { whiteSpace: "pre-wrap", margin: "0 0 8px 0" });
    sugPre.id = "llm-suggestion";
    sugPre.textContent = msg.suggestion;
    panel.appendChild(sugPre);

    const copyBtn = el("button", { padding: "4px 8px", cursor: "pointer" }, "Copy suggestion");
    copyBtn.addEventListener("click", () => {
      navigator.clipboard.writeText(sugPre.textContent);
    });
    panel.appendChild(copyBtn);
  }

  if (msg.type === "SHOW_LLM_ERROR") {
    clearPanel(panel);

    panel.appendChild(makeHeader(panel, "LLM Error"));

    const errDiv = el("div", { color: "red", whiteSpace: "pre-wrap" });
    errDiv.textContent = msg.error;
    panel.appendChild(errDiv);
  }
});
