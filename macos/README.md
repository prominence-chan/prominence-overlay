# ProminenceOverlay (macOS)

A floating prominence-chan bubble for macOS: the bot's avatar sits above every app (native fullscreen included) and
opens a small chat box that talks to the same owner conversation as the Discord DM.

- click the icon (or ⌃⌥Space): chat box. Enter sends, Esc / click elsewhere collapses. Drag the icon to move it.
- `+` menu or slash commands: `/region` (⌃⌥R, drag a rectangle; it's attached as an image), `/screen`, `/clip`,
  `/app` (front app + window title), `/clear`, `/stop` (stops the running agent). Add tools in `Sources/Tools.swift`.
- right-click the icon: clear chat, Screen Recording settings, Relaunch, Quit.

Backend: [prominence-chan](https://github.com/prominence-chan/prominence-chan) on the same Mac; the overlay needs it. `overlay_bridge.py` (started by
`bot.py`) serves `127.0.0.1:47823` and writes `{"port", "token"}` (mode 0600) to
`~/Library/Application Support/prominence/overlay_endpoint.json` (`PROMINENCE_OVERLAY_ENDPOINT` or `defaults write
com.prominence.overlay endpointFile <path>` point elsewhere). `POST /send {text, images[base64]}` feeds it in as an
owner DM (same session, steer/fork routing, `dm.py ask` answers), mirrors the question with its image into the DM
(`-# <owner> via overlay`), and `GET /status?id&after` returns the bot's DM messages after it plus the working label.
The avatar comes from `GET /avatar`. Without a bot: `python3 overlay_bridge.py mock` (in a prominence-chan checkout) answers with what it got.

Install from a release (`prominence-overlay-with-bot-<version>-macos.zip` brings the bot too, `ProminenceOverlay-<version>-macos.zip`
is the app alone), or build it: `./install.sh` (= `./build.sh`; `--no-install` only builds; needs the Xcode command
line tools). Builds a universal binary with swiftc, signs it with a stable local identity,
installs `~/Applications/ProminenceOverlay.app` and loads the LaunchAgent `com.prominence.overlay` (RunAtLoad at
every login, KeepAlive restarts it after a crash or kill; Quit stays quit until next login). Log in
`~/Library/Logs/ProminenceOverlay.log`. Signing: the first build creates a self-signed code-signing certificate
"Prominence Overlay Local Signing" on your Mac, in its own keychain (`~/Library/Keychains/prominence-overlay-signing.keychain-db`,
password in `~/Library/Application Support/ProminenceOverlay/signing/`, so codesign never prompts) and every build is
signed with it and the fixed requirement `identifier "com.prominence.overlay" and certificate leaf = H"<cert sha1>"`.
macOS keys the Screen Recording grant to that requirement, so it survives rebuilds (check: `codesign -d -r-
~/Applications/ProminenceOverlay.app`). Deleting that keychain means one more grant. Release builds are
ad-hoc signed (`SIGN_ID=-`), so after updating from a release macOS asks for Screen Recording again.
Setup: on first launch, or whenever Screen Recording is missing, a setup panel (same glass) with three rows, each a
status disc, a name and one short line: Screen Recording (Grant, then Open Settings + Relaunch), Start at login (a
switch that enables/disables the LaunchAgent) and Shortcuts, then Done. Right-click the icon → Setup reopens it. Hotkeys use Carbon
`RegisterEventHotKey`, so no Accessibility grant is needed.
Tests: `ProminenceOverlay --selftest "<question>" --rect x,y,w,h` (capture + real round trip, prints the replies),
`--capture-only --save f.png`, `--uitest <state> [--light|--dark]` (one UI state over a fixed backdrop for
screenshots, no bot traffic; states: icon, hover, press, drag, hover-slow, press-slow (1/20 speed), working, unread, expanded, thumb, reply, working-reply, note, setup, setup-new, setup-pending, anim,
selector, selector-hint, morph, morph2, backdrop (no overlay, to diff shadows against), clickthrough (prints
which windows take the mouse on glass vs. padding); prints the rect to `screencapture -R`).

Look: one visual system, tokens in `Sources/Theme.swift`. Everything floating is the same `GlassView` (behind-window
vibrancy, a glass edge (light: a faint dark hairline just outside and a low-alpha white highlight on the edge,
brighter at the top; dark: a white hairline and a dim inner rim), the shared two-part shadow in 44pt of
transparent window padding so it fades out fully; the padding is click-through). The icon is a 48pt glass orb with the
avatar seated in a thin accent ring; the input row is that orb stretched into a 48pt capsule (radius 24, send disc
concentric with its round end), and the chat panel morphs out from under the orb and back into it. One accent,
sampled from the avatar at load (`Accent`: dominant saturated hue, toned per light/dark): ring, working glow and
status dot (pulsing = working, still = unread), send, chip hovers, user bubbles, links, caret, typing dots and the
region selection.
