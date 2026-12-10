//! Prominence Overlay for Windows and Linux: the macOS app (../macos) on Tauri, same UI with each OS's theme. A
//! floating round avatar that's always on top, a small chat panel beside it (bubbles, one input row with the region
//! chip, the tools chip and send), region capture, a setup panel. Talks to the prominence-chan bot running on the same computer
//! through its localhost endpoint (port + token from the endpoint file the bot writes, see bridge.rs), or, opt-in, to
//! a bot on another computer over Tailscale after pairing.
//!
//! Windows: "orb" (the avatar, transparent), "panel" (the chat flyout), "selector" (region picker over a frozen
//! screenshot, made on demand), "setup" (what the OS has to allow, made on demand) and "intro" (the one-time "hey! i
//! live here" callout beside the orb after the first setup). The web UI in ../ui picks its
//! view from ?view= and its theme from env_info().os (Fluent on Windows, libadwaita look on Linux).

mod bridge;
mod capture;
mod platform;

use base64::{engine::general_purpose::STANDARD as B64, Engine};
use serde::{Deserialize, Serialize};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::{
    AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindow, WebviewWindowBuilder,
    WindowEvent,
};

/// The chat panel is 340 wide (as on macOS); on Linux the window adds a margin for the shadow the page draws (on
/// Windows DWM draws it around the window itself). The setup panel likewise.
const PANEL_W: f64 = 340.0;
const PANEL_MARGIN: f64 = if cfg!(windows) { 0.0 } else { 14.0 };
const SETUP_W: f64 = 328.0;
const SETUP_MARGIN: f64 = if cfg!(windows) { 0.0 } else { 20.0 };
/// The intro window draws its own shadow on both systems (its bubble has a tail, which no DWM frame has).
const INTRO_MARGIN: f64 = 24.0;
/// The orb window is 72px with the 48px circle in the middle.
const ORB_WIN: f64 = 72.0;
const ORB: f64 = 48.0;
/// Where the orb starts until it's dragged: the top-right corner of the primary screen's work area, the circle this
/// far in from both edges.
const ORB_INSET: f64 = 16.0;
/// The intro callout: its tail tip stops this far from the orb's circle.
const INTRO_GAP: f64 = 6.0;

#[derive(Serialize, Deserialize, Default, Clone)]
struct Remote {
    host: String,
    port: u16,
    token: String,
    device: String,
}

#[derive(Serialize, Deserialize, Default, Clone)]
#[serde(default)]
struct Config {
    /// a paired bot on another computer; None = the bot on this computer (the normal setup)
    remote: Option<Remote>,
    /// where the local bot's endpoint file is, if not the default
    endpoint_file: Option<String>,
    orb: Option<(i32, i32)>,
    setup_done: bool,
    /// Wayland: the screenshot portal has answered once (the setup row's "Allow")
    portal_ok: bool,
    /// the one-time intro callout ("hey! i live here") has been shown
    intro_shown: bool,
    /// the setup panel's Discord switch, off by default: on, questions are mirrored into the Discord DM and the bot
    /// answers there too; off, the exchange stays in the overlay. Sent with every /send.
    discord: bool,
}

#[derive(Default)]
struct State {
    cfg: Mutex<Config>,
    shot: Mutex<Option<capture::Shot>>,
    capturing: AtomicBool,
    asking: AtomicBool,
    panel_hidden_at: Mutex<Option<Instant>>,
    panel_h: Mutex<f64>,
    hotkeys: Mutex<(bool, bool)>,
    orb_saved: Mutex<Option<Instant>>,
    /// a native menu (the tools chip's) is up: the panel losing focus to it shouldn't collapse the panel
    menu_open: AtomicBool,
    /// the app that was in front before the panel opened, for /app: (name, window title)
    front: Mutex<Option<(String, String)>>,
    setup_shown: AtomicBool,
    /// the intro window's size as the page reported it (logical px, shadow margin included)
    intro_size: Mutex<(f64, f64)>,
    /// where place_orb put the orb by default (moves to there aren't drags, so they aren't saved)
    orb_default: Mutex<Option<(i32, i32)>>,
}

type St<'a> = tauri::State<'a, Arc<State>>;

fn os_name() -> &'static str {
    if cfg!(windows) { "windows" } else if cfg!(target_os = "linux") { "linux" } else { "other" }
}

fn config_path(app: &AppHandle) -> std::path::PathBuf {
    let dir = app.path().app_config_dir().unwrap_or_else(|_| std::env::temp_dir().join("prominence-overlay"));
    let _ = std::fs::create_dir_all(&dir);
    dir.join("config.json")
}

fn load_config(app: &AppHandle) -> Config {
    std::fs::read(config_path(app)).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
}

fn save_config(app: &AppHandle, cfg: &Config) {
    let p = config_path(app);
    if let Ok(b) = serde_json::to_vec_pretty(cfg) {
        let tmp = p.with_extension("tmp");
        if std::fs::write(&tmp, b).is_ok() {
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                let _ = std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600));
            }
            let _ = std::fs::rename(&tmp, &p);
        }
    }
}

fn endpoint(st: &State) -> Result<bridge::Endpoint, String> {
    let c = st.cfg.lock().unwrap().clone();
    if let Some(r) = c.remote {
        return Ok(bridge::Endpoint { host: r.host, port: r.port, token: r.token });
    }
    bridge::local_endpoint(c.endpoint_file.as_deref())
}

fn win(app: &AppHandle, label: &str) -> Option<WebviewWindow> {
    app.get_webview_window(label)
}

// ---------------------------------------------------------------- env / theme

#[derive(Serialize)]
struct Env {
    os: &'static str,
    scheme: &'static str,
    accent: Option<String>,
    wayland: bool,
    desktop: String,
    /// "local" or "remote"
    mode: &'static str,
    host: String,
    endpoint_file: String,
    version: String,
    autostart: bool,
    hotkeys: (bool, bool),
    gnome_shortcuts: bool,
    capture_excludes_self: bool,
    /// screenshots work without asking (Windows, X11) or the portal has said yes (Wayland)
    capture_ok: bool,
    discord: bool,
}

#[tauri::command]
async fn env_info(app: AppHandle, st: St<'_>) -> Result<Env, String> {
    let c = st.cfg.lock().unwrap().clone();
    let desktop = platform::desktop();
    let wayland = capture::is_wayland();
    Ok(Env {
        os: os_name(),
        scheme: platform::scheme().await,
        accent: platform::accent().await,
        wayland,
        gnome_shortcuts: wayland && desktop.contains("GNOME") && platform::gnome_shortcuts_present(),
        desktop,
        mode: if c.remote.is_some() { "remote" } else { "local" },
        host: c.remote.as_ref().map(|r| r.host.clone()).unwrap_or_else(|| "127.0.0.1".into()),
        endpoint_file: bridge::endpoint_file(c.endpoint_file.as_deref()).to_string_lossy().into_owned(),
        version: app.package_info().version.to_string(),
        autostart: platform::autostart_enabled(),
        hotkeys: *st.hotkeys.lock().unwrap(),
        capture_excludes_self: platform::capture_excludes_self(),
        capture_ok: !wayland || c.portal_ok,
        discord: c.discord,
    })
}

// ---------------------------------------------------------------- pairing

#[tauri::command]
async fn pair(app: AppHandle, st: St<'_>, link: String, address: String) -> Result<String, String> {
    let (host, port, code) = bridge::parse_pair(&link, &address)?;
    let name = hostname();
    let (h2, n2) = (host.clone(), name.clone());
    let (device, token) =
        tauri::async_runtime::spawn_blocking(move || bridge::pair(&h2, port, &code, &n2, os_name()))
            .await
            .map_err(|e| e.to_string())??;
    let cfg = {
        let mut c = st.cfg.lock().unwrap();
        c.remote = Some(Remote { host, port, token, device });
        c.clone()
    };
    save_config(&app, &cfg);
    refresh_avatar(app.clone());
    Ok(name)
}

fn hostname() -> String {
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::fs::read_to_string("/etc/hostname").map(|s| s.trim().to_string()))
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_else(|_| format!("{} pc", os_name()))
}

/// Back to the bot on this computer.
#[tauri::command]
fn use_local(app: AppHandle, st: St<'_>) {
    let cfg = {
        let mut c = st.cfg.lock().unwrap();
        c.remote = None;
        c.clone()
    };
    save_config(&app, &cfg);
    let _ = std::fs::remove_file(avatar_path(&app));
    refresh_avatar(app);
}

#[tauri::command]
async fn ping(st: St<'_>) -> Result<serde_json::Value, String> {
    let ep = endpoint(&st)?;
    tauri::async_runtime::spawn_blocking(move || ep.ping()).await.map_err(|e| e.to_string())?
}

// ---------------------------------------------------------------- avatar

fn avatar_path(app: &AppHandle) -> std::path::PathBuf {
    let dir = app.path().app_data_dir().unwrap_or_else(|_| std::env::temp_dir());
    let _ = std::fs::create_dir_all(&dir);
    dir.join("avatar.png")
}

#[tauri::command]
fn avatar(app: AppHandle) -> Option<String> {
    std::fs::read(avatar_path(&app)).ok().map(|b| format!("data:image/png;base64,{}", B64.encode(b)))
}

fn refresh_avatar(app: AppHandle) {
    let st = app.state::<Arc<State>>().inner().clone();
    std::thread::spawn(move || {
        let Ok(ep) = endpoint(&st) else { return };
        let p = avatar_path(&app);
        let fresh = std::fs::metadata(&p)
            .and_then(|m| m.modified())
            .map(|t| t.elapsed().unwrap_or_default() < Duration::from_secs(7 * 86400))
            .unwrap_or(false);
        if fresh && p.exists() {
            return;
        }
        if let Ok(png) = ep.avatar() {
            if png.starts_with(&[0x89, b'P', b'N', b'G']) && std::fs::write(&p, &png).is_ok() {
                let _ = app.emit("avatar", format!("data:image/png;base64,{}", B64.encode(&png)));
            }
        }
    });
}

// ---------------------------------------------------------------- panel placement

/// Put the panel beside the orb like on macOS: on the side away from the nearer screen edge, 8px from the circle, its
/// 48px input row level with the orb (the panel grows upward from there; pushed down if it would leave the screen).
/// Everything in physical pixels.
fn place_panel(app: &AppHandle) {
    let (Some(orb), Some(panel)) = (win(app, "orb"), win(app, "panel")) else { return };
    let (Ok(op), Ok(os)) = (orb.outer_position(), orb.outer_size()) else { return };
    let s = orb.scale_factor().unwrap_or(1.0);
    let mon = orb.current_monitor().ok().flatten();
    let (mx, my, mw, mh) = match &mon {
        Some(m) => {
            let wa = m.work_area();
            (wa.position.x, wa.position.y, wa.size.width as i32, wa.size.height as i32)
        }
        None => (0, 0, 1920, 1080),
    };
    let px = |v: f64| (v * s).round() as i32;
    let pad = (os.width as i32 - px(ORB)) / 2;
    let (cx0, cy0, cd) = (op.x + pad, op.y + pad, px(ORB));
    let m = px(PANEL_MARGIN);
    let total_h = *app.state::<Arc<State>>().panel_h.lock().unwrap();
    let (w, h) = (px(PANEL_W), px((total_h - 2.0 * PANEL_MARGIN).max(ORB)));
    let gap = px(8.0);
    let left_of_orb = cx0 + cd / 2 > mx + mw / 2;
    let x = if left_of_orb { cx0 - gap - w } else { cx0 + cd + gap };
    let x = x.clamp(mx + px(8.0), (mx + mw - w - px(8.0)).max(mx));
    let y = (cy0 + cd - h).max(my + px(8.0)).min((my + mh - h - px(8.0)).max(my));
    let _ = panel.set_size(PhysicalSize::new((w + 2 * m) as u32, (h + 2 * m) as u32));
    let _ = panel.set_position(PhysicalPosition::new(x - m, y - m));
    let _ = panel.emit("panel-side", if left_of_orb { "left" } else { "right" });
}

#[tauri::command]
fn panel_size(app: AppHandle, st: St<'_>, height: f64) {
    let h = height.clamp(ORB + 2.0 * PANEL_MARGIN, 640.0);
    let changed = {
        let mut cur = st.panel_h.lock().unwrap();
        let c = (*cur - h).abs() > 0.5;
        *cur = h;
        c
    };
    if changed {
        place_panel(&app);
    }
}

fn show_panel(app: &AppHandle) {
    show_panel_focus(app, true);
}

fn show_panel_focus(app: &AppHandle, focus: bool) {
    let Some(panel) = win(app, "panel") else { return };
    if !panel.is_visible().unwrap_or(false) {
        // remember what was in front (for /app) before the panel takes the focus
        if let Some(f) = platform::front_window() {
            *app.state::<Arc<State>>().front.lock().unwrap() = Some(f);
        }
    }
    place_panel(app);
    let _ = panel.show();
    if focus {
        let _ = panel.set_focus();
    }
    platform::keep_on_top(&panel);
    // X11 window managers ignore a focus request for a window that isn't mapped yet: ask again once it is
    #[cfg(target_os = "linux")]
    if focus {
        let app2 = app.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(90));
            let app3 = app2.clone();
            let _ = app2.run_on_main_thread(move || {
                if let Some(p) = win(&app3, "panel") {
                    if p.is_visible().unwrap_or(false) && !p.is_focused().unwrap_or(false) {
                        let _ = p.set_focus();
                    }
                }
            });
        });
    }
    let _ = panel.emit("panel-open", ());
    let _ = app.emit_to("orb", "orb-state", "seen");
}

fn hide_panel(app: &AppHandle) {
    if let Some(p) = win(app, "panel") {
        if p.is_visible().unwrap_or(false) {
            *app.state::<Arc<State>>().panel_hidden_at.lock().unwrap() = Some(Instant::now());
            let _ = p.emit("panel-close", ());
            let _ = p.hide();
        }
    }
}

#[tauri::command]
fn toggle_panel(app: AppHandle, st: St<'_>) {
    dismiss_intro(app.clone());
    if !st.cfg.lock().unwrap().setup_done {
        open_setup(&app);
        return;
    }
    let visible = win(&app, "panel").map(|p| p.is_visible().unwrap_or(false)).unwrap_or(false);
    // a click on the orb blurs the panel first (which hides it): don't pop it right back open
    let just_hidden = st.panel_hidden_at.lock().unwrap().map(|t| t.elapsed() < Duration::from_millis(350)).unwrap_or(false);
    if visible {
        hide_panel(&app);
    } else if !just_hidden {
        show_panel(&app);
    }
}

#[tauri::command]
fn collapse(app: AppHandle) {
    hide_panel(&app);
}

/// Show the panel without taking the focus (a note arrived while it was closed).
#[tauri::command]
fn peek(app: AppHandle) {
    if !win(&app, "panel").map(|p| p.is_visible().unwrap_or(false)).unwrap_or(false) {
        show_panel_focus(&app, false);
    }
}

// ---------------------------------------------------------------- asking

#[derive(Serialize, Clone)]
struct Working {
    label: Option<String>,
}

#[tauri::command]
fn send(app: AppHandle, st: St<'_>, text: String, images: Vec<String>) -> Result<(), String> {
    let ep = endpoint(&st)?;
    let discord = st.cfg.lock().unwrap().discord;
    let pngs: Vec<Vec<u8>> = images.iter().filter_map(|b| B64.decode(b).ok()).collect();
    let state = st.inner().clone();
    state.asking.store(true, Ordering::SeqCst);
    std::thread::spawn(move || {
        let a1 = app.clone();
        let a2 = app.clone();
        let _ = app.emit_to("orb", "orb-state", "working");
        let res = ep.ask(
            &text,
            &pngs,
            discord,
            &move |label| {
                let _ = a1.emit_to("panel", "bot-working", Working { label });
            },
            &move |m| {
                let _ = a2.emit_to("panel", "bot-message", m);
                let hidden = !win(&a2, "panel").map(|p| p.is_visible().unwrap_or(false)).unwrap_or(false);
                if hidden {
                    let _ = a2.emit_to("orb", "orb-state", "unread");
                }
            },
        );
        state.asking.store(false, Ordering::SeqCst);
        if let Err(e) = res {
            let _ = app.emit_to("panel", "bot-error", e);
            let _ = app.emit_to("panel", "bot-working", Working { label: None });
        }
        let visible = win(&app, "panel").map(|p| p.is_visible().unwrap_or(false)).unwrap_or(false);
        let _ = app.emit_to("orb", "orb-state", if visible { "idle" } else { "done" });
    });
    Ok(())
}

// ---------------------------------------------------------------- tools

#[derive(Serialize, Clone)]
struct Attach {
    png: String,
    label: String,
    w: u32,
    h: u32,
}

fn attach(app: &AppHandle, png: Vec<u8>, label: String) {
    let (w, h) = capture::dims(&png);
    show_panel(app);
    let _ = app.emit_to("panel", "attach", Attach { png: B64.encode(&png), label, w, h });
}

fn tool_error(app: &AppHandle, msg: String) {
    show_panel(app);
    let _ = app.emit_to("panel", "tool-error", msg);
}

/// Physical rect of the monitor containing (x, y).
fn monitor_rect(app: &AppHandle, x: i32, y: i32) -> (i32, i32, u32, u32) {
    app.monitor_from_point(x as f64, y as f64)
        .ok()
        .flatten()
        .or_else(|| app.primary_monitor().ok().flatten())
        .map(|m| (m.position().x, m.position().y, m.size().width, m.size().height))
        .unwrap_or((0, 0, 1920, 1080))
}

fn cursor_or_orb(app: &AppHandle) -> (i32, i32) {
    if let Ok(p) = app.cursor_position() {
        return (p.x as i32, p.y as i32);
    }
    win(app, "orb")
        .and_then(|o| o.outer_position().ok())
        .map(|p| (p.x + 36, p.y + 36))
        .unwrap_or((0, 0))
}

/// Hide whatever of ours would end up in a capture (Windows excludes our windows by itself).
fn clear_stage(app: &AppHandle) {
    hide_panel(app);
    if !platform::capture_excludes_self() {
        if let Some(o) = win(app, "orb") {
            let _ = o.hide();
        }
        std::thread::sleep(Duration::from_millis(180)); // let the compositor drop them
    } else {
        std::thread::sleep(Duration::from_millis(60));
    }
}

fn restore_orb(app: &AppHandle) {
    if let Some(o) = win(app, "orb") {
        let _ = o.show();
        platform::keep_on_top(&o);
    }
}

#[tauri::command]
fn region(app: AppHandle, st: St<'_>) {
    if st.capturing.swap(true, Ordering::SeqCst) {
        return;
    }
    let state = st.inner().clone();
    tauri::async_runtime::spawn(async move {
        if capture::is_wayland() {
            hide_panel(&app);
            let r = capture::portal(true).await;
            state.capturing.store(false, Ordering::SeqCst);
            match r {
                Ok(png) => attach(&app, png, "region".into()),
                Err(e) if e == "cancelled" => show_panel(&app),
                Err(e) => tool_error(&app, e),
            }
            return;
        }
        let (x, y) = cursor_or_orb(&app);
        let rect = monitor_rect(&app, x, y);
        let a = app.clone();
        let grabbed = tauri::async_runtime::spawn_blocking(move || {
            clear_stage(&a);
            capture::grab_monitor(x, y, rect)
        })
        .await
        .map_err(|e| e.to_string())
        .and_then(|r| r);
        let img = match grabbed {
            Ok(img) => img,
            Err(e) => {
                state.capturing.store(false, Ordering::SeqCst);
                restore_orb(&app);
                return tool_error(&app, e);
            }
        };
        let jpeg = capture::preview(&img);
        *state.shot.lock().unwrap() = Some(capture::Shot { img, jpeg });
        if let Err(e) = open_selector(&app, x, y) {
            state.capturing.store(false, Ordering::SeqCst);
            restore_orb(&app);
            tool_error(&app, e);
        }
    });
}

/// The region selector's window, made once (at startup, so the first capture doesn't wait for a page load).
fn selector_window(app: &AppHandle) -> Result<WebviewWindow, String> {
    if let Some(w) = win(app, "selector") {
        return Ok(w);
    }
    WebviewWindowBuilder::new(app, "selector", WebviewUrl::App("index.html?view=selector".into()))
        .title("prominence region")
        .decorations(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .resizable(false)
        .shadow(false)
        .visible(false)
        .build()
        .map_err(|e| e.to_string())
}

fn open_selector(app: &AppHandle, x: i32, y: i32) -> Result<(), String> {
    let mon = app
        .monitor_from_point(x as f64, y as f64)
        .ok()
        .flatten()
        .or_else(|| app.primary_monitor().ok().flatten())
        .ok_or("no monitor")?;
    let sel = selector_window(app)?;
    let _ = sel.set_position(*mon.position());
    let _ = sel.set_size(*mon.size());
    platform::exclude_from_capture(&sel);
    let _ = sel.emit("selector-show", rand_nonce());
    let _ = sel.show();
    let _ = sel.set_focus();
    platform::keep_on_top(&sel);
    Ok(())
}

fn rand_nonce() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

#[derive(Deserialize)]
struct Sel {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    vw: f64,
    vh: f64,
}

#[tauri::command]
fn selector_done(app: AppHandle, st: St<'_>, sel: Option<Sel>) {
    if let Some(w) = win(&app, "selector") {
        let _ = w.hide();
    }
    restore_orb(&app);
    st.capturing.store(false, Ordering::SeqCst);
    let shot = st.shot.lock().unwrap().take();
    let (Some(s), Some(r)) = (shot, sel) else {
        show_panel(&app);
        return;
    };
    match capture::crop(&s.img, r.x, r.y, r.w, r.h, r.vw, r.vh).and_then(|c| capture::png(&c)) {
        Ok(png) => {
            let (w, h) = capture::dims(&png);
            attach(&app, png, format!("region {w}×{h}"));
        }
        Err(e) => tool_error(&app, e),
    }
}

#[tauri::command]
fn screen(app: AppHandle, st: St<'_>) {
    if st.capturing.swap(true, Ordering::SeqCst) {
        return;
    }
    let state = st.inner().clone();
    tauri::async_runtime::spawn(async move {
        let r = if capture::is_wayland() {
            hide_panel(&app);
            capture::portal(false).await
        } else {
            let (x, y) = win(&app, "orb")
                .and_then(|o| o.outer_position().ok())
                .map(|p| (p.x + 36, p.y + 36))
                .unwrap_or_else(|| cursor_or_orb(&app));
            let rect = monitor_rect(&app, x, y);
            let a = app.clone();
            tauri::async_runtime::spawn_blocking(move || {
                clear_stage(&a);
                capture::grab_monitor(x, y, rect).and_then(|i| capture::png(&i))
            })
            .await
            .map_err(|e| e.to_string())
            .and_then(|r| r)
        };
        restore_orb(&app);
        state.capturing.store(false, Ordering::SeqCst);
        match r {
            Ok(png) => attach(&app, png, "screen".into()),
            Err(e) => tool_error(&app, e),
        }
    });
}

#[derive(Serialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
enum Clip {
    Image { png: String, w: u32, h: u32 },
    Text { text: String },
}

#[tauri::command]
fn clipboard() -> Result<Clip, String> {
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    if let Ok(img) = cb.get_image() {
        let rgba = image::RgbaImage::from_raw(img.width as u32, img.height as u32, img.bytes.into_owned())
            .ok_or("odd clipboard image")?;
        let png = capture::png(&rgba)?;
        return Ok(Clip::Image { png: B64.encode(&png), w: rgba.width(), h: rgba.height() });
    }
    match cb.get_text() {
        Ok(t) if !t.trim().is_empty() => Ok(Clip::Text { text: t }),
        _ => Err("clipboard is empty".into()),
    }
}

/// "Current app + window title": the app that was in front before the panel opened, as text for the box.
#[tauri::command]
fn front_app(st: St<'_>) -> Result<String, String> {
    let front = st.front.lock().unwrap().clone().or_else(platform::front_window);
    match front {
        Some((name, title)) if !title.is_empty() => Ok(format!("[in {name}: \"{title}\"] ")),
        Some((name, _)) => Ok(format!("[in {name}] ")),
        None if capture::is_wayland() => Err("wayland doesnt say which app is in front".into()),
        None => Err("no other app in front".into()),
    }
}

/// The tools chip's menu (the mac app's "+" menu), native, opened at the chip. Picks come back as "tool" events.
#[tauri::command]
fn tools_menu(app: AppHandle, st: St<'_>, x: f64, y: f64) -> Result<(), String> {
    let panel = win(&app, "panel").ok_or("no panel")?;
    let e = |e: tauri::Error| e.to_string();
    let item = |id: &str, title: &str, accel: Option<&str>| MenuItem::with_id(&app, id, title, true, accel).map_err(e);
    let region = item("tool:region", "Region screenshot", Some("Ctrl+Alt+R"))?;
    let screen = item("tool:screen", "Full screenshot", None)?;
    let clip = item("tool:clip", "Paste clipboard", None)?;
    let front = item("tool:app", "Current app + window title", None)?;
    let sep = PredefinedMenuItem::separator(&app).map_err(e)?;
    let hint = MenuItem::with_id(&app, "tool:hint", "Type / in the box for these", false, None::<&str>).map_err(e)?;
    let menu = Menu::with_items(&app, &[&region, &screen, &clip, &front, &sep, &hint]).map_err(e)?;
    st.menu_open.store(true, Ordering::SeqCst);
    let r = panel.popup_menu_at(&menu, tauri::LogicalPosition::new(x, y)).map_err(e);
    if cfg!(windows) {
        st.menu_open.store(false, Ordering::SeqCst); // TrackPopupMenu returns when the menu closes
    }
    r
}

/// The frozen screen for the selector backdrop, served as shot://localhost/current (http://shot.localhost on
/// Windows).
fn shot_protocol(app: &AppHandle) -> tauri::http::Response<Vec<u8>> {
    let st = app.state::<Arc<State>>();
    let body = st.shot.lock().unwrap().as_ref().map(|s| s.jpeg.clone()).unwrap_or_default();
    tauri::http::Response::builder()
        .header("Content-Type", "image/jpeg")
        .header("Cache-Control", "no-store")
        .header("Access-Control-Allow-Origin", "*")
        .body(body)
        .unwrap()
}

// ---------------------------------------------------------------- setup + menu

/// The setup panel: a borderless floating panel like the mac one (Mica + DWM corners and shadow on Windows, a
/// transparent window with the page's own card on Linux). It shows once the page has reported its height.
fn open_setup(app: &AppHandle) {
    if let Some(w) = win(app, "setup") {
        let _ = w.emit("setup-open", ());
        let _ = w.show();
        let _ = w.set_focus();
        return;
    }
    app.state::<Arc<State>>().setup_shown.store(false, Ordering::SeqCst);
    let b = WebviewWindowBuilder::new(app, "setup", WebviewUrl::App("index.html?view=setup".into()))
        .title("Set up prominence-chan")
        .inner_size(SETUP_W + 2.0 * SETUP_MARGIN, 280.0 + 2.0 * SETUP_MARGIN)
        .decorations(false)
        .resizable(false)
        .maximizable(false)
        .minimizable(false)
        .always_on_top(true)
        .shadow(cfg!(windows))
        .center()
        .visible(false);
    #[cfg(not(target_os = "macos"))]
    let b = b.transparent(true);
    let _ = b.build();
}

#[tauri::command]
async fn setup_size(app: AppHandle, st: St<'_>, height: f64) -> Result<(), String> {
    let w = win(&app, "setup").ok_or("no setup window")?;
    let h = height.clamp(120.0, 900.0);
    let _ = w.set_size(tauri::LogicalSize::new(SETUP_W + 2.0 * SETUP_MARGIN, h));
    if !st.setup_shown.swap(true, Ordering::SeqCst) {
        let _ = w.center();
        let dark = platform::scheme().await == "dark";
        platform::style_panel(&w, dark, true);
        let _ = w.show();
        let _ = w.set_focus();
    }
    Ok(())
}

#[tauri::command]
fn setup_open(app: AppHandle) {
    open_setup(&app);
}

#[tauri::command]
fn finish_setup(app: AppHandle, st: St<'_>) {
    let cfg = {
        let mut c = st.cfg.lock().unwrap();
        c.setup_done = true;
        c.clone()
    };
    save_config(&app, &cfg);
    refresh_avatar(app.clone());
    if let Some(w) = win(&app, "setup") {
        let _ = w.close();
    }
    restore_orb(&app);
    if !cfg.intro_shown {
        let app2 = app.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(350));
            let app3 = app2.clone();
            let _ = app2.run_on_main_thread(move || show_intro(&app3));
        });
    }
}

// ---------------------------------------------------------------- intro

/// Which side of the orb the callout goes on: its left when the orb sits on the right half of its screen (or there's
/// no room on the right), else its right. Returns (left_of_orb, orb circle x, y, diameter, scale) in physical px.
fn intro_side(app: &AppHandle, bubble_w: f64) -> Option<(bool, i32, i32, i32, f64)> {
    let orb = win(app, "orb")?;
    let (op, os) = (orb.outer_position().ok()?, orb.outer_size().ok()?);
    let s = orb.scale_factor().unwrap_or(1.0);
    let (mx, mw) = match orb.current_monitor().ok().flatten() {
        Some(m) => (m.work_area().position.x, m.work_area().size.width as i32),
        None => (0, 1920),
    };
    let px = |v: f64| (v * s).round() as i32;
    let cd = px(ORB);
    let pad = (os.width as i32 - cd) / 2;
    let (cx0, cy0) = (op.x + pad, op.y + pad);
    let need = px(bubble_w + INTRO_GAP);
    let room_left = cx0 - mx;
    let room_right = mx + mw - (cx0 + cd);
    let left = (cx0 + cd / 2 > mx + mw / 2 && room_left >= need) || room_right < need;
    Some((left, cx0, cy0, cd, s))
}

/// The one-time callout pointing at the orb, after the first setup's Done. A transparent, non-activating window
/// that draws its own bubble, tail and shadow (TeachingTip look on Windows, a popover with its arrow on GNOME); the
/// page reports its size (`intro_size`), then it's placed and shown. It fades out by itself after a few seconds, or
/// at once on a click on it or on the orb (which still opens the chat).
fn show_intro(app: &AppHandle) {
    let st = app.state::<Arc<State>>();
    let cfg = {
        let mut c = st.cfg.lock().unwrap();
        if c.intro_shown {
            return;
        }
        c.intro_shown = true;
        c.clone()
    };
    save_config(app, &cfg);
    if win(app, "intro").is_some() {
        return;
    }
    let left = intro_side(app, 220.0).map(|v| v.0).unwrap_or(true);
    let url = format!("index.html?view=intro&side={}", if left { "left" } else { "right" });
    let b = WebviewWindowBuilder::new(app, "intro", WebviewUrl::App(url.into()))
        .title("prominence")
        .inner_size(300.0, 100.0)
        .decorations(false)
        // resizable so GTK doesn't hold it at the webview's 200px minimum (see the orb); it has no frame to drag
        .resizable(true)
        .maximizable(false)
        .minimizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .focused(false)
        .shadow(false)
        .visible(false);
    #[cfg(not(target_os = "macos"))]
    let b = b.transparent(true);
    if let Ok(w) = b.build() {
        platform::style_orb(&w); // no activation, kept out of screenshots (Windows)
    }
}

/// Put the intro window beside the orb, vertically centered on it, its tail toward it.
fn place_intro(app: &AppHandle) {
    let Some(w) = win(app, "intro") else { return };
    let (ww, wh) = *app.state::<Arc<State>>().intro_size.lock().unwrap();
    if ww <= 0.0 {
        return;
    }
    let m = INTRO_MARGIN;
    let Some((left, cx0, cy0, cd, s)) = intro_side(app, ww - 2.0 * m) else { return };
    let px = |v: f64| (v * s).round() as i32;
    let (w_px, h_px) = (px(ww), px(wh));
    let gap = px(INTRO_GAP);
    let x = if left { cx0 - gap - (w_px - px(m)) } else { cx0 + cd + gap - px(m) };
    let y = cy0 + cd / 2 - h_px / 2;
    let size = PhysicalSize::new(w_px as u32, h_px as u32);
    let _ = w.set_min_size(Some(size));
    let _ = w.set_max_size(Some(size));
    let _ = w.set_size(size);
    let _ = w.set_position(PhysicalPosition::new(x, y));
    let _ = w.emit("intro-side", if left { "left" } else { "right" });
}

/// The intro page's size (logical px, its shadow margin included): place it and show it.
#[tauri::command]
fn intro_size(app: AppHandle, st: St<'_>, width: f64, height: f64) {
    *st.intro_size.lock().unwrap() = (width, height);
    place_intro(&app);
    if let Some(w) = win(&app, "intro") {
        if !w.is_visible().unwrap_or(false) {
            let _ = w.show();
            platform::keep_on_top(&w);
            if let Some(o) = win(&app, "orb") {
                platform::keep_on_top(&o);
            }
        }
    }
}

/// Fade the intro out and close it (no-op when it isn't up).
#[tauri::command]
fn dismiss_intro(app: AppHandle) {
    let Some(w) = win(&app, "intro") else { return };
    let _ = w.emit("intro-out", ());
    let _ = w.set_ignore_cursor_events(true);
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(380));
        let app2 = app.clone();
        let _ = app.run_on_main_thread(move || {
            if let Some(w) = win(&app2, "intro") {
                let _ = w.close();
            }
        });
    });
}

#[tauri::command]
fn set_discord(app: AppHandle, st: St<'_>, on: bool) -> bool {
    let cfg = {
        let mut c = st.cfg.lock().unwrap();
        c.discord = on;
        c.clone()
    };
    save_config(&app, &cfg);
    on
}

#[tauri::command]
fn set_autostart(on: bool) -> Result<bool, String> {
    platform::set_autostart(on)?;
    Ok(platform::autostart_enabled())
}

#[tauri::command]
async fn test_capture(app: AppHandle) -> Result<String, String> {
    if capture::is_wayland() {
        let png = capture::portal(false).await?;
        let (w, h) = capture::dims(&png);
        let st = app.state::<Arc<State>>();
        let cfg = {
            let mut c = st.cfg.lock().unwrap();
            c.portal_ok = true;
            c.clone()
        };
        save_config(&app, &cfg);
        return Ok(format!("{w}×{h}"));
    }
    let (x, y) = cursor_or_orb(&app);
    let rect = monitor_rect(&app, x, y);
    let img = tauri::async_runtime::spawn_blocking(move || capture::grab_monitor(x, y, rect))
        .await
        .map_err(|e| e.to_string())??;
    Ok(format!("{}×{}", img.width(), img.height()))
}

#[tauri::command]
fn add_shortcuts() -> Result<(), String> {
    platform::add_gnome_shortcuts()
}

#[tauri::command]
fn open_url(app: AppHandle, st: St<'_>, url: String) -> Result<(), String> {
    use tauri_plugin_opener::OpenerExt;
    // a file from an overlay-only turn: download it with the token into Downloads, then open it
    if let Some((ep, (path, name))) = endpoint(&st).ok().and_then(|ep| ep.media_path(&url).map(|p| (ep, p))) {
        let app2 = app.clone();
        std::thread::spawn(move || {
            let res = ep.fetch(&path).and_then(|data| {
                let dir = app2.path().download_dir().unwrap_or_else(|_| std::env::temp_dir());
                let name: String = name.chars().map(|c| if "/\\:*?\"<>|".contains(c) { '_' } else { c }).collect();
                let (stem, ext) = match name.rsplit_once('.') {
                    Some((s, e)) if !s.is_empty() => (s.to_string(), format!(".{e}")),
                    _ => (name.clone(), String::new()),
                };
                let mut dest = dir.join(&name);
                let mut k = 1;
                while dest.exists() {
                    dest = dir.join(format!("{stem} ({k}){ext}"));
                    k += 1;
                }
                std::fs::write(&dest, data).map_err(|e| e.to_string())?;
                app2.opener().open_path(dest.to_string_lossy(), None::<&str>).map_err(|e| e.to_string())
            });
            if let Err(e) = res {
                let _ = app2.emit_to("panel", "bot-error", format!("couldnt open that file: {e}"));
            }
        });
        return Ok(());
    }
    if !(url.starts_with("https://") || url.starts_with("http://")) {
        return Err("only web links".into());
    }
    app.opener().open_url(url, None::<&str>).map_err(|e| e.to_string())
}

/// Right-click on the orb: the mac app's menu.
#[tauri::command]
fn orb_menu(app: AppHandle) -> Result<(), String> {
    let orb = win(&app, "orb").ok_or("no orb")?;
    let e = |e: tauri::Error| e.to_string();
    let ask = MenuItem::with_id(&app, "chat", "Ask…", true, Some("Ctrl+Alt+Space")).map_err(e)?;
    let region = MenuItem::with_id(&app, "region", "Region Screenshot", true, Some("Ctrl+Alt+R")).map_err(e)?;
    let clear = MenuItem::with_id(&app, "clear", "Clear Chat", true, None::<&str>).map_err(e)?;
    let allowed = !capture::is_wayland() || app.state::<Arc<State>>().cfg.lock().unwrap().portal_ok;
    let setup_title = if allowed { "Setup…" } else { "Setup: Allow Screenshots…" };
    let setup = MenuItem::with_id(&app, "setup", setup_title, true, None::<&str>).map_err(e)?;
    let relaunch = MenuItem::with_id(&app, "relaunch", "Relaunch", true, None::<&str>).map_err(e)?;
    let quit = MenuItem::with_id(&app, "quit", "Quit", true, None::<&str>).map_err(e)?;
    let s1 = PredefinedMenuItem::separator(&app).map_err(e)?;
    let s2 = PredefinedMenuItem::separator(&app).map_err(e)?;
    let menu = Menu::with_items(&app, &[&ask, &region, &s1, &clear, &setup, &s2, &relaunch, &quit]).map_err(e)?;
    orb.popup_menu(&menu).map_err(e)
}

fn on_menu(app: &AppHandle, id: &str) {
    app.state::<Arc<State>>().menu_open.store(false, Ordering::SeqCst);
    if let Some(tool) = id.strip_prefix("tool:") {
        let _ = app.emit_to("panel", "tool", tool);
        return;
    }
    match id {
        "chat" => show_panel(app),
        "region" => region(app.clone(), app.state()),
        "clear" => {
            let _ = app.emit_to("panel", "clear", ());
        }
        "setup" => open_setup(app),
        "relaunch" => relaunch(app),
        "quit" => app.exit(0),
        _ => {}
    }
}

/// Quit and come back. The new copy waits a moment first (PROM_RELAUNCH) so the single-instance check doesn't see
/// this one still running.
fn relaunch(app: &AppHandle) {
    let exe = std::env::var_os("APPIMAGE").map(std::path::PathBuf::from).or_else(|| std::env::current_exe().ok());
    if let Some(exe) = exe {
        let _ = std::process::Command::new(exe).env("PROM_RELAUNCH", "1").spawn();
    }
    app.exit(0);
}

fn handle_args(app: &AppHandle, args: &[String]) {
    if args.iter().any(|a| a == "--region") {
        region(app.clone(), app.state());
    } else if args.iter().any(|a| a == "--toggle") {
        toggle_panel(app.clone(), app.state());
    } else if args.iter().any(|a| a == "--setup") {
        open_setup(app);
    }
}

// ---------------------------------------------------------------- startup

fn place_orb(app: &AppHandle, orb: &WebviewWindow) {
    let st = app.state::<Arc<State>>();
    let primary = orb.primary_monitor().ok().flatten();
    // the old default (lower right) used to be saved as if it had been dragged there: treat it as not dragged
    let old_default = primary.as_ref().map(|m| {
        let (wa, s) = (m.work_area(), m.scale_factor());
        (wa.position.x + wa.size.width as i32 - (96.0 * s) as i32, wa.position.y + wa.size.height as i32 - (128.0 * s) as i32)
    });
    let saved = st.cfg.lock().unwrap().orb.filter(|&p| Some(p) != old_default);
    let on_screen = |x: i32, y: i32| {
        app.available_monitors().map(|ms| {
            ms.iter().any(|m| {
                let (p, s) = (m.position(), m.size());
                x >= p.x && y >= p.y && x < p.x + s.width as i32 - 20 && y < p.y + s.height as i32 - 20
            })
        })
        .unwrap_or(false)
    };
    if let Some((x, y)) = saved.filter(|&(x, y)| on_screen(x, y)) {
        let _ = orb.set_position(PhysicalPosition::new(x, y));
        return;
    }
    // not dragged yet: the top-right corner of the primary screen, the circle ORB_INSET in from both edges (not
    // saved, so it follows the screen until the orb is dragged)
    if let Some(m) = primary {
        let wa = m.work_area();
        let s = m.scale_factor();
        let pad = (ORB_WIN - ORB) / 2.0;
        let x = wa.position.x + wa.size.width as i32 - ((ORB_INSET + ORB + pad) * s).round() as i32;
        let y = wa.position.y + ((ORB_INSET - pad) * s).round() as i32;
        *st.orb_default.lock().unwrap() = Some((x, y));
        st.cfg.lock().unwrap().orb = None;
        let _ = orb.set_position(PhysicalPosition::new(x, y));
    }
}

fn hotkeys(app: &AppHandle) {
    use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut};
    if capture::is_wayland() {
        return; // XWayland grabs only work while one of our windows has focus; GNOME shortcuts instead (setup)
    }
    let gs = app.global_shortcut();
    let m = Some(Modifiers::CONTROL | Modifiers::ALT);
    let a = gs.register(Shortcut::new(m, Code::Space)).is_ok();
    let b = gs.register(Shortcut::new(m, Code::KeyR)).is_ok();
    *app.state::<Arc<State>>().hotkeys.lock().unwrap() = (a, b);
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    // Wayland: run the windows through XWayland so the orb can stay on top and remember where it was dragged
    // (Wayland clients can do neither). Screenshots still go through the portal. PROM_NATIVE_WAYLAND=1 opts out.
    #[cfg(target_os = "linux")]
    {
        if capture::is_wayland() {
            std::env::set_var("PROM_WAYLAND", "1");
            if std::env::var_os("PROM_NATIVE_WAYLAND").is_none() {
                std::env::set_var("GDK_BACKEND", "x11");
            }
        }
        if std::env::var_os("WEBKIT_DISABLE_DMABUF_RENDERER").is_none() {
            std::env::set_var("WEBKIT_DISABLE_DMABUF_RENDERER", "1"); // transparent windows on NVIDIA / some Mesa
        }
    }

    if std::env::var_os("PROM_RELAUNCH").is_some() {
        std::env::remove_var("PROM_RELAUNCH");
        std::thread::sleep(Duration::from_millis(1200));
    }
    let state = Arc::new(State { panel_h: Mutex::new(ORB + 2.0 * PANEL_MARGIN), ..Default::default() });
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, argv, _| handle_args(app, &argv)))
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_handler(|app, sc, ev| {
                    use tauri_plugin_global_shortcut::{Code, ShortcutState};
                    if ev.state() != ShortcutState::Pressed {
                        return;
                    }
                    if sc.key == Code::KeyR {
                        region(app.clone(), app.state());
                    } else {
                        toggle_panel(app.clone(), app.state());
                    }
                })
                .build(),
        )
        .plugin(tauri_plugin_opener::init())
        .manage(state)
        .register_uri_scheme_protocol("shot", |ctx, _req| shot_protocol(ctx.app_handle()))
        .on_menu_event(|app, ev| on_menu(app, ev.id().as_ref()))
        .invoke_handler(tauri::generate_handler![
            env_info, pair, use_local, ping, avatar, panel_size, toggle_panel, collapse, peek, send, region, selector_done,
            screen, clipboard, front_app, tools_menu, setup_open, setup_size, finish_setup, set_autostart, set_discord,
            test_capture, intro_size, dismiss_intro,
            add_shortcuts, open_url, orb_menu
        ])
        .on_window_event(|w, ev| {
            let app = w.app_handle();
            match (w.label(), ev) {
                ("panel", WindowEvent::Focused(false)) => {
                    let app = app.clone();
                    std::thread::spawn(move || {
                        std::thread::sleep(Duration::from_millis(120));
                        let st = app.state::<Arc<State>>();
                        let focused = win(&app, "panel").map(|p| p.is_focused().unwrap_or(false)).unwrap_or(false);
                        if !focused && !st.capturing.load(Ordering::SeqCst) && !st.menu_open.load(Ordering::SeqCst) {
                            hide_panel(&app);
                        }
                    });
                }
                ("panel", WindowEvent::Focused(true)) => {
                    app.state::<Arc<State>>().menu_open.store(false, Ordering::SeqCst);
                }
                ("orb", WindowEvent::Moved(p)) => {
                    place_intro(app); // the intro callout follows the orb while it's up
                    let st = app.state::<Arc<State>>();
                    if *st.orb_default.lock().unwrap() == Some((p.x, p.y)) {
                        return;
                    }
                    st.cfg.lock().unwrap().orb = Some((p.x, p.y));
                    let mut last = st.orb_saved.lock().unwrap();
                    if last.map(|t| t.elapsed() > Duration::from_millis(800)).unwrap_or(true) {
                        *last = Some(Instant::now());
                        let app = app.clone();
                        std::thread::spawn(move || {
                            std::thread::sleep(Duration::from_millis(900));
                            let cfg = app.state::<Arc<State>>().cfg.lock().unwrap().clone();
                            save_config(&app, &cfg);
                        });
                    }
                }
                (_, WindowEvent::ThemeChanged(_)) => {
                    let _ = app.emit("theme-changed", ());
                }
                _ => {}
            }
        })
        .setup(|app| {
            let handle = app.handle().clone();
            let cfg = load_config(&handle);
            let first_run = !cfg.setup_done;
            *app.state::<Arc<State>>().cfg.lock().unwrap() = cfg;
            if let Some(orb) = win(&handle, "orb") {
                // GTK sizes a non-resizable window to the webview's minimum (200px): pin it to the orb's size
                let _ = orb.set_size(tauri::LogicalSize::new(ORB_WIN, ORB_WIN));
                let _ = orb.set_min_size(Some(tauri::LogicalSize::new(ORB_WIN, ORB_WIN)));
                let _ = orb.set_max_size(Some(tauri::LogicalSize::new(ORB_WIN, ORB_WIN)));
                place_orb(&handle, &orb);
                platform::style_orb(&orb);
                let _ = orb.show();
            }
            if let Some(panel) = win(&handle, "panel") {
                let h2 = handle.clone();
                tauri::async_runtime::spawn(async move {
                    let dark = platform::scheme().await == "dark";
                    if let Some(p) = win(&h2, "panel") {
                        platform::style_panel(&p, dark, false);
                    }
                });
                let _ = panel;
            }
            hotkeys(&handle);
            if !capture::is_wayland() {
                let _ = selector_window(&handle);
            }
            refresh_avatar(handle.clone());
            if first_run {
                open_setup(&handle);
            }
            // GTK re-applies a non-resizable window's natural size (the webview's 200px minimum) on its first
            // configure, after the pin above: pin it again once it's mapped
            #[cfg(target_os = "linux")]
            {
                let h5 = handle.clone();
                std::thread::spawn(move || {
                    for delay in [400u64, 1200] {
                        std::thread::sleep(Duration::from_millis(delay));
                        let h6 = h5.clone();
                        let _ = h5.run_on_main_thread(move || {
                            if let Some(o) = win(&h6, "orb") {
                                let _ = o.set_resizable(true);
                                let _ = o.set_size(tauri::LogicalSize::new(ORB_WIN, ORB_WIN));
                                place_orb(&h6, &o);
                            }
                        });
                    }
                });
            }
            // keep the orb above borderless-fullscreen apps that raise themselves
            let h3 = handle.clone();
            std::thread::spawn(move || loop {
                std::thread::sleep(Duration::from_secs(3));
                let h4 = h3.clone();
                let _ = h3.run_on_main_thread(move || {
                    if let Some(o) = win(&h4, "orb") {
                        if o.is_visible().unwrap_or(false) {
                            platform::keep_on_top(&o);
                        }
                    }
                });
            });
            let args: Vec<String> = std::env::args().collect();
            handle_args(&handle, &args);
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running the overlay");
}
