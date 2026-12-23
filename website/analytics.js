(() => {
  "use strict";

  function trackEvent(name, data) {
    if (typeof window.va !== "function") return;
    try {
      window.va("event", data ? { name, data } : { name });
    } catch {}
  }

  window.codemonTrack = trackEvent;

  // Track DMG and latest-release download clicks across all pages.
  document.addEventListener("click", (event) => {
    const link = event.target?.closest?.("a[href]");
    if (!link) return;
    const href = link.getAttribute("href") || "";
    if (!href.includes(".dmg") && !href.includes("/releases/latest")) return;

    const location = link.closest("dialog")
      ? "setup_dialog"
      : link.closest(".hero")
        ? "hero"
        : link.closest(".guide-hero")
          ? "guide_hero"
          : link.closest(".cta-band")
            ? "cta_band"
            : "content";

    trackEvent("DMG Download", {
      page: window.location.pathname || "/",
      location,
    });
  });

  // Track direct copies of MCP setup commands inside <code> blocks on guide/FAQ pages.
  document.addEventListener("copy", () => {
    const selection = window.getSelection();
    const text = selection ? selection.toString().trim() : "";
    if (!text || !text.includes("mcp add codemon")) return;

    const agent = text.includes("claude mcp add")
      ? "claude_code"
      : text.includes("codex mcp add")
        ? "codex"
        : text.includes("gemini mcp add")
          ? "gemini_cli"
          : "unknown";

    trackEvent("MCP Copy", {
      page: window.location.pathname || "/",
      agent,
      method: "selection",
    });
  });
})();
