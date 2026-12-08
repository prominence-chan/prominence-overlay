# Prominence Overlay for Windows and Linux

prominence-chan as a small round avatar that floats above every app. Click it for a small chat panel beside it:
bubbles above, one input row below with the text, the region chip, the `+` tools chip and send. It talks to the
prominence-chan bot running on the same computer, in the same owner conversation as the Discord DM, so it needs
[prominence-chan](https://github.com/prominence-chan/prominence-chan) running there. The macOS
version is the native Swift app in `../macos`; this is its Windows/Linux sibling (Tauri 2: Rust + a small web UI,
~10 MB installed, uses the system webview).

It is the same app as the macOS one: same layout, pieces, sizes, tools, wording and states (the orb, the panel, the
thumbnail chip, the typing dots, the status dot, the region selector, the setup panel). Only the theme follows the OS:

| Windows 11 (Fluent) | Linux (GNOME / libadwaita) |
| --- | --- |
| Acrylic chat panel, Mica setup panel, DWM 8 px corners and shadow, Segoe UI Variable, the Windows accent color, 4/8 px Fluent radii, subtle tool buttons, accent button, Fluent toggle, Fluent-style icons, native menus | libadwaita popover/dialog colors and shadow, Adwaita Sans (Cantarell before GNOME 48), 15/12/6 px radii, flat circular tool buttons, circular suggested-action send, the adw switch, OSD capsules in the selector, symbolic icons, the GNOME `accent-color` (settings portal) |

Both follow the system's dark/light setting. `docs/screenshots/compare-*.png` put some states next to the macOS app's
(columns macOS / Windows 11 / GNOME, rows light / dark); `tools/preview/` renders them (`mac.sh` for the mac app's
`--uitest` states, `render.sh` for the browser previews of these, `compare.py` for the sheets).

## How it connects

The bot (`overlay_bridge.py`, started by `bot.py`) listens on `127.0.0.1:47823` and writes `{"port", "token"}` (mode 0600) to the per-user config dir:

- Windows: `%APPDATA%\prominence\overlay_endpoint.json`
- Linux: `$XDG_CONFIG_HOME/prominence/overlay_endpoint.json` (usually `~/.config/prominence/`)
- macOS: `~/Library/Application Support/prominence/overlay_endpoint.json`

The overlay re-reads it on every request, so restarting the bot never needs an overlay restart. Requests carry the
token as a bearer header; the bot also refuses any request with an `Origin` header or a non-loopback `Host`, so web
pages can't talk to it. Override the file with `PROMINENCE_OVERLAY_ENDPOINT=<path>`.

Optional, off by default: a bot on *another* computer over Tailscale. Set `"overlay_remote": true` in the bot's
`config.json` and restart it; it then also listens on its Tailscale IPv4 only, accepts only nodes owned by the same
Tailscale user, and needs a per-device token. Get one with `python3 overlay_pair.py new` on the bot's machine and
type `/pair prom://…` (the link it prints) in the chat box; `/pair off` goes back to this computer's bot. `overlay_pair.py list` / `revoke <id>`
manage devices.

## Install

**Windows 10/11 (x64)**: run `Prominence Overlay_<version>_x64-setup.exe` (per-user, no admin) or the `.msi` from CI.
WebView2 ships with Windows 11; on Windows 10 the installer fetches it.

**Linux (x86_64)**: either
- `sudo apt install ./prominence-overlay_<version>_amd64.deb` (Debian/Ubuntu 22.04+), or
- `chmod +x Prominence*.AppImage && ./Prominence*.AppImage` (any distro with glibc 2.35+; needs `libfuse2`, or run it
  with `--appimage-extract-and-run`).

On first launch the setup panel (same rows as the mac one: a status disc, a name, one short line, its control) shows
what the OS needs, then Done:

- Screen capture: Windows and X11 need nothing ("on"). Wayland goes through the xdg-desktop-portal Screenshot API
  ("Allow" once; region capture uses the desktop's own picker).
- Start at login: a switch (Run key on Windows, `~/.config/autostart` on Linux).
- Discord: a switch, off by default (saved in the app's `config.json`, sent with every question). Off: the bot answers
  only in the overlay and posts nothing in the Discord DM; images/files it sends come from the bot's `/media`
  endpoint (files are saved to Downloads when clicked). On: questions are mirrored into the DM and replies show in
  both, like before.
- Shortcuts: Ctrl+Alt+Space ask · Ctrl+Alt+R region. Wayland has no global hotkeys, so on GNOME "Add" creates the
  two custom shortcuts (they run `prominence-overlay --toggle` / `--region`, which the running instance picks up);
  elsewhere bind those commands yourself. The windows run through XWayland so the avatar can stay on top and
  remember where you dragged it (`PROM_NATIVE_WAYLAND=1` opts out).

After Done, a one-time intro (as on the mac): a callout beside the avatar, "hey! i live here" / "click me or press
Ctrl+Alt+Space" ("click me to chat" without hotkeys), its tail pointing at the avatar on whichever side has room: a
TeachingTip on Windows, a popover with its arrow on GNOME (its own transparent `intro` window). It fades out after 9s,
or at once on a click on it or on the avatar (which still opens the chat). Shown once (`intro_shown` in `config.json`).

The avatar starts in the top-right corner of the primary screen (16px in from the work area's edges) until you drag
it; dragged positions are remembered.

Right-click the avatar (the mac menu): Ask…, Region Screenshot, Clear Chat, Setup…, Relaunch, Quit. Drag it
anywhere. In the box: Enter sends, Esc closes, paste an image straight in. The `+` chip opens the tools menu: Region
screenshot, Full screenshot, Paste clipboard, Current app + window title; or type `/region`, `/screen`, `/clip`,
`/app`, `/clear`.

## Behavior notes

- Always on top, re-asserted every few seconds, so it stays above borderless/windowed-fullscreen games. Exclusive
  fullscreen (DirectX/Vulkan exclusive mode) owns the display on Windows and nothing can draw over it; Wayland and
  GNOME put focused fullscreen windows above "always on top" ones.
- Windows: the overlay's windows are excluded from all screen captures (`WDA_EXCLUDEFROMCAPTURE`), so they never show
  up in its own region shots or in your recordings/streams (`PROMINENCE_OVERLAY_SHOW_IN_CAPTURES=1` turns that off,
  which the CI test uses for its screenshots). X11: it hides itself for the grab.
- Region capture freezes the screen under the pointer and lets you drag a rectangle on that copy (Esc or right-click
  cancels); the crop is attached as a PNG at full resolution.
- "Current app + window title" names the app that was in front when the panel opened (Windows; X11 and XWayland
  apps on Wayland).
- The avatar comes from the bot (`GET /avatar`), cached for a week.

## Build

```sh
./build.sh linux      # dist/*.deb + dist/*.AppImage   (Docker, Ubuntu 22.04 amd64 image from build/Dockerfile)
./build.sh windows    # dist/*-setup.exe               (cross-compiled with cargo-xwin + NSIS)
```

The `.msi` needs WiX, which only runs on Windows: CI (`.github/workflows/ci.yml` at the repo root) builds `.msi` +
`.exe` on `windows-latest` and `.deb` + `.AppImage` on `ubuntu-22.04`. Natively:
`npm i -g @tauri-apps/cli@2 && cd src-tauri && tauri build`.

## Develop and test

- UI without the app: open `ui/index.html?view=panel&os=windows&scheme=dark&demo=reply,thumb` in a browser (mock
  backend). Views: `orb`, `panel`, `selector`, `setup`; `os=windows|linux`, `scheme=dark|light`, `accent=%23hex`,
  `demo=reply,working,thumb,note,typed`, setup extras `bot=down`, `wayland=1`, `mode=remote`, `discord=1`. The intro
  callout has preview scenes too: `tools/preview/render.sh intro intro-left` (and `mac.sh intro intro-left` for the
  mac twin).
- Without a bot: `python3 overlay_bridge.py mock --log sent.jsonl` (in a prominence-chan checkout) serves the real endpoint with a
  stand-in backend that answers with what it received.
- `tests/e2e.py` (repo root) drives an installed overlay end to end (open, ask, region capture of a known pattern,
  reply) against that stand-in and saves screenshots; CI runs it on Windows, Linux (Xvfb) and macOS.
