(function () {
  const root = document.getElementById("mcd-desktop");
  const outer = document.getElementById("mcd-scale-outer");
  if (!root || !outer) return;

  const PRESETS = {
    Midnight: {
      accent: "#4DA3FF", background: "#07111F", opacity: 1, card: "#13233A", text: "#F4F7FF",
      good: "#3DDC84", warning: "#FFC857", critical: "#FF5A6A", radius: 18, spacing: "Compact", style: "Solid"
    },
    Glass: {
      accent: "#5EB0FF", background: "#10182A", opacity: 0.48, card: "#1A2740", text: "#F7FAFF",
      good: "#3DDC84", warning: "#FFC857", critical: "#FF5A6A", radius: 18, spacing: "Compact", style: "Glass"
    },
    Light: {
      accent: "#0A7CFF", background: "#EEF3FF", opacity: 1, card: "#FFFFFF", text: "#142033",
      good: "#1F9D55", warning: "#D97706", critical: "#E11D48", radius: 16, spacing: "Comfortable", style: "Solid"
    }
  };

  const ALERT_NOTIFY = [
    "New LaunchAgents or LaunchDaemons",
    "Unsigned or quarantined installers and scripts",
    "Camera or microphone use by an unknown or unsigned app",
    "Critical temperature",
    "Low disk space",
    "CPU above the threshold for 5 minutes",
    "Memory above the threshold for 5 minutes"
  ];
  const ALERT_QUIET = [
    "USB and volume connections",
    "Unencrypted HTTP",
    "Crash reports",
    "System log errors",
    "Serious temperature",
    "Battery drain",
    "Lock session summaries",
    "Info events",
    "Repeated sign-in failures"
  ];

  const state = {
    running: true,
    panelOpen: false,
    hoveringShield: false,
    tab: "home",
    settings: false,
    lastHour: false,
    homeDetail: null,
    more: null,
    showAppDetails: false,
    showAlertDetails: false,
    search: "",
    severity: "All",
    cpu: 62,
    ram: 61,
    totalRAM: 16,
    battery: 52,
    thermal: "Nominal",
    download: "1.2 MB/s",
    upload: "240 KB/s",
    topName: "Safari",
    topPID: 412,
    topSignature: "Signed",
    cpuThreshold: 85,
    ramThreshold: 85,
    diskThreshold: 10,
    freeGB: 128,
    usedGB: 384,
    totalGB: 512,
    boostMuted: false,
    samples: [],
    apps: [
      { pid: 412, name: "Safari", cpu: 8.4, ram: 620, impact: "Moderate", tip: "Safari is using a moderate share of memory." },
      { pid: 518, name: "Xcode", cpu: 14.2, ram: 1840, impact: "Heavy", tip: "Xcode is the heaviest app right now." },
      { pid: 640, name: "Music", cpu: 1.1, ram: 180, impact: "Low", tip: null },
      { pid: 701, name: "Notes", cpu: 0.4, ram: 96, impact: "Low", tip: null }
    ],
    assertions: [
      { name: "Music", heldFor: "12 min", reason: "Playing audio" }
    ],
    events: [
      { id: "e1", severity: "Warning", time: "3:12:08 PM", source: "Privacy", message: "Microphone started by Unknown app.", count: 1, ignoreKey: "Unknown app", ignoreLabel: "Unknown app" },
      { id: "e2", severity: "Info", time: "2:48:11 PM", source: "USB", message: "USB device connected: Backup Drive", count: 1, ejectPath: "/Volumes/Backup Drive" },
      { id: "e3", severity: "Warning", time: "1:16:40 PM", source: "Downloads", message: "New installer Setup.pkg is unsigned and quarantined.", count: 2, ignoreKey: "Setup.pkg", ignoreLabel: "Setup.pkg" },
      { id: "e4", severity: "Info", time: "12:02:19 PM", source: "System", message: "Lock session summary recorded.", count: 1 }
    ],
    systemErrors: [
      { time: "2:11:04 PM", message: "Example subsystem reported a recoverable error.", subsystem: "com.apple.sample", count: 1 }
    ],
    ignored: [],
    alertToggles: {},
    privacy: [
      { device: "Microphone", app: "Unknown app", text: "On Dec 28, 3:12 PM · still on", active: true },
      { device: "Camera", app: "FaceTime", text: "On Dec 28, 1:04 PM · Off 1:18 PM", active: false }
    ],
    bluetooth: [
      { name: "AirPods Pro", kind: "Headphones", left: 82, right: 79, case: 64 },
      { name: "Magic Mouse", kind: "Mouse", battery: 71 }
    ],
    downloads: [
      { name: "Xcode.xip", kind: "File", size: "3.1 GB" },
      { name: "Screenshots", kind: "Folder", size: "840 MB" },
      { name: "Setup.pkg", kind: "File", size: "126 MB" }
    ],
    theme: {
      preset: "Midnight",
      ...PRESETS.Midnight,
      openEffect: "Dynamic Spring",
      swipeEffect: "Slide & Scale",
      menuBarLabel: "Icon only",
      menuBarStats: "On hover"
    },
    walkthrough: !localStorageSafe("mcdWalkthroughDone"),
    walkPage: 0,
    walkNotify: "Allow notifications",
    walkNotifyNote: "",
    walkLoginNote: "",
    shortcut: "",
    recordingShortcut: false,
    dialog: null,
    toast: "",
    sliderDrag: false,
    justOpened: false,
    hoverTimer: 0
  };

  ALERT_NOTIFY.concat(ALERT_QUIET).forEach((title, index) => {
    state.alertToggles[title] = index < ALERT_NOTIFY.length;
  });

  seedSamples();

  function localStorageSafe(key) {
    try { return localStorage.getItem(key); } catch (error) { return null; }
  }
  function setLocal(key, value) {
    try { localStorage.setItem(key, value); } catch (error) {}
  }

  function seedSamples() {
    const now = Date.now();
    for (let i = 30; i >= 0; i -= 1) {
      state.samples.push({
        date: new Date(now - i * 120000),
        cpu: 28 + Math.round(Math.sin(i / 3) * 8 + (i % 4)),
        ram: 58 + (i % 5),
        thermal: "Nominal",
        top: i % 2 ? "Safari" : "Xcode"
      });
    }
  }

  function ramPercent() { return Math.round(state.ram); }
  function usedRAM() { return (state.totalRAM * state.ram) / 100; }
  function cpuInt() { return Math.round(state.cpu); }

  function homeStatus() {
    if (state.thermal === "Critical") {
      return { title: "Mac is overheating", detail: "Temperature is critical. Close heavy apps and give the Mac a few minutes to cool.", action: "See CPU details", tint: state.theme.critical, go: "cpu" };
    }
    if (state.thermal === "Serious") {
      return { title: "Mac is running hot", detail: state.topName + " is using the most processor time right now.", action: "See CPU details", tint: state.theme.warning, go: "cpu" };
    }
    if (state.cpu >= state.cpuThreshold) {
      return { title: "CPU is busy", detail: "Processor use is above your alert line. " + state.topName + " is the busiest app.", action: "Open Apps", tint: state.theme.warning, go: "apps" };
    }
    if (state.ram >= state.ramThreshold) {
      return { title: "Memory is under pressure", detail: "A lot of memory is in use, which can make apps feel slower.", action: "Open Apps", tint: state.theme.warning, go: "apps" };
    }
    return { title: "All good", detail: "CPU, memory, and temperature look comfortable.", action: "See last hour", tint: state.theme.good, go: "cpu" };
  }

  function latestAlert() {
    const entry = state.events.find((item) => item.severity !== "Info") || state.events[0];
    return entry ? "Latest alert: " + entry.message : "";
  }

  function applyThemeVars(el) {
    const t = state.theme;
    el.style.setProperty("--mcd-accent", t.accent);
    el.style.setProperty("--mcd-text", t.text);
    el.style.setProperty("--mcd-card", t.card);
    el.style.setProperty("--mcd-good", t.good);
    el.style.setProperty("--mcd-warning", t.warning);
    el.style.setProperty("--mcd-critical", t.critical);
    el.style.setProperty("--mcd-radius", t.radius + "px");
    el.style.setProperty("--mcd-gap", t.spacing === "Comfortable" ? "12px" : "8px");
    el.style.setProperty("--mcd-pad", t.spacing === "Comfortable" ? "12px" : "10px");
    el.style.setProperty("--mcd-on-accent", luminance(t.accent) > 0.55 ? "#1C1C1E" : "#FFFFFF");
    el.style.color = t.text;
    el.style.background = [
      "radial-gradient(280px 220px at 0% 0%, " + hexAlpha(t.accent, 0.28) + ", transparent 70%)",
      "radial-gradient(240px 200px at 100% 100%, " + hexAlpha(t.good, 0.12) + ", transparent 70%)",
      hexAlpha(t.background, t.opacity)
    ].join(", ");
  }

  function luminance(hex) {
    const n = hex.replace("#", "");
    const r = parseInt(n.slice(0, 2), 16) / 255;
    const g = parseInt(n.slice(2, 4), 16) / 255;
    const b = parseInt(n.slice(4, 6), 16) / 255;
    const f = (v) => (v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4));
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
  }

  function hexAlpha(hex, opacity) {
    const n = hex.replace("#", "");
    const r = parseInt(n.slice(0, 2), 16);
    const g = parseInt(n.slice(2, 4), 16);
    const b = parseInt(n.slice(4, 6), 16);
    return "rgba(" + r + "," + g + "," + b + "," + opacity + ")";
  }

  function shieldTitle() {
    const showStats = state.theme.menuBarStats === "Always" || (state.theme.menuBarStats === "On hover" && state.hoveringShield);
    if (showStats) return "CPU " + cpuInt() + "%  RAM " + ramPercent() + "%";
    if (state.theme.menuBarLabel === "Icon with CPU %") return cpuInt() + "%";
    return "";
  }

  function clockText() {
    return new Date().toLocaleString("en-US", { weekday: "short", hour: "numeric", minute: "2-digit" });
  }

  function scaleDesktop() {
    const width = outer.getBoundingClientRect().width || outer.clientWidth;
    const scale = width / 1120;
    root.style.transform = "scale(" + scale + ")";
    outer.style.height = Math.ceil(640 * scale) + "px";
  }

  function note(text) {
    state.toast = text;
    renderToast();
    clearTimeout(note.timer);
    note.timer = setTimeout(() => {
      state.toast = "";
      renderToast();
    }, 2600);
  }

  function renderToast() {
    const existing = root.querySelector(".mcd-toast");
    if (existing) existing.remove();
    if (!state.toast) return;
    const toast = document.createElement("div");
    toast.className = "mcd-toast";
    toast.textContent = state.toast;
    root.appendChild(toast);
  }

  function contentEl() { return root.querySelector(".mcd-content"); }

  function renderShell() {
    const scroll = contentEl() ? contentEl().scrollTop : 0;
    root.innerHTML = "";
    const bar = document.createElement("div");
    bar.className = "mcd-menubar";
    bar.innerHTML = '<div class="mcd-menubar-left"><strong>Mac</strong><span>Finder</span></div><div class="mcd-menubar-right"></div>';
    const right = bar.querySelector(".mcd-menubar-right");
    if (state.running) {
      const shield = document.createElement("button");
      shield.type = "button";
      shield.className = "mcd-shield" + (state.panelOpen ? " mcd-open" : "");
      shield.setAttribute("aria-label", "MacCheck");
      shield.innerHTML = shieldSVG() + '<span class="mcd-shield-title"></span>';
      shield.addEventListener("mouseenter", () => {
        clearTimeout(state.hoverTimer);
        state.hoveringShield = true;
        patchMenu();
      });
      shield.addEventListener("mouseleave", () => {
        clearTimeout(state.hoverTimer);
        state.hoverTimer = setTimeout(() => {
          state.hoveringShield = false;
          patchMenu();
        }, 400);
      });
      shield.addEventListener("click", () => {
        state.panelOpen = !state.panelOpen;
        state.justOpened = state.panelOpen;
        renderShell();
      });
      right.appendChild(shield);
    }
    const clock = document.createElement("span");
    clock.className = "mcd-clock";
    clock.textContent = clockText();
    right.appendChild(clock);
    root.appendChild(bar);

    if (!state.running) {
      const quit = document.createElement("div");
      quit.className = "mcd-quit";
      quit.innerHTML = '<div class="mcd-dialog"><p>MacCheck has quit.</p><button class="mcd-btn mcd-btn-primary" type="button">Reopen MacCheck</button></div>';
      quit.querySelector("button").addEventListener("click", () => {
        state.running = true;
        state.panelOpen = true;
        state.justOpened = true;
        renderShell();
      });
      root.appendChild(quit);
      renderToast();
      scaleDesktop();
      return;
    }

    if (state.panelOpen) root.appendChild(buildPanel());
    if (state.walkthrough) root.appendChild(buildWalkthrough());
    if (state.dialog) root.appendChild(buildDialog());
    renderToast();
    patchMenu();
    const content = contentEl();
    if (content) content.scrollTop = scroll;
    scaleDesktop();
  }

  function shieldSVG() {
    return '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 2l8 3v6c0 5.2-3.2 9.4-8 11-4.8-1.6-8-5.8-8-11V5l8-3zm-1.1 13.2l5.4-5.4-1.4-1.4-4 4-1.8-1.8-1.4 1.4 3.2 3.2z"/></svg>';
  }

  function iconSVG(name) {
    const paths = {
      home: "M4 11.5L12 4l8 7.5V20a1 1 0 0 1-1 1h-5v-6H10v6H5a1 1 0 0 1-1-1z",
      apps: "M4 4h7v7H4zm9 0h7v7h-7zM4 13h7v7H4zm9 0h7v7h-7z",
      bell: "M12 3a5 5 0 0 1 5 5v3.2l1.6 2.4H5.4L7 11.2V8a5 5 0 0 1 5-5zm-2 15a2 2 0 0 0 4 0z",
      more: "M6 12a1.6 1.6 0 1 1 0-3.2A1.6 1.6 0 0 1 6 12zm6 0a1.6 1.6 0 1 1 0-3.2A1.6 1.6 0 0 1 12 12zm6 0a1.6 1.6 0 1 1 0-3.2A1.6 1.6 0 0 1 18 12z",
      gear: "M10.2 2h3.6l.5 2.3 1.7.7 2-1.3 2.5 2.5-1.3 2 .7 1.7L22 10.2v3.6l-2.3.5-.7 1.7 1.3 2-2.5 2.5-2-1.3-1.7.7-.5 2.3h-3.6l-.5-2.3-1.7-.7-2 1.3-2.5-2.5 1.3-2-.7-1.7L2 13.8v-3.6l2.3-.5.7-1.7-1.3-2L6.2 3.5l2 1.3 1.7-.7zm1.8 6.4A3.6 3.6 0 1 0 12 15.6 3.6 3.6 0 0 0 12 8.4z",
      power: "M11 3h2v9h-2zm-4.2 2.4l1.4 1.4A6 6 0 1 0 15.8 6.8l1.4-1.4a8 8 0 1 1-10.4 0z",
      check: "M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18zm-1.2 12.2l5.2-5.2-1.4-1.4-3.8 3.8-1.8-1.8-1.4 1.4z",
      cpu: "M8 3h2v2h4V3h2v2h2v2h2v2h-2v4h2v2h-2v2h-2v2h-2v-2H10v2H8v-2H6v-2H4v-2h2V9H4V7h2V5h2zm0 4v10h8V7z",
      memory: "M4 7h16v10H4zm2 2v6h2V9zm4 0v6h2V9zm4 0v6h2V9z",
      battery: "M3 8h15v8H3zm16 2h2v4h-2zM5 10v4h8v-4z",
      warn: "M12 3l10 18H2zm-1 6v5h2V9zm0 7v2h2v-2z"
    };
    return '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' + (paths[name] || paths.more) + '"/></svg>';
  }

  function patchMenu() {
    const title = root.querySelector(".mcd-shield-title");
    const clock = root.querySelector(".mcd-clock");
    if (title) title.textContent = shieldTitle();
    if (clock) clock.textContent = clockText();
  }

  function buildPanel() {
    const panel = document.createElement("div");
    panel.className = "mcd-panel mcd-visible";
    if (state.justOpened) {
      if (state.theme.openEffect === "Dynamic Spring") panel.classList.add("mcd-open-spring");
      if (state.theme.openEffect === "Fluid Blur") panel.classList.add("mcd-open-blur");
      if (state.theme.openEffect === "Elastic Notch") panel.classList.add("mcd-open-notch");
      state.justOpened = false;
    }
    applyThemeVars(panel);
    if (state.theme.style === "Glass") panel.style.backdropFilter = "blur(18px)";

    const side = document.createElement("aside");
    side.className = "mcd-sidebar";
    side.style.background = hexAlpha(state.theme.accent, 0.08);
    side.innerHTML = '<div class="mcd-brand">' + shieldSVG() + '<div><strong>MacCheck</strong><div class="mcd-watching"><span class="mcd-dot"></span>Watching</div></div></div>';
    [["home", "Home", "home"], ["apps", "Apps", "apps"], ["alerts", "Alerts", "bell"], ["more", "More", "more"]].forEach(([id, label, icon]) => {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "mcd-navbtn" + (state.tab === id && !state.settings ? " mcd-active" : "");
      if (state.tab === id && !state.settings) {
        btn.style.background = state.theme.accent;
        btn.style.color = luminance(state.theme.accent) > 0.55 ? "#1C1C1E" : "#FFFFFF";
      }
      btn.innerHTML = iconSVG(icon) + "<span></span>";
      btn.querySelector("span").textContent = label;
      btn.addEventListener("click", () => {
        state.tab = id;
        state.settings = false;
        state.lastHour = false;
        state.homeDetail = null;
        state.more = null;
        renderShell();
      });
      side.appendChild(btn);
    });
    const spacer = document.createElement("div");
    spacer.className = "mcd-spacer";
    side.appendChild(spacer);
    side.appendChild(utilButton("Settings", () => {
      state.settings = true;
      state.lastHour = false;
      state.homeDetail = null;
      renderShell();
    }, state.settings));
    side.appendChild(utilButton("Quit", () => {
      state.running = false;
      state.panelOpen = false;
      renderShell();
    }, false));

    const content = document.createElement("div");
    content.className = "mcd-content" + (!state.settings && !state.lastHour && !state.homeDetail && state.tab === "home" ? " mcd-home" : "");
    fillContent(content);
    panel.appendChild(side);
    panel.appendChild(content);
    return panel;
  }

  function utilButton(label, onClick, highlighted) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "mcd-utilbtn";
    btn.innerHTML = iconSVG(label === "Settings" ? "gear" : "power") + "<span></span>";
    btn.querySelector("span").textContent = label;
    if (highlighted) btn.style.color = state.theme.accent;
    btn.addEventListener("click", onClick);
    return btn;
  }

  function fillContent(content) {
    if (state.lastHour) return renderLastHour(content);
    if (state.settings) return renderSettings(content);
    if (state.homeDetail) return renderDetail(content);
    if (state.tab === "home") return renderHome(content);
    if (state.tab === "apps") return renderApps(content);
    if (state.tab === "alerts") return renderAlerts(content);
    return renderMore(content);
  }

  function pill(label, role, onClick) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "mcd-btn " + (role === "primary" ? "mcd-btn-primary" : role === "danger" ? "mcd-btn-danger" : "mcd-btn-secondary");
    btn.textContent = label;
    btn.addEventListener("click", onClick);
    return btn;
  }

  function renderHome(content) {
    const status = homeStatus();
    const banner = document.createElement("div");
    banner.className = "mcd-banner";
    banner.style.setProperty("--mcd-banner-tint", status.tint);
    banner.innerHTML = '<div class="mcd-banner-icon"></div><div><h3></h3><p></p></div>';
    banner.querySelector(".mcd-banner-icon").innerHTML = iconSVG(status.title === "All good" ? "check" : "warn");
    banner.querySelector("h3").textContent = status.title;
    banner.querySelector("h3").style.color = status.tint;
    banner.querySelector("p").textContent = status.detail;
    const action = pill(status.action, "primary", () => {
      if (status.go === "apps") { state.tab = "apps"; renderShell(); }
      else { state.homeDetail = "cpu"; renderShell(); }
    });
    banner.querySelector("div:last-child").appendChild(action);
    content.appendChild(banner);

    const tiles = document.createElement("div");
    tiles.className = "mcd-tiles";
    tiles.appendChild(tile("CPU", cpuInt() + "%", state.cpu / 100, state.cpu >= state.cpuThreshold ? state.theme.warning : state.theme.accent, "cpu"));
    tiles.appendChild(tile("Memory", ramPercent() + "%", state.ram / 100, state.ram >= state.ramThreshold ? state.theme.warning : state.theme.accent, "memory"));
    tiles.appendChild(tile("Battery", Math.round(state.battery) + "%", state.battery / 100, state.theme.accent, "battery"));
    content.appendChild(tiles);

    const alert = latestAlert();
    if (alert) {
      const row = document.createElement("div");
      row.className = "mcd-latest";
      row.innerHTML = iconSVG("bell") + "<span></span>";
      row.querySelector("span").textContent = alert;
      content.appendChild(row);
    }
  }

  function tile(title, value, progress, tint, detail) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "mcd-tile";
    btn.dataset.tile = detail;
    btn.innerHTML = '<div class="mcd-tile-top"><span class="mcd-tile-icon"></span><span></span></div><div class="mcd-tile-value"></div><div class="mcd-tiny">See details</div>';
    btn.querySelector(".mcd-tile-icon").innerHTML = iconSVG(detail);
    btn.querySelector(".mcd-tile-icon").style.color = tint;
    btn.querySelector(".mcd-tile-top span:last-child").textContent = title;
    btn.querySelector(".mcd-tile-value").appendChild(ring(progress, tint));
    const strong = document.createElement("strong");
    strong.textContent = value;
    strong.style.color = tint;
    btn.querySelector(".mcd-tile-value").appendChild(strong);
    btn.addEventListener("click", () => { state.homeDetail = detail; renderShell(); });
    return btn;
  }

  function ring(progress, tint) {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("viewBox", "0 0 36 36");
    svg.setAttribute("class", "mcd-ring");
    const bg = document.createElementNS("http://www.w3.org/2000/svg", "circle");
    bg.setAttribute("cx", "18"); bg.setAttribute("cy", "18"); bg.setAttribute("r", "14");
    bg.setAttribute("fill", "none"); bg.setAttribute("stroke", "rgba(255,255,255,0.12)"); bg.setAttribute("stroke-width", "5");
    const fg = document.createElementNS("http://www.w3.org/2000/svg", "circle");
    fg.setAttribute("cx", "18"); fg.setAttribute("cy", "18"); fg.setAttribute("r", "14");
    fg.setAttribute("fill", "none"); fg.setAttribute("stroke", tint); fg.setAttribute("stroke-width", "5");
    fg.setAttribute("stroke-linecap", "round");
    const circ = 2 * Math.PI * 14;
    fg.setAttribute("stroke-dasharray", String(circ));
    fg.setAttribute("stroke-dashoffset", String(circ * (1 - Math.min(1, Math.max(0, progress)))));
    svg.appendChild(bg); svg.appendChild(fg);
    return svg;
  }

  function renderDetail(content) {
    const titles = { cpu: "CPU", memory: "Memory", battery: "Battery", storage: "Storage" };
    const head = document.createElement("div");
    head.className = "mcd-row";
    head.appendChild(pill("Back", "secondary", () => { state.homeDetail = null; renderShell(); }));
    const title = document.createElement("strong");
    title.textContent = titles[state.homeDetail];
    head.appendChild(title);
    head.appendChild(pill("Last hour", "secondary", () => { state.lastHour = true; renderShell(); }));
    content.appendChild(head);

    const card = document.createElement("div");
    card.className = "mcd-card mcd-stack";
    if (state.homeDetail === "cpu") {
      card.appendChild(spark(state.samples.map((s) => s.cpu), state.theme.accent));
      card.appendChild(text("CPU is at " + cpuInt() + "%.", "mcd-live-detail"));
    } else if (state.homeDetail === "memory") {
      card.appendChild(spark(state.samples.map((s) => s.ram), state.theme.accent));
      card.appendChild(text("Memory is using " + usedRAM().toFixed(1) + " of " + state.totalRAM + " GB.", "mcd-live-detail"));
    } else if (state.homeDetail === "battery") {
      card.appendChild(text(state.batterySummary || "4.8W · 91% · 214", "mcd-h"));
      card.appendChild(text("This is the Mac battery charge, health, and cycle count.", "mcd-tiny"));
    }
    content.appendChild(card);

    const net = document.createElement("div");
    net.className = "mcd-card mcd-stack";
    net.innerHTML = "<strong class='mcd-tiny'>Network</strong>";
    net.appendChild(text("Download " + state.download + " · Upload " + state.upload, "mcd-small"));
    net.appendChild(text("Temperature: Normal", "mcd-small"));
    content.appendChild(net);

    const proc = document.createElement("div");
    proc.className = "mcd-card mcd-stack";
    proc.appendChild(text("Busiest app", "mcd-tiny"));
    proc.appendChild(text(state.topName, "mcd-small"));
    let details = false;
    const detailBtn = pill("Show details", "secondary", () => {
      details = !details;
      detailBtn.textContent = details ? "Hide details" : "Show details";
      extra.hidden = !details;
    });
    proc.appendChild(detailBtn);
    const extra = document.createElement("div");
    extra.hidden = true;
    extra.appendChild(text("Process ID " + state.topPID, "mcd-tiny"));
    extra.appendChild(text(state.topSignature, "mcd-tiny"));
    proc.appendChild(extra);
    proc.appendChild(pill("Force Quit", "danger", () => {
      state.dialog = { kind: "force", name: state.topName, pid: state.topPID };
      renderShell();
    }));
    content.appendChild(proc);
  }

  function text(value, className) {
    const el = document.createElement("div");
    el.className = className || "";
    el.textContent = value;
    return el;
  }

  function spark(values, color) {
    const canvas = document.createElement("canvas");
    canvas.className = "mcd-spark";
    canvas.width = 440; canvas.height = 34;
    const ctx = canvas.getContext("2d");
    ctx.strokeStyle = color;
    ctx.lineWidth = 2;
    ctx.beginPath();
    values.forEach((value, index) => {
      const x = (index / Math.max(1, values.length - 1)) * 440;
      const y = 32 - (value / 100) * 30;
      if (index === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
    });
    ctx.stroke();
    return canvas;
  }

  function renderLastHour(content) {
    const head = document.createElement("div");
    head.className = "mcd-row";
    head.appendChild(pill("Back", "secondary", () => { state.lastHour = false; renderShell(); }));
    head.appendChild(text("Last hour", "mcd-small"));
    content.appendChild(head);
    const canvas = document.createElement("canvas");
    canvas.className = "mcd-chart";
    canvas.width = 440; canvas.height = 160;
    content.appendChild(canvas);
    const legend = document.createElement("div");
    legend.className = "mcd-tiny";
    legend.textContent = "CPU    Memory";
    content.appendChild(legend);
    const readout = document.createElement("div");
    readout.className = "mcd-chart-readout mcd-small";
    readout.textContent = "Hover the chart to see the top process at that moment.";
    content.appendChild(readout);
    drawChart(canvas);
    canvas.addEventListener("mousemove", (event) => {
      const rect = canvas.getBoundingClientRect();
      const x = (event.clientX - rect.left) / rect.width;
      const index = Math.round(x * (state.samples.length - 1));
      const sample = state.samples[Math.max(0, Math.min(state.samples.length - 1, index))];
      readout.textContent = sample.date.toLocaleTimeString() + " · CPU " + Math.round(sample.cpu) + "% · Memory " + Math.round(sample.ram) + "% · " + sample.thermal + " · Top process: " + sample.top;
      drawChart(canvas, index);
    });
    canvas.addEventListener("mouseleave", () => {
      readout.textContent = "Hover the chart to see the top process at that moment.";
      drawChart(canvas);
    });
  }

  function drawChart(canvas, hoverIndex) {
    const ctx = canvas.getContext("2d");
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    const draw = (key, color) => {
      ctx.beginPath();
      ctx.strokeStyle = color;
      ctx.lineWidth = 2;
      state.samples.forEach((sample, index) => {
        const x = (index / Math.max(1, state.samples.length - 1)) * canvas.width;
        const y = canvas.height - 8 - (sample[key] / 100) * (canvas.height - 16);
        if (index === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
      });
      ctx.stroke();
    };
    draw("cpu", state.theme.accent);
    draw("ram", state.theme.accent + "99");
    if (hoverIndex != null) {
      const x = (hoverIndex / Math.max(1, state.samples.length - 1)) * canvas.width;
      ctx.strokeStyle = "rgba(255,255,255,0.35)";
      ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, canvas.height); ctx.stroke();
    }
  }

  function renderApps(content) {
    const head = document.createElement("div");
    head.className = "mcd-row";
    head.appendChild(text("Apps", "mcd-h"));
    head.appendChild(pill(state.boostMuted ? "Boost on" : "Boost", "secondary", () => {
      state.dialog = { kind: "boost" };
      renderShell();
    }));
    content.appendChild(head);

    const awake = document.createElement("div");
    awake.className = "mcd-card mcd-stack";
    awake.appendChild(text("Keeping Your Mac Awake", "mcd-small"));
    if (!state.assertions.length) awake.appendChild(text("Nothing is keeping your Mac awake.", "mcd-tiny"));
    state.assertions.forEach((item) => {
      awake.appendChild(text(item.name + " · " + item.heldFor, "mcd-small"));
      awake.appendChild(text(item.reason, "mcd-tiny"));
    });
    content.appendChild(awake);

    const sort = document.createElement("div");
    sort.className = "mcd-row";
    sort.appendChild(text("Apps are sorted by current CPU and memory impact.", "mcd-tiny"));
    sort.appendChild(pill(state.showAppDetails ? "Hide details" : "Show details", "secondary", () => {
      state.showAppDetails = !state.showAppDetails;
      renderShell();
    }));
    content.appendChild(sort);

    if (!state.apps.length) content.appendChild(text("No user-facing apps are open.", "mcd-tiny"));
    state.apps.forEach((app) => {
      const card = document.createElement("div");
      card.className = "mcd-card mcd-stack";
      card.dataset.pid = String(app.pid);
      const row = document.createElement("div");
      row.className = "mcd-row";
      row.appendChild(text(app.name, "mcd-small"));
      const badge = document.createElement("span");
      badge.className = "mcd-badge";
      badge.textContent = app.impact;
      badge.style.color = app.impact === "Heavy" ? state.theme.critical : app.impact === "Moderate" ? state.theme.warning : state.theme.good;
      row.appendChild(badge);
      card.appendChild(row);
      const stats = text("CPU " + app.cpu.toFixed(1) + "%    RAM " + Math.round(app.ram) + " MB", "mcd-tiny mcd-app-stats");
      card.appendChild(stats);
      if (app.tip) card.appendChild(text(app.tip, "mcd-tiny"));
      if (state.showAppDetails) card.appendChild(text("Process ID " + app.pid, "mcd-tiny"));
      const actions = document.createElement("div");
      actions.className = "mcd-row";
      actions.appendChild(pill("Quit", "secondary", () => quitApp(app.pid)));
      actions.appendChild(pill("Force Quit", "danger", () => {
        state.dialog = { kind: "force", name: app.name, pid: app.pid };
        renderShell();
      }));
      card.appendChild(actions);
      content.appendChild(card);
    });
  }

  function quitApp(pid) {
    state.apps = state.apps.filter((app) => app.pid !== pid);
    if (state.topPID === pid) {
      const next = state.apps[0];
      state.topName = next ? next.name : "None";
      state.topPID = next ? next.pid : 0;
    }
    renderShell();
  }

  function filteredEvents() {
    const query = state.search.trim().toLowerCase();
    return state.events.filter((entry) => {
      if (state.ignored.some((item) => item.key === entry.ignoreKey)) return false;
      if (state.severity !== "All" && entry.severity !== state.severity) return false;
      if (!query) return true;
      return [entry.source, entry.message, entry.severity, entry.time].join(" ").toLowerCase().includes(query);
    });
  }

  function renderAlerts(content) {
    const checkup = document.createElement("div");
    checkup.className = "mcd-card mcd-stack";
    checkup.appendChild(text("Security Checkup", "mcd-small"));
    [
      ["FileVault", "On", "The startup disk is encrypted."],
      ["Gatekeeper", "On", "macOS checks apps before they open."],
      ["SIP", "On", "System files are protected from modification."],
      ["Firewall", "On", "Incoming connections are filtered."]
    ].forEach((row) => {
      const line = document.createElement("div");
      line.className = "mcd-check-row";
      line.innerHTML = "<strong></strong><span></span><span></span>";
      line.children[0].textContent = row[0];
      line.children[1].textContent = row[1];
      line.children[1].style.color = state.theme.good;
      line.children[2].textContent = row[2];
      checkup.appendChild(line);
    });
    content.appendChild(checkup);

    const searchRow = document.createElement("div");
    searchRow.className = "mcd-row";
    const search = document.createElement("input");
    search.className = "mcd-input";
    search.placeholder = "Search events";
    search.value = state.search;
    search.addEventListener("input", () => {
      state.search = search.value;
      refreshAlertList();
    });
    searchRow.appendChild(search);
    searchRow.appendChild(pill(state.showAlertDetails ? "Hide details" : "Show details", "secondary", () => {
      state.showAlertDetails = !state.showAlertDetails;
      renderShell();
    }));
    content.appendChild(searchRow);

    const filterRow = document.createElement("div");
    filterRow.className = "mcd-row";
    const select = document.createElement("select");
    select.className = "mcd-select";
    ["All", "Info", "Warning", "Error", "Critical"].forEach((value) => {
      const option = document.createElement("option");
      option.value = value;
      option.textContent = value;
      if (state.severity === value) option.selected = true;
      select.appendChild(option);
    });
    select.addEventListener("change", () => {
      state.severity = select.value;
      refreshAlertList();
    });
    filterRow.appendChild(select);
    filterRow.appendChild(pill("Export", "secondary", exportCSV));
    content.appendChild(filterRow);

    if (state.showAlertDetails) {
      const logs = document.createElement("div");
      logs.className = "mcd-card mcd-stack";
      logs.appendChild(text("System log errors", "mcd-small"));
      state.systemErrors.forEach((error) => {
        logs.appendChild(text(error.time, "mcd-tiny"));
        logs.appendChild(text(error.message, "mcd-small"));
        logs.appendChild(text(error.subsystem, "mcd-tiny"));
      });
      content.appendChild(logs);
    }

    const list = document.createElement("div");
    list.className = "mcd-alert-list mcd-stack";
    content.appendChild(list);
    fillAlertList(list);
  }

  function refreshAlertList() {
    const list = root.querySelector(".mcd-alert-list");
    if (list) fillAlertList(list);
  }

  function fillAlertList(list) {
    list.innerHTML = "";
    const events = filteredEvents();
    if (!events.length) {
      list.appendChild(text(state.events.length ? "No events match this search." : "No events yet.", "mcd-tiny"));
      return;
    }
    events.forEach((entry) => {
      const card = document.createElement("div");
      card.className = "mcd-card mcd-stack";
      const top = document.createElement("div");
      top.className = "mcd-row";
      const sev = text(entry.severity, "mcd-tiny");
      sev.style.color = entry.severity === "Warning" ? state.theme.warning : entry.severity === "Info" ? "" : state.theme.critical;
      top.appendChild(sev);
      top.appendChild(text(entry.time, "mcd-tiny"));
      card.appendChild(top);
      card.appendChild(text(entry.message + (entry.count > 1 ? "  ×" + entry.count : ""), "mcd-small"));
      if (state.showAlertDetails) card.appendChild(text(entry.source, "mcd-tiny"));
      const actions = document.createElement("div");
      actions.className = "mcd-row";
      if (entry.ejectPath) actions.appendChild(pill("Eject", "secondary", () => note("Eject works in the real app.")));
      if (entry.ignoreKey) actions.appendChild(pill("Ignore this app/item", "secondary", () => {
        state.ignored.push({ key: entry.ignoreKey, label: entry.ignoreLabel || entry.ignoreKey });
        renderShell();
      }));
      card.appendChild(actions);
      list.appendChild(card);
    });
  }

  function exportCSV() {
    const rows = ["timestamp,severity,source,message,count"];
    filteredEvents().forEach((entry) => {
      rows.push([entry.time, entry.severity, entry.source, entry.message, String(entry.count)].map(csvEscape).join(","));
    });
    const blob = new Blob([rows.join("\n")], { type: "text/csv" });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = "MacCheck-EventLog.csv";
    link.click();
    URL.revokeObjectURL(url);
  }

  function csvEscape(value) {
    if (/[",\n]/.test(value)) return '"' + value.replace(/"/g, '""') + '"';
    return value;
  }

  function renderMore(content) {
    if (!state.more) {
      [
        ["storage", "Storage", "Disk space and the largest items in Downloads"],
        ["privacy", "Camera and mic history", "When the camera or microphone turned on and off"],
        ["bluetooth", "Bluetooth batteries", "AirPods, mouse, and keyboard battery levels"],
        ["weekly", "Weekly report", "Alerts, busy apps, and battery health"]
      ].forEach((item) => {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "mcd-card mcd-more-item";
        btn.innerHTML = '<span class="mcd-iconbox">›</span><span><strong></strong><div class="mcd-tiny"></div></span>';
        btn.querySelector("strong").textContent = item[1];
        btn.querySelector(".mcd-tiny").textContent = item[2];
        btn.addEventListener("click", () => { state.more = item[0]; renderShell(); });
        content.appendChild(btn);
      });
      content.appendChild(text("More tools will appear here. MacCheck never deletes files.", "mcd-tiny"));
      return;
    }

    content.appendChild(pill("Back", "secondary", () => { state.more = null; renderShell(); }));
    if (state.more === "storage") renderStorage(content);
    if (state.more === "privacy") renderPrivacy(content);
    if (state.more === "bluetooth") renderBluetooth(content);
    if (state.more === "weekly") renderWeekly(content);
  }

  function renderStorage(content) {
    const card = document.createElement("div");
    card.className = "mcd-card mcd-stack";
    const head = document.createElement("div");
    head.className = "mcd-row";
    head.appendChild(text("Storage", "mcd-small"));
    head.appendChild(pill("Refresh", "secondary", () => note("Storage refresh uses sample data in this demo.")));
    card.appendChild(head);
    card.appendChild(text("Used    " + state.usedGB + " GB", "mcd-tiny"));
    card.appendChild(text("Free    " + state.freeGB + " GB", "mcd-tiny"));
    card.appendChild(text("Total    " + state.totalGB + " GB", "mcd-tiny"));
    card.appendChild(text(Math.round((state.usedGB / state.totalGB) * 100) + "% used", "mcd-tiny"));
    card.appendChild(text("Low-space alert below " + state.diskThreshold + " GB free", "mcd-tiny"));
    const slider = document.createElement("input");
    slider.type = "range"; slider.min = "1"; slider.max = "100"; slider.step = "1"; slider.value = String(state.diskThreshold);
    slider.addEventListener("pointerdown", () => { state.sliderDrag = true; });
    slider.addEventListener("pointerup", () => { state.sliderDrag = false; });
    slider.addEventListener("input", () => { state.diskThreshold = Number(slider.value); });
    card.appendChild(slider);
    content.appendChild(card);

    const downloads = document.createElement("div");
    downloads.className = "mcd-card mcd-stack";
    downloads.appendChild(text("Largest in Downloads", "mcd-small"));
    state.downloads.forEach((item) => {
      const row = document.createElement("div");
      row.className = "mcd-row";
      const label = document.createElement("div");
      label.appendChild(text(item.name, "mcd-small"));
      label.appendChild(text(item.kind + " · " + item.size, "mcd-tiny"));
      row.appendChild(label);
      row.appendChild(pill("Reveal", "secondary", () => note("Reveal in Finder works in the real app.")));
      downloads.appendChild(row);
    });
    content.appendChild(downloads);
  }

  function renderPrivacy(content) {
    const card = document.createElement("div");
    card.className = "mcd-card mcd-stack";
    card.appendChild(text("Camera & Mic History", "mcd-small"));
    card.appendChild(text("Camera Off    Mic On", "mcd-tiny"));
    card.appendChild(text("App names appear only when MacCheck can identify the client reliably.", "mcd-tiny"));
    state.privacy.forEach((entry) => {
      card.appendChild(text(entry.device + "    " + entry.app, "mcd-small"));
      card.appendChild(text(entry.text, "mcd-tiny"));
    });
    content.appendChild(card);
  }

  function renderBluetooth(content) {
    const card = document.createElement("div");
    card.className = "mcd-card mcd-stack";
    const head = document.createElement("div");
    head.className = "mcd-row";
    head.appendChild(text("Bluetooth Batteries", "mcd-small"));
    head.appendChild(pill("Refresh", "secondary", () => note("Bluetooth refresh uses sample data in this demo.")));
    card.appendChild(head);
    state.bluetooth.forEach((device) => {
      card.appendChild(text(device.name, "mcd-small"));
      card.appendChild(text(device.kind, "mcd-tiny"));
      if (device.battery) card.appendChild(text(device.battery + "%", "mcd-tiny"));
      else card.appendChild(text("Left " + device.left + "% · Right " + device.right + "% · Case " + device.case + "%", "mcd-tiny"));
    });
    content.appendChild(card);
  }

  function renderWeekly(content) {
    const card = document.createElement("div");
    card.className = "mcd-card mcd-stack";
    const head = document.createElement("div");
    head.className = "mcd-row";
    head.appendChild(text("Weekly Report", "mcd-small"));
    head.appendChild(pill("Export PDF", "secondary", () => note("Export PDF works in the real app.")));
    card.appendChild(head);
    card.appendChild(text("Dec 22 to Dec 28", "mcd-tiny"));
    card.appendChild(text("Alerts: 6", "mcd-small"));
    card.appendChild(text("Privacy    3", "mcd-tiny"));
    card.appendChild(text("Downloads    2", "mcd-tiny"));
    card.appendChild(text("USB    1", "mcd-tiny"));
    card.appendChild(text("Busiest apps", "mcd-small"));
    card.appendChild(text("Xcode    18× · 22% CPU", "mcd-tiny"));
    card.appendChild(text("Safari    14× · 11% CPU", "mcd-tiny"));
    card.appendChild(text("Battery health", "mcd-small"));
    card.appendChild(text("Latest    91%", "mcd-tiny"));
    card.appendChild(text("Average    91%", "mcd-tiny"));
    card.appendChild(text("Range    90%–92%", "mcd-tiny"));
    card.appendChild(text("Cycles    214", "mcd-tiny"));
    content.appendChild(card);
  }

  function renderSettings(content) {
    content.classList.add("mcd-settings");
    content.appendChild(pill("Back", "secondary", () => { state.settings = false; renderShell(); }));

    const appearance = card("Appearance");
    appearance.appendChild(preview());
    appearance.appendChild(selectRow("Preset", ["Midnight", "Glass", "Light", "Custom"], state.theme.preset, (value) => {
      if (value !== "Custom") Object.assign(state.theme, PRESETS[value], { preset: value });
      else state.theme.preset = "Custom";
      renderShell();
    }));
    [["Accent", "accent"], ["Background", "background"], ["Cards", "card"], ["Text", "text"], ["Good", "good"], ["Warning", "warning"], ["Critical", "critical"]].forEach(([label, key]) => {
      appearance.appendChild(colorRow(label, state.theme[key], (value) => {
        state.theme[key] = value;
        state.theme.preset = "Custom";
        applyLiveTheme();
      }));
    });
    appearance.appendChild(sliderRow("Background opacity", state.theme.opacity, 0.15, 1, 0.01, (value) => {
      state.theme.opacity = value;
      state.theme.preset = "Custom";
      applyLiveTheme();
    }, Math.round(state.theme.opacity * 100) + "%"));
    appearance.appendChild(sliderRow("Card corners", state.theme.radius, 8, 28, 1, (value) => {
      state.theme.radius = value;
      state.theme.preset = "Custom";
      applyLiveTheme();
    }, String(Math.round(state.theme.radius))));
    appearance.appendChild(selectRow("Spacing", ["Compact", "Comfortable"], state.theme.spacing, (value) => {
      state.theme.spacing = value; state.theme.preset = "Custom"; renderShell();
    }));
    appearance.appendChild(selectRow("Style", ["Glass", "Solid"], state.theme.style, (value) => {
      state.theme.style = value; state.theme.preset = "Custom"; renderShell();
    }));
    appearance.appendChild(selectRow("Opening Animation", ["None", "Dynamic Spring", "Fluid Blur", "Elastic Notch"], state.theme.openEffect, (value) => {
      state.theme.openEffect = value; state.theme.preset = "Custom";
    }));
    appearance.appendChild(pill("Preview Effect", "secondary", () => {
      state.panelOpen = false;
      renderShell();
      setTimeout(() => { state.panelOpen = true; state.justOpened = true; renderShell(); }, 180);
    }));
    appearance.appendChild(selectRow("Menu Bar Label", ["Icon only", "Icon with CPU %"], state.theme.menuBarLabel, (value) => {
      state.theme.menuBarLabel = value; patchMenu();
    }));
    appearance.appendChild(selectRow("Menu bar stats", ["On hover", "Always", "Never"], state.theme.menuBarStats, (value) => {
      state.theme.menuBarStats = value; patchMenu();
    }));
    appearance.appendChild(pill("Reset to Defaults", "primary", () => {
      state.theme = { preset: "Midnight", ...PRESETS.Midnight, openEffect: "Dynamic Spring", swipeEffect: "Slide & Scale", menuBarLabel: "Icon only", menuBarStats: "On hover" };
      renderShell();
    }));
    content.appendChild(appearance);

    const swipe = card("Swipe Effect");
    swipe.appendChild(selectRow("Swipe Effect", ["Slide & Scale", "Card Deck", "Cross Dissolve"], state.theme.swipeEffect, (value) => {
      state.theme.swipeEffect = value;
    }));
    content.appendChild(swipe);

    const shortcut = card("Popover Shortcut");
    const shortRow = document.createElement("div");
    shortRow.className = "mcd-row";
    shortRow.appendChild(pill(state.recordingShortcut ? "Press shortcut…" : (state.shortcut || "Record Shortcut"), state.recordingShortcut ? "primary" : "secondary", () => {
      state.recordingShortcut = !state.recordingShortcut;
      renderShell();
    }));
    shortRow.appendChild(pill("Clear", "secondary", () => { state.shortcut = ""; state.recordingShortcut = false; renderShell(); }));
    shortcut.appendChild(shortRow);
    if (state.recordingShortcut) shortcut.appendChild(text("Press a shortcut with Control, Option, Shift, or Command. Escape cancels.", "mcd-tiny"));
    content.appendChild(shortcut);

    const walk = card("Walkthrough");
    walk.appendChild(pill("Show walkthrough again", "secondary", () => {
      state.walkthrough = true;
      state.walkPage = 0;
      renderShell();
    }));
    walk.appendChild(text("Replays the short introduction, including optional notification and Launch at Login setup.", "mcd-tiny"));
    content.appendChild(walk);

    const test = card("Test Alert");
    test.appendChild(pill("Send Test Alert", "secondary", () => {
      state.events.unshift({ id: "test", severity: "Info", time: new Date().toLocaleTimeString(), source: "MacCheck", message: "MacCheck test alert.", count: 1 });
      note("Test alert sent.");
    }));
    test.appendChild(text("Sends a sample notification so you can confirm alerts are working.", "mcd-tiny"));
    content.appendChild(test);

    const alerts = card("Alert Notifications");
    alerts.appendChild(text("Notify me about", "mcd-tiny"));
    ALERT_NOTIFY.forEach((title) => alerts.appendChild(toggleRow(title)));
    alerts.appendChild(text("Quiet by default", "mcd-tiny"));
    ALERT_QUIET.forEach((title) => alerts.appendChild(toggleRow(title)));
    content.appendChild(alerts);

    const ignored = card("Ignored Alerts");
    if (!state.ignored.length) ignored.appendChild(text("No apps or items are ignored.", "mcd-tiny"));
    state.ignored.forEach((item) => {
      const row = document.createElement("div");
      row.className = "mcd-row";
      row.appendChild(text(item.label, "mcd-tiny"));
      row.appendChild(pill("Undo", "secondary", () => {
        state.ignored = state.ignored.filter((entry) => entry.key !== item.key);
        renderShell();
      }));
      ignored.appendChild(row);
    });
    content.appendChild(ignored);

    const thresholds = card("Alert Thresholds");
    thresholds.appendChild(sliderRow("CPU Alert Threshold: " + state.cpuThreshold + "%", state.cpuThreshold, 50, 99, 5, (value) => {
      state.cpuThreshold = value;
    }, ""));
    thresholds.appendChild(sliderRow("RAM Alert Threshold: " + state.ramThreshold + "%", state.ramThreshold, 50, 99, 5, (value) => {
      state.ramThreshold = value;
    }, ""));
    thresholds.appendChild(sliderRow("Low Disk Alert: below " + state.diskThreshold + " GB free", state.diskThreshold, 1, 100, 1, (value) => {
      state.diskThreshold = value;
    }, ""));
    content.appendChild(thresholds);
  }

  function card(title) {
    const el = document.createElement("div");
    el.className = "mcd-card mcd-stack";
    el.appendChild(text(title, "mcd-tiny"));
    return el;
  }

  function preview() {
    const el = document.createElement("div");
    el.className = "mcd-preview";
    el.innerHTML = '<div class="mcd-row"><strong class="mcd-tiny">Preview</strong><span class="mcd-pill">Live</span></div><div class="mcd-pillrow"><span class="mcd-pill">Home</span><span class="mcd-pill">Apps</span><span class="mcd-pill">Alerts</span></div><div class="mcd-small">CPU 24%</div>';
    el.querySelector(".mcd-pill").style.background = state.theme.accent;
    return el;
  }

  function selectRow(label, options, value, onChange) {
    const row = document.createElement("label");
    row.textContent = label;
    const select = document.createElement("select");
    select.className = "mcd-select";
    options.forEach((optionValue) => {
      const option = document.createElement("option");
      option.value = optionValue;
      option.textContent = optionValue;
      if (optionValue === value) option.selected = true;
      select.appendChild(option);
    });
    select.addEventListener("change", () => onChange(select.value));
    row.appendChild(select);
    return row;
  }

  function colorRow(label, value, onChange) {
    const row = document.createElement("label");
    row.textContent = label;
    const input = document.createElement("input");
    input.type = "color";
    input.value = value.slice(0, 7);
    input.addEventListener("input", () => onChange(input.value.toUpperCase()));
    row.appendChild(input);
    return row;
  }

  function sliderRow(label, value, min, max, step, onChange, suffix) {
    const wrap = document.createElement("div");
    const caption = text(label + (suffix ? "" : ""), "mcd-tiny");
    const row = document.createElement("label");
    const input = document.createElement("input");
    input.type = "range";
    input.min = String(min); input.max = String(max); input.step = String(step); input.value = String(value);
    const out = document.createElement("span");
    out.textContent = suffix;
    input.addEventListener("pointerdown", () => { state.sliderDrag = true; });
    input.addEventListener("pointerup", () => { state.sliderDrag = false; renderShell(); });
    input.addEventListener("input", () => {
      onChange(Number(input.value));
      if (label.startsWith("CPU")) caption.textContent = "CPU Alert Threshold: " + state.cpuThreshold + "%";
      if (label.startsWith("RAM")) caption.textContent = "RAM Alert Threshold: " + state.ramThreshold + "%";
      if (label.startsWith("Low Disk")) caption.textContent = "Low Disk Alert: below " + state.diskThreshold + " GB free";
      if (label.startsWith("Background")) out.textContent = Math.round(state.theme.opacity * 100) + "%";
      if (label.startsWith("Card corners")) out.textContent = String(Math.round(state.theme.radius));
    });
    row.appendChild(input);
    row.appendChild(out);
    wrap.appendChild(caption);
    wrap.appendChild(row);
    return wrap;
  }

  function toggleRow(title) {
    const row = document.createElement("label");
    row.className = "mcd-check";
    row.textContent = title;
    const input = document.createElement("input");
    input.type = "checkbox";
    input.checked = !!state.alertToggles[title];
    input.addEventListener("change", () => { state.alertToggles[title] = input.checked; });
    row.appendChild(input);
    return row;
  }

  function applyLiveTheme() {
    const panel = root.querySelector(".mcd-panel");
    if (panel) applyThemeVars(panel);
  }

  function buildDialog() {
    const overlay = document.createElement("div");
    overlay.className = "mcd-overlay";
    const dialog = document.createElement("div");
    dialog.className = "mcd-dialog mcd-stack";
    applyThemeVars(dialog);
    if (state.dialog.kind === "force") {
      dialog.appendChild(text("Force Quit " + state.dialog.name + "?", "mcd-h"));
      dialog.appendChild(text("This immediately terminates " + state.dialog.name + ". Unsaved work in that app will be lost.", "mcd-tiny"));
      const row = document.createElement("div");
      row.className = "mcd-row";
      row.appendChild(pill("Cancel", "secondary", () => { state.dialog = null; renderShell(); }));
      row.appendChild(pill("Force Quit", "danger", () => {
        quitApp(state.dialog.pid);
        state.dialog = null;
        renderShell();
      }));
      dialog.appendChild(row);
    } else {
      dialog.appendChild(text("Focus Boost", "mcd-h"));
      dialog.appendChild(text("Quit high-memory apps and mute non-critical alerts for 30 minutes.", "mcd-tiny"));
      const candidates = state.apps.filter((app) => app.ram > 500);
      const selected = new Set(candidates.map((app) => app.pid));
      if (!candidates.length) dialog.appendChild(text("No non-essential apps are using more than 500 MB.", "mcd-tiny"));
      candidates.forEach((app) => {
        const row = document.createElement("label");
        row.className = "mcd-check";
        row.textContent = app.name + "  " + Math.round(app.ram) + " MB";
        const input = document.createElement("input");
        input.type = "checkbox";
        input.checked = true;
        input.addEventListener("change", () => { if (input.checked) selected.add(app.pid); else selected.delete(app.pid); });
        row.appendChild(input);
        dialog.appendChild(row);
      });
      const row = document.createElement("div");
      row.className = "mcd-row";
      row.appendChild(pill("Cancel", "secondary", () => { state.dialog = null; renderShell(); }));
      row.appendChild(pill("Quit & Mute", "primary", () => {
        state.apps = state.apps.filter((app) => !selected.has(app.pid));
        state.boostMuted = true;
        state.dialog = null;
        renderShell();
      }));
      dialog.appendChild(row);
    }
    overlay.appendChild(dialog);
    overlay.addEventListener("click", (event) => {
      if (event.target === overlay) { state.dialog = null; renderShell(); }
    });
    return overlay;
  }

  function buildWalkthrough() {
    const walk = document.createElement("div");
    walk.className = "mcd-walk";
    applyThemeVars(walk);
    const titles = ["Welcome", "What MacCheck watches", "Setup"];
    walk.innerHTML = '<div class="mcd-walk-head">' + shieldSVG() + "<div><h2></h2><div class='mcd-tiny'></div></div></div>";
    walk.querySelector("h2").textContent = titles[state.walkPage];
    walk.querySelector(".mcd-tiny").textContent = "Step " + (state.walkPage + 1) + " of 3";
    const body = document.createElement("div");
    body.className = "mcd-walk-body mcd-stack";
    if (state.walkPage === 0) {
      body.appendChild(text("MacCheck is a menu bar app that shows how your Mac is doing and calls out the problems worth noticing.", "mcd-small"));
      body.appendChild(text("Look for the shield icon in the menu bar, near the clock. Click it to open Home, Apps, Alerts, and More. Hover the icon to see CPU and memory. MacCheck does not appear in the Dock.", "mcd-tiny"));
    } else if (state.walkPage === 1) {
      [
        ["Performance", "MacCheck reads CPU, memory, temperature, battery or storage, network speed, and which apps are using the Mac."],
        ["Security", "It checks FileVault, Gatekeeper, system protection, and the firewall. It also notices new login items, unsigned or quarantined installers and scripts in Downloads or the temporary folder, and USB devices or disks that connect."],
        ["Privacy", "MacCheck watches the system log for camera and microphone activity. It does not turn the camera or microphone on, and it names an app only when it can do that reliably."],
        ["Saved on this Mac", "Settings stay in MacCheck’s preferences. Camera and microphone history, and compact weekly summaries kept for 30 days, are saved in Application Support. Downloads is read only to list large items. MacCheck never deletes files. Bluetooth battery levels come from system reports, so macOS does not ask for Bluetooth permission."]
      ].forEach((block) => {
        const cardEl = document.createElement("div");
        cardEl.className = "mcd-card";
        cardEl.appendChild(text(block[0], "mcd-small"));
        cardEl.appendChild(text(block[1], "mcd-tiny"));
        body.appendChild(cardEl);
      });
    } else {
      body.appendChild(text("These two options are optional. MacCheck keeps watching either way.", "mcd-tiny"));
      const notify = document.createElement("div");
      notify.className = "mcd-card mcd-stack";
      notify.appendChild(text("Notifications", "mcd-small"));
      notify.appendChild(text("MacCheck uses notifications for important alerts, such as a new login item, a risky download, or critical heat. macOS will ask after you choose Allow.", "mcd-tiny"));
      notify.appendChild(pill(state.walkNotify, "primary", async () => {
        if (!("Notification" in window)) {
          state.walkNotifyNote = "Notifications were not allowed. MacCheck still works, and alerts stay in the Alerts tab. You can allow them later in System Settings.";
        } else {
          const result = await Notification.requestPermission();
          if (result === "granted") {
            state.walkNotify = "Notifications are allowed";
            state.walkNotifyNote = "Notifications are allowed. You can change which alerts notify you in Settings.";
          } else {
            state.walkNotify = "Notifications are off";
            state.walkNotifyNote = "Notifications were not allowed. MacCheck still works, and alerts stay in the Alerts tab. You can allow them later in System Settings.";
          }
        }
        renderShell();
      }));
      if (state.walkNotifyNote) notify.appendChild(text(state.walkNotifyNote, "mcd-tiny"));
      body.appendChild(notify);
      const login = document.createElement("div");
      login.className = "mcd-card mcd-stack";
      login.appendChild(text("Launch at Login", "mcd-small"));
      login.appendChild(text("This starts MacCheck when you sign in, so the menu bar icon is there without opening the app yourself.", "mcd-tiny"));
      login.appendChild(pill("Turn on Launch at Login", "secondary", () => {
        state.walkLoginNote = "Launch at Login works in the real app.";
        renderShell();
      }));
      if (state.walkLoginNote) login.appendChild(text(state.walkLoginNote, "mcd-tiny"));
      body.appendChild(login);
    }
    walk.appendChild(body);
    const footer = document.createElement("div");
    footer.className = "mcd-walk-footer";
    footer.appendChild(pill("Skip", "secondary", finishWalkthrough));
    const grow = document.createElement("div");
    grow.className = "mcd-grow";
    footer.appendChild(grow);
    const back = pill("Back", "secondary", () => { if (state.walkPage > 0) { state.walkPage -= 1; renderShell(); } });
    back.disabled = state.walkPage === 0;
    footer.appendChild(back);
    footer.appendChild(pill(state.walkPage === 2 ? "Done" : "Next", "primary", () => {
      if (state.walkPage < 2) { state.walkPage += 1; renderShell(); }
      else finishWalkthrough();
    }));
    walk.appendChild(footer);
    return walk;
  }

  function finishWalkthrough() {
    state.walkthrough = false;
    setLocal("mcdWalkthroughDone", "1");
    renderShell();
  }

  function patchLive() {
    patchMenu();
    if (!state.panelOpen || state.settings || state.sliderDrag) return;
    const content = contentEl();
    if (!content) return;
    if (state.tab === "home" && !state.homeDetail && !state.lastHour) {
      const status = homeStatus();
      const title = content.querySelector(".mcd-banner h3");
      const detail = content.querySelector(".mcd-banner p");
      const action = content.querySelector(".mcd-banner .mcd-btn");
      if (title && (title.textContent !== status.title || (action && action.textContent !== status.action))) {
        const scroll = content.scrollTop;
        content.innerHTML = "";
        renderHome(content);
        content.scrollTop = scroll;
        return;
      }
      if (detail) detail.textContent = status.detail;
      updateTile("cpu", cpuInt() + "%", state.cpu / 100);
      updateTile("memory", ramPercent() + "%", state.ram / 100);
      updateTile("battery", Math.round(state.battery) + "%", state.battery / 100);
    }
    if (state.tab === "apps" && !state.dialog) {
      state.apps.forEach((app) => {
        const cardEl = content.querySelector('[data-pid="' + app.pid + '"] .mcd-app-stats');
        if (cardEl) cardEl.textContent = "CPU " + app.cpu.toFixed(1) + "%    RAM " + Math.round(app.ram) + " MB";
      });
    }
    const live = content.querySelector(".mcd-live-detail");
    if (live && state.homeDetail === "cpu") live.textContent = "CPU is at " + cpuInt() + "%.";
    if (live && state.homeDetail === "memory") live.textContent = "Memory is using " + usedRAM().toFixed(1) + " of " + state.totalRAM + " GB.";
    const chart = content.querySelector(".mcd-chart");
    if (chart && state.lastHour) drawChart(chart);
  }

  function updateTile(id, value, progress) {
    const tileEl = root.querySelector('[data-tile="' + id + '"]');
    if (!tileEl) return;
    const strong = tileEl.querySelector("strong");
    if (strong) strong.textContent = value;
    const circle = tileEl.querySelectorAll("circle")[1];
    if (circle) {
      const circ = 2 * Math.PI * 14;
      circle.setAttribute("stroke-dashoffset", String(circ * (1 - Math.min(1, Math.max(0, progress)))));
    }
  }

  function tick() {
    state.cpu = Math.max(54, Math.min(74, state.cpu + (Math.random() * 6 - 3)));
    state.ram = Math.max(52, Math.min(72, state.ram + (Math.random() * 3 - 1.5)));
    state.apps.forEach((app) => {
      app.cpu = Math.max(0.1, app.cpu + (Math.random() * 1.4 - 0.7));
    });
    const top = state.apps.slice().sort((a, b) => b.cpu - a.cpu)[0];
    if (top) { state.topName = top.name; state.topPID = top.pid; }
    state.samples.push({ date: new Date(), cpu: state.cpu, ram: state.ram, thermal: state.thermal, top: state.topName });
    if (state.samples.length > 40) state.samples.shift();
    patchLive();
  }

  document.addEventListener("keydown", (event) => {
    if (!state.recordingShortcut) return;
    if (event.key === "Escape") {
      state.recordingShortcut = false;
      renderShell();
      return;
    }
    if (event.ctrlKey || event.altKey || event.shiftKey || event.metaKey) {
      const parts = [];
      if (event.ctrlKey) parts.push("Control");
      if (event.altKey) parts.push("Option");
      if (event.shiftKey) parts.push("Shift");
      if (event.metaKey) parts.push("Command");
      parts.push(event.key.length === 1 ? event.key.toUpperCase() : event.key);
      state.shortcut = parts.join("-");
      state.recordingShortcut = false;
      renderShell();
    }
  });

  window.addEventListener("resize", scaleDesktop);
  setInterval(() => { patchMenu(); }, 1000);
  setInterval(tick, 2200);
  renderShell();
})();
