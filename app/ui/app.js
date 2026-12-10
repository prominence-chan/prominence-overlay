// One page, five views (?view=orb|panel|selector|setup|intro), each one of the macOS app's pieces with the same structure,
// wording and states; the theme (colors, type, radii, icons, control styling) follows the OS. Outside Tauri (a plain
// browser) it runs on a mock backend so every state can be previewed: ?os=windows|linux &scheme=dark|light, and
// ?scene=<state> stages a whole desktop scene (tools/preview).
(function () {
  const Q = new URLSearchParams(location.search);
  const VIEW = Q.get("view") || "panel";
  const T = window.__TAURI__;
  const html = document.documentElement;
  const mock = !T;
  const listeners = {};
  const api = mock ? mockApi() : {
    invoke: (cmd, args) => T.core.invoke(cmd, args),
    listen: (ev, fn) => T.event.listen(ev, e => fn(e.payload)),
    win: () => T.window.getCurrentWindow(),
  };
  const sleep = ms => new Promise(r => setTimeout(r, ms));

  function mockApi() {
    const os = Q.get("os") || "windows";
    const wayland = Q.get("wayland") === "1";
    const env = {
      os, scheme: Q.get("scheme") || "dark", accent: Q.get("accent") || (os === "windows" ? "#0078d4" : "#3584e4"),
      wayland, desktop: os === "linux" ? "GNOME" : "", mode: "local", host: "127.0.0.1", version: "1.0.0",
      autostart: Q.get("autostart") !== "0", hotkeys: (Q.get("hotkeys") || "1,1").split(",").map(v => v === "1"),
      gnome_shortcuts: Q.get("shortcuts") === "1", capture_ok: !wayland || Q.get("capture") === "1",
      capture_excludes_self: os === "windows", discord: Q.get("discord") === "1",
    };
    return {
      env,
      invoke: async (cmd, args) => {
        if (cmd === "env_info") return env;
        if (cmd === "avatar") return Q.get("avatar") || "../src-tauri/icons/128x128@2x.png";
        if (cmd === "send") {
          setTimeout(() => emit("bot-working", { label: "" }), 200);
          setTimeout(() => emit("bot-message", { id: String(Date.now()), text: "on it", images: [], files: [] }), 1400);
          setTimeout(() => emit("bot-working", { label: null }), 1600);
          return null;
        }
        if (cmd === "test_capture") { env.capture_ok = true; return "2560×1440"; }
        if (cmd === "add_shortcuts") { env.gnome_shortcuts = true; return null; }
        if (cmd === "set_autostart") { env.autostart = args.on; return args.on; }
        if (cmd === "set_discord") { env.discord = args.on; return args.on; }
        if (cmd === "front_app") return '[in Firefox: "Release notes"] ';
        return null;
      },
      listen: async (ev, fn) => { (listeners[ev] = listeners[ev] || []).push(fn); },
      win: () => ({ startDragging: async () => {}, hide() {}, setFocus() {} }),
    };
  }
  function emit(ev, p) { (listeners[ev] || []).forEach(f => f(p)); }

  // ------------------------------------------------------------------ icons: the same glyphs as the mac app's SF
  // Symbols (viewfinder, plus, arrow.up, xmark, exclamationmark.circle, the setup row symbols, checkmark), drawn in
  // each OS's icon style: Fluent System Icons (1px strokes, rounded) / Adwaita symbolic (2px strokes).
  const ICONS = {
    windows: {
      region: '<path d="M2.5 5.5V4a1.5 1.5 0 0 1 1.5-1.5h1.5M10.5 2.5H12A1.5 1.5 0 0 1 13.5 4v1.5M13.5 10.5V12a1.5 1.5 0 0 1-1.5 1.5h-1.5M5.5 13.5H4A1.5 1.5 0 0 1 2.5 12v-1.5" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linecap="round"/>',
      plus: '<path d="M8 2.5v11M2.5 8h11" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linecap="round"/>',
      send: '<path d="M8 13.5V2.75M3.25 7.5 8 2.75l4.75 4.75" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/>',
      x: '<path d="M3.5 3.5l9 9m0-9-9 9" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"/>',
      note: '<circle cx="8" cy="8" r="6.5" fill="none" stroke="currentColor" stroke-width="1.1"/><path d="M8 4.75v4" stroke="currentColor" stroke-width="1.2" stroke-linecap="round"/><circle cx="8" cy="11" r=".8" fill="currentColor"/>',
      screenrec: '<rect x="1.5" y="3" width="13" height="9" rx="1.5" fill="none" stroke="currentColor" stroke-width="1.1"/><circle cx="8" cy="7.5" r="2" fill="currentColor"/><path d="M5.5 14h5" stroke="currentColor" stroke-width="1.1" stroke-linecap="round"/>',
      power: '<path d="M8 1.75V8M4.75 3.6a5.25 5.25 0 1 0 6.5 0" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linecap="round"/>',
      keys: '<rect x="1.5" y="3.5" width="13" height="9" rx="1.5" fill="none" stroke="currentColor" stroke-width="1.1"/><path d="M4 6.25h.01M6.65 6.25h.01M9.35 6.25h.01M12 6.25h.01M4 8.25h.01M12 8.25h.01M5.75 10.25h4.5" stroke="currentColor" stroke-width="1.3" stroke-linecap="round"/>',
      chat: '<path d="M3 2.5h6.5A1.5 1.5 0 0 1 11 4v3.5A1.5 1.5 0 0 1 9.5 9H5.5L3 11V9A1.5 1.5 0 0 1 1.5 7.5V4A1.5 1.5 0 0 1 3 2.5Z" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/><path d="M11 5.5h2A1.5 1.5 0 0 1 14.5 7v3.5A1.5 1.5 0 0 1 13 12v2l-2.5-2H8A1.5 1.5 0 0 1 6.5 10.5V9" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round"/>',
      check: '<path d="M3 8.5l3.25 3.25L13 5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/>',
    },
    linux: {
      region: '<path d="M2 6V3.5A1.5 1.5 0 0 1 3.5 2H6M10 2h2.5A1.5 1.5 0 0 1 14 3.5V6M14 10v2.5a1.5 1.5 0 0 1-1.5 1.5H10M6 14H3.5A1.5 1.5 0 0 1 2 12.5V10" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>',
      plus: '<path d="M8 2v12M2 8h12" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>',
      send: '<path d="M8 14V3M3 8l5-5 5 5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>',
      x: '<path d="M3.5 3.5l9 9m0-9-9 9" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"/>',
      note: '<circle cx="8" cy="8" r="6.25" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M8 4.5v4.25" stroke="currentColor" stroke-width="1.75" stroke-linecap="round"/><circle cx="8" cy="11.25" r="1" fill="currentColor"/>',
      screenrec: '<rect x="1" y="2.5" width="14" height="10" rx="2" fill="none" stroke="currentColor" stroke-width="2"/><circle cx="8" cy="7.5" r="2.25" fill="currentColor"/>',
      power: '<path d="M8 1.5v6M4.5 3.3a5.5 5.5 0 1 0 7 0" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>',
      keys: '<rect x="1" y="3" width="14" height="10" rx="2" fill="none" stroke="currentColor" stroke-width="2"/><path d="M4.5 6.5h1M7.5 6.5h1M10.5 6.5h1M5 9.75h6" stroke="currentColor" stroke-width="1.75" stroke-linecap="round"/>',
      chat: '<path d="M3 2h6.5A1.5 1.5 0 0 1 11 3.5v4A1.5 1.5 0 0 1 9.5 9H5.5L2.5 11.5V9A1.5 1.5 0 0 1 1 7.5v-4A1.5 1.5 0 0 1 2.5 2Z" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/><path d="M11.5 5.5h1.5A2 2 0 0 1 15 7.5v3a2 2 0 0 1-2 2v1.75L10.75 12.5H8.5a2 2 0 0 1-2-2" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/>',
      check: '<path d="M3 8.5l3.25 3.25L13 5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>',
    },
  };
  function injectIcons(os) {
    const set = ICONS[os] || ICONS.linux;
    const old = document.getElementById("icon-sprite");
    if (old) old.remove();
    const d = document.createElement("div");
    d.innerHTML = `<svg id="icon-sprite" width="0" height="0" style="position:absolute" aria-hidden="true">${
      Object.entries(set).map(([k, v]) => `<symbol id="i-${k}" viewBox="0 0 16 16">${v}</symbol>`).join("")}</svg>`;
    document.body.prepend(d.firstChild);
  }
  const icon = name => `<svg viewBox="0 0 16 16"><use href="#i-${name}"/></svg>`;

  // ------------------------------------------------------------------ theme
  function hexToRgb(h) {
    const m = /^#?([0-9a-f]{6})$/i.exec(h || "");
    if (!m) return null;
    const n = parseInt(m[1], 16);
    return [n >> 16 & 255, n >> 8 & 255, n & 255];
  }
  const mix = (a, b, t) => a.map((v, i) => Math.round(v + (b[i] - v) * t));
  const rgb = c => `rgb(${c.join(",")})`;
  const lum = c => {
    const l = c.map(v => { v /= 255; return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); });
    return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2];
  };

  let ENV = null;
  async function applyTheme() {
    ENV = await api.invoke("env_info");
    const os = ENV.os === "windows" ? "windows" : "linux";
    const dark = ENV.scheme === "dark";
    html.classList.remove("os-windows", "os-linux", "dark", "light");
    html.classList.add("os-" + os, dark ? "dark" : "light", "view-" + VIEW);
    if (mock) html.classList.add("mock");
    injectIcons(os);
    const base = hexToRgb(ENV.accent) || (os === "windows" ? [0, 120, 212] : [53, 132, 228]);
    // Fluent: AccentFillColorDefault is AccentLight2 in dark mode, AccentDark1 in light mode; accent text is
    // AccentTextFillColorPrimary. libadwaita: accent_bg_color is the accent, accent_color (text) is lighter in dark
    // mode and darker in light mode.
    const fill = os === "windows" ? (dark ? mix(base, [255, 255, 255], 0.45) : mix(base, [0, 0, 0], 0.12)) : base;
    const text = dark ? mix(base, [255, 255, 255], os === "windows" ? 0.5 : 0.35) : mix(base, [0, 0, 0], 0.18);
    const on = lum(fill) > 0.42 ? [0, 0, 0] : [255, 255, 255];
    const s = html.style;
    s.setProperty("--accent", rgb(fill));
    s.setProperty("--accent-rgb", fill.join(","));
    s.setProperty("--accent-text", rgb(text));
    s.setProperty("--accent-text-rgb", text.join(","));
    s.setProperty("--on-accent", rgb(on));
    return ENV;
  }

  const avatarImgs = new Set();
  let avatarSrc = null;
  async function loadAvatar(img) {
    avatarImgs.add(img);
    if (avatarSrc) { img.src = avatarSrc; return; }
    const set = src => { if (!src) return; avatarSrc = src; avatarImgs.forEach(i => { i.src = src; }); };
    api.listen("avatar", set); // first: the bot's avatar can arrive while the cached one is being read
    const cached = await api.invoke("avatar");
    if (cached && !avatarSrc) set(cached);
    if (!avatarSrc) img.src = placeholderAvatar();
  }
  // until the bot's avatar arrives (Avatar.placeholder on macOS): a "p" on an indigo disc
  function placeholderAvatar() {
    return "data:image/svg+xml," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">' +
      '<circle cx="32" cy="32" r="32" fill="#5856d6"/><text x="32" y="44" font-family="sans-serif" font-weight="700" ' +
      'font-size="34" fill="#fff" text-anchor="middle">p</text></svg>');
  }

  function mount(id, into) {
    const host = into || document.body;
    const frag = document.getElementById(id).content.cloneNode(true);
    const first = frag.firstElementChild;
    host.appendChild(frag);
    return first;
  }

  // ------------------------------------------------------------------ orb
  function orbView(into) {
    const orb = mount("t-orb", into);
    loadAvatar(orb.querySelector(".orb-av"));
    orb.classList.add("appear");
    setTimeout(() => orb.classList.remove("appear"), 600);
    let down = null, dragging = false;
    orb.addEventListener("pointerdown", e => {
      if (e.button !== 0) return;
      down = { x: e.screenX, y: e.screenY };
      dragging = false;
      orb.classList.add("press");
    });
    window.addEventListener("pointermove", e => {
      if (!down || dragging) return;
      if (Math.hypot(e.screenX - down.x, e.screenY - down.y) >= 3) {
        dragging = true;
        orb.classList.remove("press");
        orb.classList.add("dragging");
        api.win().startDragging().catch(() => {}).finally(() => { orb.classList.remove("dragging"); down = null; });
      }
    });
    window.addEventListener("pointerup", e => {
      if (!down) return;
      orb.classList.remove("press");
      if (!dragging && e.button === 0) {
        if (e.ctrlKey) api.invoke("orb_menu"); else api.invoke("toggle_panel");
      }
      down = null;
    });
    orb.addEventListener("pointerleave", () => { if (!dragging) orb.classList.remove("press"); });
    orb.addEventListener("contextmenu", e => { e.preventDefault(); api.invoke("orb_menu"); });
    api.listen("orb-state", s => {
      if (s === "working") orb.classList.add("working");
      else if (s === "unread") orb.classList.add("unread");
      else if (s === "done") { orb.classList.remove("working"); orb.classList.add("unread"); }
      else if (s === "seen") orb.classList.remove("unread");
      else orb.classList.remove("working");
    });
    return orb;
  }

  // ------------------------------------------------------------------ chat panel
  const BUBBLE_MAX = 270, MAX_ROWS = 80;

  function panelView(into) {
    const card = mount("t-panel", into);
    const q = s => card.querySelector(s);
    const scroll = q(".scroll"), bubbles = q(".bubbles"), field = q(".field"), strip = q(".attach");
    const sendBtn = q(".send");
    card.querySelectorAll("[data-tip]").forEach(b => { b.title = b.dataset.tip; });
    const INACTIVITY_OPEN_MS = 10 * 60 * 1000;
    const INACTIVITY_SEND_MS = 15 * 60 * 1000;
    const RESTORE_HINT_OPENS = 5;
    const RESTORE_PLACEHOLDER = "/restore to restore last conversation";
    let attachments = [];   // {png (base64), label, url}
    let workingRow = null;
    let entries = [];
    let savedEntries = [];
    let panelOpen = false;
    let lastOpenedAt = null;
    let lastMessageSentAt = null;
    let restoreHintRemaining = 0;
    let showRestoreHintThisOpen = false;
    const seen = new Set();

    const report = () => {
      if (mock) return;
      const m = parseFloat(getComputedStyle(document.body).paddingTop) || 0;
      api.invoke("panel_size", { height: Math.ceil(card.getBoundingClientRect().height + 2 * m) });
    };
    if (!mock) new ResizeObserver(report).observe(card);

    function layout() {
      card.classList.toggle("empty", !bubbles.children.length);
      scroll.scrollTop = scroll.scrollHeight;
      requestAnimationFrame(() => {
        scroll.classList.toggle("fade", scroll.scrollHeight > scroll.clientHeight + 1);
        scroll.scrollTop = scroll.scrollHeight;
      });
    }

    function refreshInput() {
      const has = !!field.value.trim() || attachments.length > 0;
      if (has && !card.classList.contains("can-send")) {
        sendBtn.classList.remove("pop"); void sendBtn.offsetWidth; sendBtn.classList.add("pop");
      }
      card.classList.toggle("can-send", has);
      field.placeholder = attachments.length ? "Ask about this…" : (showRestoreHintThisOpen ? RESTORE_PLACEHOLDER : "Ask prominence-chan");
    }

    function addRow(el) {
      if (workingRow && el !== workingRow) bubbles.insertBefore(el, workingRow); else bubbles.appendChild(el);
      while (bubbles.children.length > MAX_ROWS) bubbles.firstElementChild.remove();
    }

    function sized(img, w, h, maxW, maxH) {
      const aspect = h / Math.max(w, 1);
      let W = Math.min(maxW, Math.max(w, 48)), H = W * aspect;
      if (H > maxH) { H = maxH; W = Math.max(48, H / Math.max(aspect, 0.01)); }
      img.style.width = Math.round(W) + "px";
      img.style.height = Math.round(Math.max(H, 32)) + "px";
    }

    function row(cls, inner) {
      const d = document.createElement("div");
      d.className = "row " + cls;
      if (inner !== undefined) d.innerHTML = inner;
      return d;
    }

    // text + local images (data urls, user) + remote images and files (bot)
    function addBubble({ text = "", local = [], remote = [], files = [], fromUser = false, isNote = false }) {
      entries.push({ text, local, remote, files, fromUser, isNote });
      if (entries.length > MAX_ROWS) entries.splice(0, entries.length - MAX_ROWS);
      let shown = text;
      for (const f of files) shown += (shown ? "\n" : "") + `[${f.name}](${f.url})`;
      const rows = [];
      for (const a of local) {
        const r = row(fromUser ? "user" : "bot");
        const img = new Image();
        img.className = "pic";
        img.src = a.url;
        sized(img, a.w || 412, a.h || 230, 168, 120);
        if (!a.w) img.onload = () => { sized(img, img.naturalWidth, img.naturalHeight, 168, 120); layout(); };
        r.appendChild(img);
        rows.push(r);
      }
      for (const u of remote) {
        const r = row(fromUser ? "user" : "bot");
        const img = new Image();
        img.className = "pic link";
        img.dataset.href = u;
        sized(img, 240, 135, BUBBLE_MAX, 260);
        img.onload = () => { sized(img, img.naturalWidth, img.naturalHeight, BUBBLE_MAX, 260); layout(); };
        img.src = u;
        r.appendChild(img);
        rows.push(r);
      }
      if (shown) {
        if (isNote) rows.push(row("note", `${icon("note")}<div class="md">${Markdown.render(shown)}</div>`));
        else rows.push(row(fromUser ? "user" : "bot", `<div class="bubble"><div class="md">${Markdown.render(shown)}</div></div>`));
      }
      rows.forEach((r, i) => { if (rows.length > 1 && i < rows.length - 1) r.classList.add("tight"); addRow(r); });
      layout();
    }

    function note(s) {
      addBubble({ text: String(s), isNote: true });
      if (!mock) api.invoke("peek");
    }

    function setWorking(label) {
      if (label === null || label === undefined) {
        if (workingRow) { workingRow.remove(); workingRow = null; }
        layout();
        return;
      }
      if (!workingRow) {
        workingRow = row("bot typing", `<div class="bubble"><span class="dots"><i></i><i></i><i></i></span></div><span class="wlabel"></span>`);
        bubbles.appendChild(workingRow);
      } else if (bubbles.lastElementChild !== workingRow) bubbles.appendChild(workingRow);
      const l = workingRow.querySelector(".wlabel");
      l.textContent = label || "";
      l.classList.toggle("hidden", !label);
      layout();
    }

    function refreshAttachments() {
      strip.innerHTML = "";
      attachments.forEach((a, i) => {
        const d = document.createElement("div");
        d.className = "thumb";
        d.title = a.label;
        d.innerHTML = `<img alt="" draggable="false"><button class="badge" title="Remove">${icon("x")}</button>`;
        d.querySelector("img").src = a.url;
        d.querySelector("button").onclick = () => { attachments.splice(i, 1); refreshAttachments(); };
        strip.appendChild(d);
      });
      refreshInput();
    }

    function attach(png, label, w, h, url) {
      attachments.push({ png, label, w, h, url: url || "data:image/png;base64," + png });
      refreshAttachments();
      field.focus();
    }

    async function runTool(id) {
      if (id === "region") return api.invoke("region");
      if (id === "screen") return api.invoke("screen");
      try {
        if (id === "clip") {
          const c = await api.invoke("clipboard");
          if (c.kind === "image") attach(c.png, "clipboard", c.w, c.h);
          else { field.value += c.text; refreshInput(); }
        } else if (id === "app") {
          field.value += await api.invoke("front_app");
          refreshInput();
        }
      } catch (e) { note(e); }
      field.focus();
    }

    const TOOLS = { "/region": "region", "/screen": "screen", "/clip": "clip", "/app": "app" };

    async function submit() {
      let text = field.value.trim();
      if (text.startsWith("/")) {
        const word = text.split(/\s+/)[0].toLowerCase();
        const rest = text.slice(word.length).trim();
        if (word === "/clear") { field.value = ""; refreshInput(); clear(); return; }
        if (word === "/restore") { field.value = ""; refreshInput(); restoreLastConversation(); return; }
        if (TOOLS[word]) { field.value = rest; refreshInput(); runTool(TOOLS[word]); return; }
        if (word === "/pair") { field.value = ""; refreshInput(); return pair(rest); }
      }
      if (!text && !attachments.length) return;
      const imgs = attachments;
      attachments = [];
      showRestoreHintThisOpen = false;
      restoreHintRemaining = 0;
      refreshAttachments();
      field.value = "";
      refreshInput();
      lastMessageSentAt = Date.now();
      addBubble({ text, local: imgs, fromUser: true });
      try {
        await api.invoke("send", { text, images: imgs.map(i => i.png) });
      } catch (e) {
        note(`couldnt reach the bot: ${e}`);
      }
    }

    // a bot on another computer (Tailscale): /pair prom://…  ·  /pair off goes back to this computer's bot
    async function pair(arg) {
      try {
        if (!arg) { note("paste the link from `overlay_pair.py new` after /pair, or /pair off for this computer's bot"); return; }
        if (arg === "off" || arg === "local") { await api.invoke("use_local"); note("back to the bot on this computer"); return; }
        const name = await api.invoke("pair", { link: arg, address: "" });
        note(`paired as ${name}. questions go to that computer's bot now`);
      } catch (e) { note(e); }
    }

    function clear(saveForRestore = true) {
      if (saveForRestore && entries.length) savedEntries = entries.slice();
      entries = [];
      [...bubbles.children].forEach(c => { if (c !== workingRow) c.remove(); });
      layout();
    }

    function checkInactivityClear(now = Date.now()) {
      if (panelOpen || workingRow || !entries.length || lastOpenedAt === null || lastMessageSentAt === null) return;
      if (now - lastOpenedAt <= INACTIVITY_OPEN_MS || now - lastMessageSentAt <= INACTIVITY_SEND_MS) return;
      clear(true);
      restoreHintRemaining = RESTORE_HINT_OPENS;
      showRestoreHintThisOpen = false;
      refreshInput();
    }

    function restoreLastConversation() {
      if (!savedEntries.length) {
        note("no previous conversation to restore");
        return;
      }
      const toRestore = savedEntries;
      savedEntries = [];
      restoreHintRemaining = 0;
      showRestoreHintThisOpen = false;
      if (entries.length) clear(false);
      for (const e of toRestore) addBubble(e);
      lastMessageSentAt = Date.now();
      refreshInput();
      layout();
    }

    function receive(m) {
      if (m.id) { if (seen.has(m.id)) return; seen.add(m.id); }
      addBubble({ text: m.text || "", remote: m.images || [], files: m.files || [] });
    }

    field.addEventListener("input", refreshInput);
    field.addEventListener("keydown", e => {
      if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); submit(); }
      else if (e.key === "Escape") { e.preventDefault(); api.invoke("collapse"); }
    });
    field.addEventListener("paste", e => {
      const item = [...(e.clipboardData?.items || [])].find(i => i.type.startsWith("image/"));
      if (!item) return;
      e.preventDefault();
      const r = new FileReader();
      r.onload = () => attach(String(r.result).split(",")[1], "clipboard");
      r.readAsDataURL(item.getAsFile());
    });
    sendBtn.onclick = () => submit();
    card.querySelector('[data-act="region"]').onclick = () => runTool("region");
    card.querySelector('[data-act="tools"]').onclick = e => {
      const r = e.currentTarget.getBoundingClientRect();
      api.invoke("tools_menu", { x: r.left, y: r.top - 6 });
    };
    document.addEventListener("keydown", e => { if (e.key === "Escape") api.invoke("collapse"); });
    bubbles.addEventListener("click", e => {
      const a = e.target.closest("[data-href]");
      if (a) { e.preventDefault(); api.invoke("open_url", { url: a.dataset.href }); }
      const sp = e.target.closest(".spoiler");
      if (sp) sp.classList.add("shown");
    });

    api.listen("panel-open", () => {
      if (!panelOpen) {
        checkInactivityClear();
        if (!showRestoreHintThisOpen && restoreHintRemaining > 0 && savedEntries.length && !entries.length) {
          showRestoreHintThisOpen = true;
          restoreHintRemaining -= 1;
        } else if (entries.length) {
          showRestoreHintThisOpen = false;
        }
      }
      panelOpen = true;
      lastOpenedAt = Date.now();
      applyTheme();
      card.classList.remove("opening"); void card.offsetWidth; card.classList.add("opening");
      refreshInput();
      layout();
      setTimeout(() => field.focus(), 30);
    });
    api.listen("panel-close", () => {
      if (panelOpen) {
        panelOpen = false;
        lastOpenedAt = Date.now();
        showRestoreHintThisOpen = false;
      }
    });
    setInterval(checkInactivityClear, 30000);
    api.listen("panel-side", side => { card.dataset.side = side; });
    api.listen("bot-working", p => setWorking(p.label));
    api.listen("bot-message", receive);
    api.listen("bot-error", e => note(e));
    api.listen("tool-error", e => note(e));
    api.listen("tool", id => runTool(id));
    api.listen("attach", a => attach(a.png, a.label, a.w, a.h));
    api.listen("clear", () => clear());
    refreshInput();
    layout();
    setTimeout(() => field.focus(), 50);
    return { card, addBubble, note, setWorking, attach, field, refreshInput, layout };
  }

  // ------------------------------------------------------------------ region selector
  function selectorView(into) {
    const host = into || document.body;
    mount("t-selector", host);
    const q = s => host.querySelector(s);
    const img = q(".shot"), box = q(".sel-box"), size = q(".sel-size");
    const shotUrl = ENV && ENV.os === "windows" ? "http://shot.localhost/current" : "shot://localhost/current";
    let start = null, rect = null;
    const W = () => innerWidth, H = () => innerHeight; // the selector's pieces are position: fixed
    const reset = () => { start = null; rect = null; html.classList.remove("selecting"); };
    function draw(x, y, w, h) {
      html.classList.add("selecting");
      Object.assign(box.style, { left: x + "px", top: y + "px", width: w + "px", height: h + "px" });
      box.classList.toggle("small", w < 24 || h < 24);
      const k = img.naturalWidth && !mock ? img.naturalWidth / W() : 1;
      size.textContent = `${Math.round(w * k)} × ${Math.round(h * k)}`;
      const sw = size.offsetWidth || 80;
      let top = y + h + 12;
      if (top + 22 > H() - 6) top = y + h - 10 - 22;
      const left = Math.min(Math.max(x + w / 2 - sw / 2, 6), W() - sw - 6);
      Object.assign(size.style, { left: left + "px", top: top + "px" });
    }
    const show = nonce => {
      reset();
      html.classList.remove("ready");
      img.onload = () => html.classList.add("ready");
      img.src = `${shotUrl}?n=${nonce}`;
    };
    if (!mock) {
      api.listen("selector-show", show);
      show(Date.now()); // a freshly made selector window can miss the first event: load the shot now
      const done = sel => { reset(); html.classList.remove("ready"); api.invoke("selector_done", { sel }); };
      window.addEventListener("pointerdown", e => {
        if (e.button !== 0) { done(null); return; }
        start = { x: e.clientX, y: e.clientY };
      });
      window.addEventListener("pointermove", e => {
        if (!start) return;
        const x = Math.min(start.x, e.clientX), y = Math.min(start.y, e.clientY);
        rect = { x, y, w: Math.abs(e.clientX - start.x), h: Math.abs(e.clientY - start.y) };
        draw(rect.x, rect.y, rect.w, rect.h);
      });
      window.addEventListener("pointerup", () => {
        if (!start) return;
        if (rect && rect.w >= 6 && rect.h >= 6) done({ ...rect, vw: innerWidth, vh: innerHeight });
        else reset(); // a click without a drag: keep selecting
      });
      window.addEventListener("keydown", e => { if (e.key === "Escape") done(null); });
      window.addEventListener("contextmenu", e => e.preventDefault());
    }
    return { draw, img };
  }

  // ------------------------------------------------------------------ setup panel
  function setupView(into) {
    const el = mount("t-setup", into);
    const q = s => el.querySelector(s);
    loadAvatar(q(".s-av"));
    el.classList.add("opening");
    const report = () => {
      if (mock) return;
      const m = parseFloat(getComputedStyle(document.body).paddingTop) || 0;
      api.invoke("setup_size", { height: Math.ceil(el.getBoundingClientRect().height + 2 * m) });
    };
    if (!mock) new ResizeObserver(report).observe(el);

    function setRow(name, done, detail, controls) {
      const r = q(`[data-row="${name}"]`);
      const was = r.classList.contains("done");
      r.classList.toggle("done", done);
      const disc = r.querySelector(".s-disc");
      disc.querySelector("use").setAttribute("href", done ? "#i-check" : "#i-" + disc.dataset.icon);
      if (done && !was) { disc.classList.remove("pop"); void disc.offsetWidth; disc.classList.add("pop"); }
      if (detail !== undefined) r.querySelector(".s-detail").textContent = detail;
      if (controls !== undefined) {
        const c = r.querySelector(".s-ctl");
        c.innerHTML = "";
        controls.forEach(x => c.appendChild(x));
      }
    }
    el.querySelectorAll(".s-disc").forEach(d => { d.dataset.icon = d.querySelector("use").getAttribute("href").slice(3); });

    function button(title, onclick) {
      const b = document.createElement("button");
      b.className = "pill";
      b.textContent = title;
      b.onclick = async () => { b.disabled = true; try { await onclick(); } finally { b.disabled = false; } };
      return b;
    }

    function render() {
      const linux = ENV.os !== "windows";
      // screenshots: nothing to allow on Windows and X11; Wayland goes through the desktop's screenshot portal
      q('[data-row="screen"] .s-name').textContent = "Screen capture";
      if (ENV.capture_ok) setRow("screen", true, "on", []);
      else setRow("screen", false, "lets /region see your screen", [button("Allow", async () => {
        try { await api.invoke("test_capture"); ENV = await api.invoke("env_info"); render(); }
        catch (e) { setRow("screen", false, String(e)); }
      })]);

      const sw = q('[data-row="login"] .switch');
      sw.classList.toggle("on", !!ENV.autostart);
      sw.setAttribute("aria-checked", !!ENV.autostart);
      setRow("login", !!ENV.autostart);

      // off (the default): the bot answers only here and posts nothing in the Discord DM
      const dsw = q('[data-row="discord"] .switch');
      dsw.classList.toggle("on", !!ENV.discord);
      dsw.setAttribute("aria-checked", !!ENV.discord);
      setRow("discord", !!ENV.discord, ENV.discord ? "chats also show in your dm" : "chats stay here");

      const keys = "Ctrl+Alt+Space ask · Ctrl+Alt+R region";
      if (linux && ENV.wayland && (ENV.desktop || "").includes("GNOME")) {
        if (ENV.gnome_shortcuts) setRow("keys", true, keys, []);
        else setRow("keys", false, keys, [button("Add", async () => {
          try { await api.invoke("add_shortcuts"); ENV = await api.invoke("env_info"); render(); }
          catch (e) { setRow("keys", false, String(e)); }
        })]);
      } else if (linux && ENV.wayland) {
        setRow("keys", false, "bind prominence-overlay --toggle / --region", []);
      } else {
        const [a, b] = ENV.hotkeys || [false, false];
        const detail = a && b ? keys : !a && !b ? "Ctrl+Alt+Space and Ctrl+Alt+R are taken" :
          !a ? "Ctrl+Alt+Space is taken by another app" : "Ctrl+Alt+R is taken by another app";
        setRow("keys", a && b, detail, []);
      }
    }

    q('[data-row="login"] .switch').onclick = async () => {
      try { ENV.autostart = await api.invoke("set_autostart", { on: !ENV.autostart }); } catch (e) { /* leave it */ }
      render();
    };
    q('[data-row="discord"] .switch').onclick = async () => {
      try { ENV.discord = await api.invoke("set_discord", { on: !ENV.discord }); } catch (e) { /* leave it */ }
      render();
    };
    q('[data-act="done"]').onclick = () => api.invoke("finish_setup");
    api.listen("setup-open", async () => {
      ENV = await api.invoke("env_info");
      render();
      el.classList.remove("opening"); void el.offsetWidth; el.classList.add("opening");
    });
    render();
    return { el, render };
  }

  // ------------------------------------------------------------------ intro (Intro.swift)
  // the one-time callout beside the orb after the first setup: "hey! i live here" and how to open the chat, its tail
  // pointing at the orb (data-side: which side of the orb the bubble is on). Fades in, fades out by itself after a
  // few seconds, or at once when it or the orb is clicked (the orb click still opens the chat).
  function introView(into) {
    const el = mount("t-intro", into);
    const side = Q.get("side") || "left";
    el.dataset.side = side;
    const keys = ENV && ENV.hotkeys && ENV.hotkeys[0] && !ENV.wayland;
    el.querySelector(".i-detail").textContent = keys ? "click me or press Ctrl+Alt+Space" : "click me to chat";
    el.setAttribute("aria-label", "hey! i live here");
    let gone = false;
    const out = () => { gone = true; el.classList.add("out"); };
    const dismiss = () => { if (gone) return; out(); if (!mock) api.invoke("dismiss_intro"); };
    el.addEventListener("click", dismiss);
    if (!mock) {
      api.listen("intro-out", out);
      api.listen("intro-side", s => { el.dataset.side = s; });
      document.fonts.ready.then(() => requestAnimationFrame(() => {
        const m = parseFloat(getComputedStyle(document.body).paddingTop) || 0;
        const r = el.getBoundingClientRect();
        api.invoke("intro_size", { width: Math.ceil(r.width + 2 * m), height: Math.ceil(r.height + 2 * m) });
      }));
      setTimeout(dismiss, 9000);
    }
    return el;
  }

  // ------------------------------------------------------------------ boot
  window.Overlay = { api, applyTheme, orbView, panelView, selectorView, setupView, introView, emit, mock, Q,
                     get env() { return ENV; } };
  (async () => {
    try { await applyTheme(); } catch (e) { console.error(e); }
    if (mock && Q.get("scene")) {
      const s = document.createElement("script");
      s.src = "../tools/preview/scene.js";
      document.body.appendChild(s);
      return; // the scene boots the views and marks the page booted
    }
    ({ orb: orbView, panel: panelView, selector: selectorView, setup: setupView, intro: introView }[VIEW] || panelView)();
    api.listen("theme-changed", applyTheme);
    html.classList.add("booted");
  })();
})();
