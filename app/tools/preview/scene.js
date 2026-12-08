// Preview scenes for the browser mock: the same staging as the macOS app's `--uitest <state>` (a 520x560 desktop
// with a document window, the orb 40px in from the lower right, the panel beside it, the setup panel centered), so
// the three renders line up for the side-by-side comparisons. Loaded by app.js when the page has ?scene=<state>.
(function () {
  const O = window.Overlay, Q = O.Q, html = document.documentElement;
  const state = Q.get("scene");
  const dark = O.env.scheme === "dark";
  html.classList.add("scene", "view-" + (state.startsWith("setup") ? "setup" : state.startsWith("selector") ? "selector" :
    state.startsWith("intro") ? "intro" : "panel"));
  html.classList.remove("view-panel");

  const css = document.createElement("link");
  css.rel = "stylesheet";
  css.href = "../tools/preview/preview.css";
  document.head.appendChild(css);

  // desktop + a document window (like BackdropView in ../macos/Sources/main.swift)
  const desk = document.createElement("div");
  desk.className = "desk";
  const body = "The overlay now floats over fullscreen apps and keeps its place between launches. Region capture " +
    "leaves its own windows out of the shot. Replies arrive in the same conversation as the direct messages.";
  desk.innerHTML = `<div class="doc"><h1>Release notes</h1><p>${body} ${body}</p><div class="block"></div></div>`;
  document.body.appendChild(desk);

  const sample = sampleCapture();
  const orbHost = document.createElement("div");
  orbHost.className = "orb-host";
  document.body.appendChild(orbHost);
  const orb = O.orbView(orbHost);
  orb.classList.remove("appear");

  const panelStates = ["expanded", "thumb", "reply", "working-reply", "note"];
  if (["hover", "working", "unread"].includes(state)) orb.classList.add(state);
  if (state.startsWith("intro")) {
    // like --uitest intro / intro-left: the callout beside the orb (intro-left: orb on the left half, bubble flips right)
    const left = state === "intro";
    if (!left) { orbHost.style.left = "48px"; orbHost.style.top = "260px"; }
    const host = document.createElement("div");
    host.className = "intro-host";
    document.body.appendChild(host);
    const el = O.introView(host);
    el.dataset.side = left ? "left" : "right";
    el.style.animation = "none";
    document.fonts.ready.then(() => requestAnimationFrame(() => {
      const o = orbHost.getBoundingClientRect();
      const cx = o.left + o.width / 2, cy = o.top + o.height / 2, r = 24, gap = 6;
      const w = el.offsetWidth, h = el.offsetHeight;
      el.style.left = Math.round(left ? cx - r - gap - w : cx + r + gap) + "px";
      el.style.top = Math.round(cy - h / 2) + "px";
      html.classList.add("booted");
    }));
    return;
  }
  if (panelStates.includes(state)) {
    const host = document.createElement("div");
    host.className = "panel-host";
    document.body.appendChild(host);
    const p = O.panelView(host);
    p.card.dataset.side = "left";
    if (state === "thumb") {
      p.attach("", "region 412×230", 412, 230, sample);
      p.field.value = "why is this failing";
      p.refreshInput();
    }
    if (state === "reply" || state === "working-reply") {
      p.addBubble({ text: "why is this failing", local: [{ url: sample, w: 412, h: 230 }], fromUser: true });
      p.addBubble({ text: "the **build step** dies before tests run: `swiftc` cant find `SwiftBridging` because two " +
        "modulemaps define it.\n\n- hide the stale one with a VFS overlay\n- or reinstall the command line tools\n\n" +
        "full log in [build.log](https://example.com/build.log)" });
      p.addBubble({ text: "ok do the overlay one", fromUser: true });
      p.setWorking(state === "working-reply" ? "reading files" : "");
      orb.classList.add("working");
    }
    if (state === "note") {
      p.addBubble({ text: "what changed in the overlay?", fromUser: true });
      p.addBubble({ text: "couldnt reach the bot: cant find the bot's endpoint file (is prominence-chan running on this computer?)", isNote: true });
    }
    // the input row is the orb's height and level with it; the panel grows upward from there
    requestAnimationFrame(() => requestAnimationFrame(() => {
      p.card.style.top = (500 - p.card.offsetHeight) + "px";
      p.field.focus();
      html.classList.add("booted");
    }));
    return;
  }
  if (state.startsWith("setup")) {
    const host = document.createElement("div");
    host.className = "setup-host";
    document.body.appendChild(host);
    const s = O.setupView(host);
    s.el.classList.remove("opening");
    requestAnimationFrame(() => {
      s.el.style.top = Math.round(220 - s.el.offsetHeight / 2) + "px";
      html.classList.add("booted");
    });
    return;
  }
  if (state.startsWith("selector")) {
    const host = document.createElement("div");
    host.className = "selector-host";
    document.body.appendChild(host);
    const s = O.selectorView(host);
    if (state === "selector") s.draw(90, 200, 300, 190);
    html.classList.add("booted");
    return;
  }
  html.classList.add("booted");

  // a fake terminal screenshot for the attachment states (UITestDelegate.sampleCapture)
  function sampleCapture() {
    const c = document.createElement("canvas");
    c.width = 824; c.height = 460;
    const g = c.getContext("2d");
    g.scale(2, 2);
    g.fillStyle = "#1c1c1c"; g.fillRect(0, 0, 412, 230);
    g.font = '14px Menlo, "Cascadia Mono", monospace';
    g.textBaseline = "top";
    [["$ ./build.sh", "#fff"], ["error: redefinition of module 'SwiftBridging'", "#ff453a"],
     ["  module SwiftBridging {", "#b3b3b3"], ["         ^", "#32d74b"], ["note: previous definition is here", "#b3b3b3"],
     ["1 error generated.", "#d9d9d9"]].forEach(([t, col], i) => { g.fillStyle = col; g.fillText(t, 16, 16 + i * 22); });
    return c.toDataURL("image/png");
  }
})();
