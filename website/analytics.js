(() => {
  "use strict";

  const MIXPANEL_SDK_URL = "https://cdn.mxpnl.com/libs/mixpanel-2-latest.min.js";
  const MAXPANEL_PUBLIC_KEY = "oa_pub_-XQ1DfD0uLbzrBCcKFv72z9rqEBcGVGdInAWDGZwT7E";
  const MAXPANEL_API_HOST = "https://app.maxpanel.io/mixpanel";

  const pendingMaxpanelEvents = [];
  let maxpanelReady = false;

  function initMaxpanel() {
    if (maxpanelReady) return;
    if (!window.mixpanel || typeof window.mixpanel.init !== "function") return;

    try {
      window.mixpanel.init(MAXPANEL_PUBLIC_KEY, {
        api_host: MAXPANEL_API_HOST,
        autocapture: true,
        track_pageview: "url-with-path",
        persistence: "localStorage",
        api_transport: "XHR",
        batch_requests: false,
      });

      maxpanelReady = true;
      while (pendingMaxpanelEvents.length > 0) {
        const [name, data] = pendingMaxpanelEvents.shift();
        window.mixpanel.track(name, data);
      }
    } catch {}
  }

  if (location.protocol === "http:" || location.protocol === "https:") {
    if (window.mixpanel && window.mixpanel.__loaded) {
      initMaxpanel();
    } else {
      window.mixpanel = window.mixpanel || [];
      window.mixpanel.__SV = window.mixpanel.__SV || 1.2;
      window.mixpanel._i = window.mixpanel._i || [];
      const script = document.createElement("script");
      script.src = MIXPANEL_SDK_URL;
      script.async = true;
      script.addEventListener("load", initMaxpanel);
      document.head.appendChild(script);
    }
  }

  function trackEvent(name, data) {
    if (typeof window.va === "function") {
      try {
        window.va("event", data ? { name, data } : { name });
      } catch {}
    }

    if (location.protocol !== "http:" && location.protocol !== "https:") return;
    try {
      if (maxpanelReady && window.mixpanel && typeof window.mixpanel.track === "function") {
        window.mixpanel.track(name, data || {});
      } else if (pendingMaxpanelEvents.length < 50) {
        pendingMaxpanelEvents.push([name, data || {}]);
      }
    } catch {}
  }

  window.codemonTrack = trackEvent;

  // Track download and repository links across all pages.
  document.addEventListener("click", (event) => {
    const link = event.target?.closest?.("a[href]");
    if (!link) return;
    const href = link.getAttribute("href") || "";
    if (!href.includes(".dmg") && !href.includes("/releases/latest")) {
      if (link.hostname === "github.com" && /^\/Lingfei-Li\/Codemon(?:\/|$)/i.test(link.pathname)) {
        trackEvent("GitHub Click", {
          page: window.location.pathname || "/",
          destination: link.pathname,
        });
      }
      return;
    }

    const locationName = link.closest("dialog")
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
      location: locationName,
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
