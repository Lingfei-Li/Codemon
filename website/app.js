(() => {
  "use strict";

  const PROVIDERS = [
    { key: "codex", label: "Codex", tint: "tint-codex" },
    { key: "mini", label: "Codex · Mac mini", tint: "tint-mini" },
    { key: "cloud", label: "Codex · Cloud", tint: "tint-cloud" },
    { key: "claude", label: "Claude Code", tint: "tint-claude" },
    { key: "gravity", label: "Antigravity", tint: "tint-gravity" },
  ];

  const INITIAL_SESSIONS = [
    {
      id: "codex/sync-backoff",
      provider: "codex",
      agentLabel: "Codex",
      title: "Refactor CloudKit dashboard sync retry backoff",
      running: true,
      unread: 1,
      age: "2m ago",
      preview:
        "Updated SyncPublisher to coalesce burst changes and back off cleanly on CKError.serviceUnavailable. All 24 SwiftPM unit tests pass locally.",
    },
    {
      id: "claude/voiceover-cards",
      provider: "claude",
      agentLabel: "Claude Code",
      title: "Add VoiceOver labels to iPhone metric cards",
      running: false,
      unread: 1,
      age: "6m ago",
      preview:
        "Added combined accessibilityElement labels for CPU, RAM, and SSD rows so VoiceOver announces metric name, percentage, and warning severity in one sweep.",
    },
    {
      id: "gravity/memory-audit",
      provider: "gravity",
      agentLabel: "Antigravity",
      title: "Audit menu bar memory sampling on macOS 15",
      running: false,
      unread: 1,
      age: "11m ago",
      preview:
        "Verified non-purgeable internal + wired + compressed pages match Activity Monitor Memory Used within 0.2 GiB across wake-from-sleep transitions.",
    },
    {
      id: "mini/nightly-matrix",
      provider: "mini",
      agentLabel: "Codex · Mac mini",
      title: "Run nightly SwiftPM test matrix over SSH",
      running: true,
      unread: 0,
      age: "running",
      preview:
        "Step 3/4: Executing SystemUsageTests and LedgerNotificationTests on mac-mini.local via read-only helper…",
    },
    {
      id: "cloud/webhook-schema",
      provider: "cloud",
      agentLabel: "Codex · Cloud",
      title: "Migrate webhook parser to typed schema",
      running: false,
      unread: 0,
      age: "status only",
      preview: null,
    },
  ];

  const SIMULATED_REPLIES = [
    {
      id: "claude/widget-timeline",
      provider: "claude",
      agentLabel: "Claude Code",
      title: "Tighten WidgetKit timeline refresh cadence",
      running: false,
      unread: 1,
      age: "just now",
      preview:
        "Switched timeline policy to reload immediately on silent CloudKit push while keeping a 15-minute fallback window so the Home Screen widget stays fresh without burning budget.",
    },
    {
      id: "codex/ssh-timeout",
      provider: "codex",
      agentLabel: "Codex",
      title: "Harden Mac mini SSH check timeout handling",
      running: false,
      unread: 1,
      age: "just now",
      preview:
        "Preserved existing unread ledger entries when the custom SSH check returns non-zero and paused remote reminders until the next clean poll.",
    },
    {
      id: "gravity/panel-anchor",
      provider: "gravity",
      agentLabel: "Antigravity",
      title: "Keep popover top-anchored during reply expand",
      running: false,
      unread: 1,
      age: "just now",
      preview:
        "Locked popover contentSize height against visible screen frame so expanding long excerpts never shifts the menu-bar popover upward.",
    },
  ];

  const NORMAL_METRICS = [
    { label: "CPU", fraction: 0.34, detail: "All cores" },
    { label: "RAM", fraction: 0.67, detail: "21.4 / 32.0 GiB" },
    { label: "SSD", fraction: 0.75, detail: "384.2 / 512.0 GB" },
  ];

  const SPIKE_METRICS = [
    { label: "CPU", fraction: 0.92, detail: "All cores" },
    { label: "RAM", fraction: 0.94, detail: "30.1 / 32.0 GiB" },
    { label: "SSD", fraction: 0.75, detail: "384.2 / 512.0 GB" },
  ];

  const state = {
    sessions: [],
    expandedId: null,
    settingsOpen: false,
    popoverOpen: false,
    newAlerts: true,
    reminders: true,
    icloudSync: true,
    highLoad: false,
    replyCursor: 0,
    checkedLabel: "4:52 PM",
    iphoneSyncedSnapshot: { running: 2, unread: 3, ramPct: "67%" },
  };

  function cloneInitialSessions() {
    return INITIAL_SESSIONS.map((item) => ({ ...item }));
  }

  function formatPercent(fraction) {
    const rounded = Math.round(fraction * 100);
    if (rounded === 100 && fraction < 1) return ">99%";
    if (fraction > 0.9 && rounded === 90) return ">90%";
    return `${rounded}%`;
  }

  function currentMetrics() {
    return state.highLoad ? SPIKE_METRICS : NORMAL_METRICS;
  }

  function getCounts() {
    let running = 0;
    let unread = 0;
    for (const s of state.sessions) {
      if (s.running) running += 1;
      unread += s.unread;
    }
    return { running, unread };
  }

  function formatCurrentClock() {
    try {
      return new Intl.DateTimeFormat(undefined, {
        hour: "numeric",
        minute: "2-digit",
      }).format(new Date());
    } catch {
      return "4:52 PM";
    }
  }

  /* ========================================================================
     DOM References
     ======================================================================== */

  const mobileMenuToggle = document.getElementById("mobile-menu-toggle");
  const mobileNav = document.getElementById("mobile-nav");

  const setupDialog = document.getElementById("setup-dialog");
  const setupDialogClose = document.getElementById("setup-dialog-close");
  const copyLiveRegion = document.getElementById("copy-live-region");

  const macStatusItem = document.getElementById("mac-status-item");
  const menubarCounts = document.getElementById("menubar-counts");
  const menubarWarn = document.getElementById("menubar-warn");
  const macPopover = document.getElementById("mac-popover");
  const macPopoverCaret = document.querySelector(".mac-popover-caret");

  const macToast = document.getElementById("mac-toast");
  const macToastTitle = document.getElementById("mac-toast-title");
  const macToastMsg = document.getElementById("mac-toast-msg");
  const macToastClose = document.getElementById("mac-toast-close");

  const panelRefreshBtn = document.getElementById("panel-refresh-btn");
  const panelSettingsBtn = document.getElementById("panel-settings-btn");
  const panelDashboardView = document.getElementById("panel-dashboard-view");
  const panelSettingsView = document.getElementById("panel-settings-view");
  const panelUsageRows = document.getElementById("panel-usage-rows");
  const panelSessionsRows = document.getElementById("panel-sessions-rows");
  const panelActivityList = document.getElementById("panel-activity-list");
  const panelMarkAllBtn = document.getElementById("panel-mark-all-btn");
  const panelCheckedTime = document.getElementById("panel-checked-time");
  const panelResetInline = document.getElementById("panel-reset-inline");

  const settingNewAlerts = document.getElementById("setting-new-alerts");
  const settingReminders = document.getElementById("setting-reminders");
  const settingIcloud = document.getElementById("setting-icloud");
  const panelSyncDot = document.getElementById("panel-sync-dot");
  const panelSyncText = document.getElementById("panel-sync-text");

  const railNewAlerts = document.getElementById("rail-new-alerts");
  const railReminders = document.getElementById("rail-reminders");
  const railIcloud = document.getElementById("rail-icloud");

  const demoSimulateReplyBtn = document.getElementById("demo-simulate-reply");
  const demoSimulateReminderBtn = document.getElementById("demo-simulate-reminder");
  const demoToggleLoadBtn = document.getElementById("demo-toggle-load");
  const demoLoadLabel = document.getElementById("demo-load-label");
  const demoResetTopBtn = document.getElementById("demo-reset-top");
  const demoLiveLog = document.getElementById("demo-live-log");

  const iphoneSyncPill = document.getElementById("iphone-sync-pill");
  const iphoneRunningNum = document.getElementById("iphone-running-num");
  const iphoneUnreadNum = document.getElementById("iphone-unread-num");
  const iphoneRamNum = document.getElementById("iphone-ram-num");
  const iphoneMirrorNote = document.getElementById("iphone-mirror-note");
  const iphoneMarkAllBtn = document.getElementById("iphone-mark-all-btn");

  let toastTimer = null;
  let lastDialogTrigger = null;

  /* ========================================================================
     Mobile Navigation
     ======================================================================== */

  function setMobileMenu(open) {
    if (!mobileMenuToggle || !mobileNav) return;
    mobileMenuToggle.setAttribute("aria-expanded", String(open));
    mobileNav.hidden = !open;
  }

  if (mobileMenuToggle && mobileNav) {
    mobileMenuToggle.addEventListener("click", () => {
      const isOpen = mobileMenuToggle.getAttribute("aria-expanded") === "true";
      setMobileMenu(!isOpen);
    });

    mobileNav.querySelectorAll("a, button").forEach((el) => {
      el.addEventListener("click", () => setMobileMenu(false));
    });

    window.addEventListener("resize", () => {
      if (window.innerWidth > 820) setMobileMenu(false);
    });

    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && !mobileNav.hidden) {
        setMobileMenu(false);
        mobileMenuToggle.focus();
      }
    });
  }

  /* ========================================================================
     Accessible Setup Dialog & Copy Buttons
     ======================================================================== */

  function openSetupDialog(trigger) {
    if (!setupDialog) return;
    const wasOpen = setupDialog.open;
    lastDialogTrigger = trigger || document.activeElement;
    if (typeof setupDialog.showModal === "function") {
      if (!setupDialog.open) setupDialog.showModal();
    } else {
      setupDialog.setAttribute("open", "");
    }
    if (setupDialogClose) setupDialogClose.focus();
    if (!wasOpen && setupDialog.open) {
      window.codemonTrack?.("Setup Dialog Open", {
        page: window.location.pathname || "/",
      });
    }
  }

  function closeSetupDialog() {
    if (!setupDialog) return;
    if (typeof setupDialog.close === "function" && setupDialog.open) {
      setupDialog.close();
    } else {
      setupDialog.removeAttribute("open");
    }
  }

  document.querySelectorAll("[data-open-setup]").forEach((btn) => {
    btn.addEventListener("click", () => openSetupDialog(btn));
  });

  if (setupDialogClose) {
    setupDialogClose.addEventListener("click", closeSetupDialog);
  }

  if (setupDialog) {
    setupDialog.addEventListener("click", (event) => {
      if (event.target === setupDialog) {
        closeSetupDialog();
      }
    });
    setupDialog.addEventListener("close", () => {
      if (lastDialogTrigger && typeof lastDialogTrigger.focus === "function") {
        lastDialogTrigger.focus();
      }
    });
  }

  let iphoneCopyToastTimer = null;

  async function copyText(text, button) {
    let copied = false;
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(text);
        copied = true;
      }
    } catch {
      copied = false;
    }

    if (!copied) {
      const textarea = document.createElement("textarea");
      textarea.value = text;
      textarea.setAttribute("readonly", "");
      textarea.style.position = "fixed";
      textarea.style.opacity = "0";
      const installMenu = button.closest(".iphone-install");
      (installMenu || document.body).appendChild(textarea);
      textarea.select();
      try {
        copied = document.execCommand("copy");
      } catch {
        copied = false;
      }
      textarea.remove();
      if (installMenu && installMenu.open) button.focus();
    }

    const isQrButton = button.classList.contains("iphone-qr-frame");
    const isAppStoreLink = button.getAttribute("data-copy-target") === "iphone-app-url";
    const originalLabel = button.dataset.origLabel || button.textContent;
    if (!isQrButton) {
      button.dataset.origLabel = originalLabel;
      button.textContent = copied ? "Copied!" : "Select & copy";
      button.classList.toggle("is-copied", copied);
    }

    if (isAppStoreLink) {
      const toast = document.getElementById("iphone-copy-toast");
      if (toast) {
        window.clearTimeout(iphoneCopyToastTimer);
        toast.hidden = true;
        toast.textContent = copied ? "★  LINK COPIED!" : "COPY FAILED — SELECT LINK";
        toast.hidden = false;
        iphoneCopyToastTimer = window.setTimeout(() => { toast.hidden = true; }, 2200);
      }
    }

    if (copyLiveRegion) {
      copyLiveRegion.textContent = copied
        ? (button.getAttribute("data-copy-target") === "iphone-app-url" ? "App Store link copied to clipboard." : "Command copied to clipboard.")
        : "Unable to copy automatically.";
    }

    if (copied && typeof window.codemonTrack === "function") {
      const target = button.getAttribute("data-copy-target") === "iphone-app-url"
        ? "App Store Link Copy"
        : text.includes("mcp add codemon") ? "MCP Copy" : "CLI Copy";
      window.codemonTrack(target, {
        page: window.location.pathname || "/",
        source: button.getAttribute("data-copy-target") || "inline",
      });
    }

    if (!isQrButton) {
      window.setTimeout(() => {
        button.textContent = originalLabel;
        button.classList.remove("is-copied");
      }, 1800);
    }
  }

  document.querySelectorAll("[data-copy-target]").forEach((button) => {
    button.addEventListener("click", () => {
      const targetId = button.getAttribute("data-copy-target");
      const targetEl = targetId ? document.getElementById(targetId) : null;
      if (targetEl) copyText(targetEl.textContent.trim(), button);
    });
  });

  document.querySelectorAll("[data-copy-text]").forEach((button) => {
    button.addEventListener("click", () => {
      const text = button.getAttribute("data-copy-text");
      if (text) copyText(text, button);
    });
  });

  /* ========================================================================
     Interactive Mac Panel Demo Rendering & Actions
     ======================================================================== */

  function setLog(message) {
    if (demoLiveLog) demoLiveLog.textContent = message;
  }

  function showBanner(title, message) {
    if (!macToast || !macToastTitle || !macToastMsg) return;
    macToastTitle.textContent = title;
    macToastMsg.textContent = message;
    macToast.hidden = false;

    if (toastTimer) window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(() => {
      macToast.hidden = true;
    }, 5200);
  }

  function hideBanner() {
    if (!macToast) return;
    macToast.hidden = true;
    if (toastTimer) {
      window.clearTimeout(toastTimer);
      toastTimer = null;
    }
  }

  function renderMenuBar() {
    const { running, unread } = getCounts();
    if (menubarCounts) {
      menubarCounts.textContent = `${running}  ${unread > 0 ? "●" : "○"} ${unread}`;
    }

    if (menubarWarn) {
      const warnings = currentMetrics()
        .filter((m) => m.fraction > 0.9)
        .map((m) => `${m.label} ${formatPercent(m.fraction)}`);

      if (warnings.length > 0) {
        menubarWarn.textContent = warnings.join("  ");
        menubarWarn.hidden = false;
        menubarWarn.classList.toggle(
          "is-critical",
          currentMetrics().some((m) => m.fraction >= 1)
        );
      } else {
        menubarWarn.textContent = "";
        menubarWarn.hidden = true;
      }
    }
  }

  function renderUsage() {
    if (!panelUsageRows) return;
    panelUsageRows.textContent = "";

    for (const metric of currentMetrics()) {
      const row = document.createElement("div");
      row.className = "mac-usage-row";
      if (metric.fraction >= 1) {
        row.classList.add("is-critical");
      } else if (metric.fraction > 0.9) {
        row.classList.add("is-warn");
      }

      const label = document.createElement("span");
      label.className = "mac-usage-label";
      label.textContent = metric.label;

      const track = document.createElement("div");
      track.className = "mac-usage-track";
      track.setAttribute("role", "progressbar");
      track.setAttribute("aria-label", `${metric.label} usage`);
      track.setAttribute("aria-valuemin", "0");
      track.setAttribute("aria-valuemax", "100");
      track.setAttribute("aria-valuenow", String(Math.round(metric.fraction * 100)));

      const fill = document.createElement("div");
      fill.className = "mac-usage-fill";
      fill.style.width = `${Math.round(metric.fraction * 100)}%`;
      track.appendChild(fill);

      const pct = document.createElement("span");
      pct.className = "mac-usage-pct";
      pct.textContent = formatPercent(metric.fraction);

      const detail = document.createElement("span");
      detail.className = "mac-usage-detail";
      detail.textContent = metric.detail;

      row.append(label, track, pct, detail);
      panelUsageRows.appendChild(row);
    }
  }

  function renderSessionsSummary() {
    if (!panelSessionsRows) return;
    panelSessionsRows.textContent = "";

    for (const provider of PROVIDERS) {
      const items = state.sessions.filter((s) => s.provider === provider.key);
      const runningCount = items.filter((s) => s.running).length;
      const unreadCount = items.reduce((sum, s) => sum + s.unread, 0);

      const row = document.createElement("div");
      row.className = "mac-sessions-grid";

      const nameCell = document.createElement("div");
      nameCell.className = "mac-provider-cell";

      const dot = document.createElement("span");
      dot.className = `mac-provider-dot ${provider.tint}`;
      dot.setAttribute("aria-hidden", "true");

      const nameText = document.createElement("span");
      nameText.textContent = provider.label;
      nameCell.append(dot, nameText);

      const runCell = document.createElement("span");
      runCell.className = `num-col ${runningCount === 0 ? "num-muted" : ""}`;
      runCell.textContent = String(runningCount);

      const unreadCell = document.createElement("span");
      unreadCell.className = `num-col ${unreadCount > 0 ? "num-unread" : "num-muted"}`;
      unreadCell.textContent = String(unreadCount);

      row.append(nameCell, runCell, unreadCell);
      panelSessionsRows.appendChild(row);
    }
  }

  function renderActivityList() {
    if (!panelActivityList) return;
    panelActivityList.textContent = "";

    const visibleSessions = state.sessions.filter((s) => s.running || s.unread > 0);
    const totalUnread = state.sessions.reduce((sum, s) => sum + s.unread, 0);

    if (panelMarkAllBtn) {
      panelMarkAllBtn.hidden = totalUnread === 0;
    }

    if (visibleSessions.length === 0) {
      const empty = document.createElement("div");
      empty.className = "mac-empty-state";
      empty.textContent = "All caught up — no unread replies or running sessions.";
      panelActivityList.appendChild(empty);
      return;
    }

    for (const item of visibleSessions) {
      const isExpanded = state.expandedId === item.id;
      const providerMeta = PROVIDERS.find((p) => p.key === item.provider) || PROVIDERS[0];

      const row = document.createElement("div");
      row.className = `mac-activity-item${isExpanded ? " is-expanded" : ""}`;
      row.setAttribute("role", "listitem");

      const badge = document.createElement("span");
      badge.className = `mac-activity-badge ${providerMeta.tint}`;
      badge.setAttribute("aria-hidden", "true");

      const content = document.createElement("div");
      content.className = "mac-activity-content";

      const trigger = document.createElement("button");
      trigger.type = "button";
      trigger.className = "mac-activity-trigger";
      trigger.setAttribute("aria-expanded", String(isExpanded));
      trigger.addEventListener("click", () => {
        if (!item.preview) {
          setLog(`${item.agentLabel} sessions are status-only (no message preview).`);
          return;
        }
        state.expandedId = state.expandedId === item.id ? null : item.id;
        renderActivityList();
        setLog(
          state.expandedId === item.id
            ? `Expanded preview for "${item.title}".`
            : `Collapsed preview for "${item.title}".`
        );
      });

      const titleRow = document.createElement("div");
      titleRow.className = "mac-activity-title-row";

      const titleSpan = document.createElement("span");
      titleSpan.className = "mac-activity-title";
      titleSpan.textContent = item.title;
      titleRow.appendChild(titleSpan);

      if (item.preview) {
        const chevron = document.createElementNS("http://www.w3.org/2000/svg", "svg");
        chevron.setAttribute("viewBox", "0 0 12 12");
        chevron.setAttribute("width", "12");
        chevron.setAttribute("height", "12");
        chevron.setAttribute("aria-hidden", "true");
        chevron.setAttribute("class", "mac-activity-chevron");
        const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
        path.setAttribute("fill", "none");
        path.setAttribute("stroke", "currentColor");
        path.setAttribute("stroke-width", "1.8");
        path.setAttribute("stroke-linecap", "round");
        path.setAttribute("stroke-linejoin", "round");
        path.setAttribute("d", "M2.5 4.2 6 7.8l3.5-3.6");
        chevron.appendChild(path);
        titleRow.appendChild(chevron);
      }

      trigger.appendChild(titleRow);

      if (item.preview) {
        const preview = document.createElement("span");
        preview.className = "mac-activity-preview";
        preview.textContent = item.preview;
        if (isExpanded) {
          preview.addEventListener("click", (event) => {
            const selection = window.getSelection();
            if (selection && selection.toString().length > 0) {
              event.stopPropagation();
            }
          });
        }
        trigger.appendChild(preview);
      }

      const meta = document.createElement("div");
      meta.className = "mac-activity-meta";

      const agentSpan = document.createElement("span");
      agentSpan.textContent = item.agentLabel;
      meta.appendChild(agentSpan);

      if (item.running) {
        const runSpan = document.createElement("span");
        runSpan.className = "mac-meta-running";
        runSpan.textContent = "· Running";
        meta.appendChild(runSpan);
      }

      if (item.unread > 0) {
        const unreadSpan = document.createElement("span");
        unreadSpan.className = "mac-meta-unread";
        unreadSpan.textContent = `· ${item.unread} unread · ${item.age}`;
        meta.appendChild(unreadSpan);
      } else if (!item.running) {
        const ageSpan = document.createElement("span");
        ageSpan.textContent = `· ${item.age}`;
        meta.appendChild(ageSpan);
      }

      content.append(trigger, meta);
      row.append(badge, content);

      if (item.unread > 0) {
        const checkBtn = document.createElement("button");
        checkBtn.type = "button";
        checkBtn.className = "mac-check-btn";
        checkBtn.title = "Mark read in Codemon";
        checkBtn.setAttribute("aria-label", `Mark "${item.title}" read`);

        const checkSvg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
        checkSvg.setAttribute("viewBox", "0 0 20 20");
        checkSvg.setAttribute("width", "19");
        checkSvg.setAttribute("height", "19");
        checkSvg.setAttribute("aria-hidden", "true");

        const circle = document.createElementNS("http://www.w3.org/2000/svg", "circle");
        circle.setAttribute("cx", "10");
        circle.setAttribute("cy", "10");
        circle.setAttribute("r", "8.2");
        circle.setAttribute("fill", "none");
        circle.setAttribute("stroke", "currentColor");
        circle.setAttribute("stroke-width", "1.6");

        const checkPath = document.createElementNS("http://www.w3.org/2000/svg", "path");
        checkPath.setAttribute("fill", "none");
        checkPath.setAttribute("stroke", "currentColor");
        checkPath.setAttribute("stroke-width", "1.8");
        checkPath.setAttribute("stroke-linecap", "round");
        checkPath.setAttribute("stroke-linejoin", "round");
        checkPath.setAttribute("d", "M6.5 10.2 8.9 12.6 13.7 7.5");

        checkSvg.append(circle, checkPath);
        checkBtn.appendChild(checkSvg);

        checkBtn.addEventListener("click", () => {
          markSessionRead(item.id);
        });

        row.appendChild(checkBtn);
      } else {
        const spacer = document.createElement("span");
        spacer.setAttribute("aria-hidden", "true");
        row.appendChild(spacer);
      }

      panelActivityList.appendChild(row);
    }
  }

  function renderSettingsAndSync() {
    if (settingNewAlerts) settingNewAlerts.checked = state.newAlerts;
    if (settingReminders) settingReminders.checked = state.reminders;
    if (settingIcloud) settingIcloud.checked = state.icloudSync;

    if (railNewAlerts) railNewAlerts.checked = state.newAlerts;
    if (railReminders) railReminders.checked = state.reminders;
    if (railIcloud) railIcloud.checked = state.icloudSync;

    if (panelDashboardView) panelDashboardView.hidden = state.settingsOpen;
    if (panelSettingsView) panelSettingsView.hidden = !state.settingsOpen;
    if (panelSettingsBtn) {
      panelSettingsBtn.setAttribute("aria-pressed", String(state.settingsOpen));
    }

    if (panelSyncDot && panelSyncText) {
      panelSyncDot.className = `sync-dot ${state.icloudSync ? "sync-dot-on" : "sync-dot-off"}`;
      panelSyncText.textContent = state.icloudSync
        ? `iCloud: Synced · ${state.checkedLabel}`
        : "iCloud: Off (local Mac only)";
    }

    if (panelCheckedTime) {
      panelCheckedTime.textContent = `Checked ${state.checkedLabel}`;
    }

    const { running, unread } = getCounts();
    const ramMetric = currentMetrics().find((m) => m.label === "RAM");
    const ramPct = ramMetric ? formatPercent(ramMetric.fraction) : "—";

    if (state.icloudSync) {
      state.iphoneSyncedSnapshot = { running, unread, ramPct };
    }

    if (iphoneRunningNum) iphoneRunningNum.textContent = String(state.iphoneSyncedSnapshot.running);
    if (iphoneUnreadNum) iphoneUnreadNum.textContent = String(state.iphoneSyncedSnapshot.unread);
    if (iphoneRamNum) iphoneRamNum.textContent = state.iphoneSyncedSnapshot.ramPct;

    if (iphoneSyncPill) {
      iphoneSyncPill.textContent = state.icloudSync ? "iCloud Live" : "Sync Paused";
      iphoneSyncPill.classList.toggle("is-paused", !state.icloudSync);
    }

    if (iphoneMirrorNote) {
      iphoneMirrorNote.textContent = state.icloudSync
        ? "Synced via private iCloud"
        : "iCloud sync is off — showing last synced snapshot";
    }

    if (iphoneMarkAllBtn) {
      iphoneMarkAllBtn.hidden = !state.icloudSync || state.iphoneSyncedSnapshot.unread === 0;
    }

    if (demoToggleLoadBtn && demoLoadLabel) {
      demoToggleLoadBtn.setAttribute("aria-pressed", String(state.highLoad));
      demoLoadLabel.textContent = state.highLoad
        ? "Clear >90% load spike"
        : "Simulate >90% RAM spike";
    }
  }

  function renderAll() {
    renderMenuBar();
    positionPopoverCaret();
    renderUsage();
    renderSessionsSummary();
    renderActivityList();
    renderSettingsAndSync();
  }

  function markSessionRead(id) {
    const target = state.sessions.find((s) => s.id === id);
    if (!target || target.unread === 0) return;

    target.unread = 0;
    if (state.expandedId === id && !target.running) {
      state.expandedId = null;
    }

    const { unread } = getCounts();
    if (unread === 0) {
      hideBanner();
    }

    renderAll();
    setLog(
      `Marked "${target.title}" read (${unread} unread remaining${
        state.icloudSync ? " · synced to iPhone" : ""
      }).`
    );
  }

  function markAllRead(sourceLabel) {
    const before = getCounts().unread;
    if (before === 0) return;

    for (const s of state.sessions) {
      s.unread = 0;
    }
    state.expandedId = null;
    hideBanner();
    renderAll();
    setLog(
      `Cleared all ${before} unread replies from ${sourceLabel}${
        state.icloudSync ? " and updated both devices." : "."
      }`
    );
  }

  function simulateNewReply() {
    const template = SIMULATED_REPLIES[state.replyCursor % SIMULATED_REPLIES.length];
    state.replyCursor += 1;

    const existing = state.sessions.find((s) => s.id === template.id);
    if (existing) {
      existing.unread += 1;
      existing.age = "just now";
      state.sessions = [existing, ...state.sessions.filter((s) => s.id !== existing.id)];
    } else {
      state.sessions = [{ ...template }, ...state.sessions];
    }

    state.checkedLabel = formatCurrentClock();
    state.settingsOpen = false;
    setPopoverOpen(true);

    renderAll();

    const { unread } = getCounts();
    if (state.newAlerts) {
      showBanner(`${template.agentLabel} · New reply`, `${template.title} (${unread} unread total)`);
      setLog(
        `New reply from ${template.agentLabel} — replaced shared notification banner (${unread} unread total).`
      );
    } else {
      setLog(
        `New reply from ${template.agentLabel} added silently (new-reply alerts are turned off).`
      );
    }
  }

  function simulateFiveMinReminder() {
    const firstUnread = state.sessions.find((s) => s.unread > 0);
    if (!state.reminders) {
      setLog("5-minute reminders are turned off in Settings — no reminder banner sent.");
      return;
    }
    if (!firstUnread) {
      setLog("No unread replies right now. Click 'Simulate new reply' or 'Reset demo' first.");
      return;
    }

    const { unread } = getCounts();
    showBanner(
      `${firstUnread.agentLabel} · Unread for 5 min`,
      `${firstUnread.title} (${unread} unread total)`
    );
    setLog(
      `Triggered one-time 5-minute reminder for ${firstUnread.agentLabel} in the shared banner.`
    );
  }

  function setNotificationPref(key, value) {
    state[key] = value;
    if (key === "icloudSync" && value) {
      state.checkedLabel = formatCurrentClock();
    }
    renderAll();

    if (key === "newAlerts") {
      setLog(`New reply alerts ${value ? "enabled" : "paused"}.`);
    } else if (key === "reminders") {
      setLog(`5-minute unread reminders ${value ? "enabled" : "paused"}.`);
    } else if (key === "icloudSync") {
      setLog(
        value
          ? "Private iCloud sync enabled — iPhone companion mirror updated."
          : "Private iCloud sync paused — changes stay local on Mac."
      );
    }
  }

  const iphoneInstall = document.getElementById("iphone-install");
  const iphoneDirectLink = document.getElementById("iphone-direct-link");
  if (iphoneInstall && iphoneDirectLink && !/iPhone/i.test(navigator.userAgent)) {
    iphoneDirectLink.hidden = true;
    iphoneInstall.hidden = false;
  }

  document.querySelectorAll(".mac-install, .iphone-install").forEach((install) => {
    document.addEventListener("click", (event) => {
      if (!install.contains(event.target)) install.open = false;
    });
    install.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && install.open) {
        install.open = false;
        install.querySelector("summary").focus();
      }
    });
    install.addEventListener("focusout", (event) => {
      if (event.relatedTarget && !install.contains(event.relatedTarget)) install.open = false;
    });
  });

  const themeToggle = document.getElementById("theme-toggle");
  const themeToggleText = themeToggle ? themeToggle.querySelector(".theme-toggle-text") : null;
  const themeMeta = document.querySelector('meta[name="theme-color"]');
  const badgeDarkSources = document.querySelectorAll(".award-badges source");

  function applySiteTheme(theme) {
    const isDark = theme === "dark";
    const resolved = isDark ? "dark" : "light";
    document.documentElement.dataset.theme = resolved;
    badgeDarkSources.forEach((source) => {
      source.media = isDark ? "all" : "not all";
    });
    if (themeMeta) {
      themeMeta.setAttribute("content", isDark ? "#121024" : "#fff9ed");
    }
    if (themeToggle) {
      themeToggle.setAttribute("aria-pressed", String(isDark));
    }
    if (themeToggleText) {
      themeToggleText.textContent = isDark ? "Dark" : "Light";
    }
  }

  applySiteTheme(document.documentElement.dataset.theme);

  if (themeToggle) {
    themeToggle.addEventListener("click", () => {
      const next = document.documentElement.dataset.theme === "light" ? "dark" : "light";
      applySiteTheme(next);
      window.codemonTrack?.("Theme Toggle", {
        page: window.location.pathname || "/",
        theme: next,
      });
      try {
        localStorage.setItem("codemon-theme", next);
      } catch (e) {}
    });
  }

  const appearanceWrap = document.getElementById("mac-popover-wrap");
  const appearanceRadios = document.querySelectorAll('input[name="demo-appearance"]');
  const appearanceNames = { native: "Native", dark: "Dark", paper: "Paper" };
  function setAppearance(value) {
    if (!appearanceNames[value]) value = "native";
    if (appearanceWrap) appearanceWrap.dataset.appearance = value;
    appearanceRadios.forEach((r) => { r.checked = r.value === value; });
  }
  appearanceRadios.forEach((r) => {
    r.addEventListener("change", () => {
      if (!r.checked) return;
      setAppearance(r.value);
      setLog("Appearance: " + appearanceNames[r.value] + " (demo style only).");
      window.codemonTrack?.("Demo Interact", { action: "appearance", value: r.value });
    });
  });

  function resetDemo() {
    setAppearance("native");
    state.sessions = cloneInitialSessions();
    state.expandedId = null;
    state.settingsOpen = false;
    setPopoverOpen(false);
    state.newAlerts = true;
    state.reminders = true;
    state.icloudSync = true;
    state.highLoad = false;
    state.replyCursor = 0;
    state.checkedLabel = "4:52 PM";

    hideBanner();
    renderAll();
    setLog("Demo reset. Click the Codemon menu-bar item to open the panel.");
  }

  /* ========================================================================
     Bind Demo Event Listeners
     ======================================================================== */

  function positionPopoverCaret() {
    if (!macStatusItem || !appearanceWrap) return;
    const anchor = macStatusItem.getBoundingClientRect();
    const wrap = appearanceWrap.getBoundingClientRect();
    const paddingLeft = parseFloat(getComputedStyle(appearanceWrap).paddingLeft);
    appearanceWrap.style.setProperty("--popover-anchor", `${anchor.left + anchor.width / 2 - wrap.left - paddingLeft}px`);
  }

  function setPopoverOpen(open) {
    state.popoverOpen = open;
    macPopover?.classList.toggle("is-collapsed", !open);
    if (macPopoverCaret) macPopoverCaret.hidden = !open;
    macStatusItem?.setAttribute("aria-expanded", String(open));
    positionPopoverCaret();
  }

  if (macStatusItem && macPopover && appearanceWrap) {
    const anchorObserver = new ResizeObserver(positionPopoverCaret);
    anchorObserver.observe(macStatusItem);
    anchorObserver.observe(appearanceWrap);
    macStatusItem.addEventListener("click", () => {
      setPopoverOpen(!state.popoverOpen);
      setLog(state.popoverOpen ? "Opened Codemon menu-bar popover." : "Closed popover — click the menu-bar icon to reopen.");
      if (state.popoverOpen) {
        window.codemonTrack?.("Demo Interact", { action: "open_panel" });
      }
    });
  }

  if (macToastClose) {
    macToastClose.addEventListener("click", () => {
      hideBanner();
      setLog("Dismissed banner — just like real macOS, dismissing leaves the reply unread.");
    });
  }

  if (panelRefreshBtn) {
    panelRefreshBtn.addEventListener("click", () => {
      state.checkedLabel = formatCurrentClock();
      panelRefreshBtn.classList.remove("is-spinning");
      void panelRefreshBtn.offsetWidth;
      panelRefreshBtn.classList.add("is-spinning");
      renderSettingsAndSync();
      setLog(`Refreshed example snapshot at ${state.checkedLabel}.`);
    });
  }

  if (panelSettingsBtn) {
    panelSettingsBtn.addEventListener("click", () => {
      state.settingsOpen = !state.settingsOpen;
      renderSettingsAndSync();
      setLog(state.settingsOpen ? "Opened Codemon panel settings." : "Returned to Codemon activity dashboard.");
    });
  }

  if (panelMarkAllBtn) {
    panelMarkAllBtn.addEventListener("click", () => markAllRead("Mac panel"));
  }

  if (iphoneMarkAllBtn) {
    iphoneMarkAllBtn.addEventListener("click", () => markAllRead("iPhone companion"));
  }

  if (settingNewAlerts) {
    settingNewAlerts.addEventListener("change", () => setNotificationPref("newAlerts", settingNewAlerts.checked));
  }
  if (settingReminders) {
    settingReminders.addEventListener("change", () => setNotificationPref("reminders", settingReminders.checked));
  }
  if (settingIcloud) {
    settingIcloud.addEventListener("change", () => setNotificationPref("icloudSync", settingIcloud.checked));
  }

  if (railNewAlerts) {
    railNewAlerts.addEventListener("change", () => setNotificationPref("newAlerts", railNewAlerts.checked));
  }
  if (railReminders) {
    railReminders.addEventListener("change", () => setNotificationPref("reminders", railReminders.checked));
  }
  if (railIcloud) {
    railIcloud.addEventListener("change", () => setNotificationPref("icloudSync", railIcloud.checked));
  }

  if (demoSimulateReplyBtn) {
    demoSimulateReplyBtn.addEventListener("click", () => {
      simulateNewReply();
      window.codemonTrack?.("Demo Interact", { action: "simulate_reply" });
    });
  }

  if (demoSimulateReminderBtn) {
    demoSimulateReminderBtn.addEventListener("click", () => {
      simulateFiveMinReminder();
      window.codemonTrack?.("Demo Interact", { action: "simulate_reminder" });
    });
  }

  if (demoToggleLoadBtn) {
    demoToggleLoadBtn.addEventListener("click", () => {
      state.highLoad = !state.highLoad;
      renderAll();
      setLog(
        state.highLoad
          ? "Simulated >90% CPU & RAM spike — orange warnings appeared in the menu bar."
          : "Cleared load spike — menu-bar warnings disappear automatically at or below 90%."
      );
      window.codemonTrack?.("Demo Interact", { action: "toggle_ram_spike", on: state.highLoad });
    });
  }

  if (demoResetTopBtn) {
    demoResetTopBtn.addEventListener("click", resetDemo);
  }

  if (panelResetInline) {
    panelResetInline.addEventListener("click", resetDemo);
  }

  /* Initialize demo state */
  state.sessions = cloneInitialSessions();
  renderAll();
})();
