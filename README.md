# prominence overlay

[prominence-chan](https://github.com/prominence-chan/prominence-chan) as a small round avatar floating above every
app on your computer. Click it (or Ctrl+Option+Space on macOS, Ctrl+Alt+Space elsewhere) for a chat box beside it
that talks to the same owner conversation as the Discord DM: same session, same tools. By default the chat stays in
the overlay; flip the Discord switch in its setup panel to also mirror it into your DM. `/region` (or the region chip) attaches a screenshot of a rectangle you drag; `/screen`, `/clip` and `/app`
attach the whole screen, the clipboard image, or the front app and its window title.

![the chat box on macOS, Windows 11 and GNOME, light and dark](app/docs/screenshots/compare-reply.png)

![region selection](app/docs/screenshots/compare-selector.png)

> [!IMPORTANT]
> **prominence-chan is a required dependency.** The overlay is only a window onto
> [prominence-chan](https://github.com/prominence-chan/prominence-chan) running on the same computer (or, in remote
> mode, on another one); it does nothing on its own. The default downloads below install both.

## Download

From the [latest release](https://github.com/prominence-chan/prominence-overlay/releases/latest):

| | overlay + prominence-chan (start here) | overlay only (you already run prominence-chan) |
| --- | --- | --- |
| macOS 14+ (universal) | `prominence-overlay-with-bot-<version>-macos.zip` | `ProminenceOverlay-<version>-macos.zip` |
| Windows 10/11 x64 | `prominence-overlay-with-bot-<version>-windows.zip` | `Prominence.Overlay_<version>_x64-setup.exe` or `.msi` |
| Linux x86_64 | `prominence-overlay-with-bot-<version>-linux.tar.gz` | `Prominence.Overlay_<version>_amd64.deb` or `.AppImage` |

- **overlay + prominence-chan**: unpack and run `install.sh` (macOS: or `install.command`; Windows: `install.cmd`).
  It copies the bot (prominence-chan, fetched from its repo when the release was built) to `~/prominence-chan`
  (`PROMINENCE_DIR` picks another folder; an existing copy is left alone) and installs the overlay. Then set the
  bot up with its [SETUP.md](https://github.com/prominence-chan/prominence-chan/blob/main/SETUP.md) and start it;
  the overlay connects by itself.
- **overlay only**: the bot needs `overlay_bridge.py`; update it first (`python3 upstream.py`).

macOS builds are ad-hoc signed and not notarized: the installer clears the download quarantine; by hand,
`xattr -dr com.apple.quarantine ProminenceOverlay.app`. Region screenshots need Screen Recording; the app's setup
panel walks through it.

| | source | built as |
| --- | --- | --- |
| macOS 14+ | [`macos`](macos) (Swift, AppKit) | `ProminenceOverlay.app`, universal |
| Windows 10/11 | [`app`](app) (Tauri 2) | `-setup.exe` (per-user) and `.msi` |
| Linux x86_64 | [`app`](app) (Tauri 2) | `.deb` and `.AppImage` |

## How it connects

- prominence-chan's `bot.py` starts `overlay_bridge.py` at boot (config `"overlay"`, default `true`): an HTTP
  endpoint on `127.0.0.1:47823` (or a free port if that's taken).
- It writes `{"port", "token"}` (mode 0600) to the per-user config dir, where the overlay looks:
  - macOS: `~/Library/Application Support/prominence/overlay_endpoint.json`
  - Linux: `$XDG_CONFIG_HOME/prominence/overlay_endpoint.json` (usually `~/.config/prominence/`)
  - Windows: `%APPDATA%\prominence\overlay_endpoint.json`

  `PROMINENCE_OVERLAY_ENDPOINT=<path>` overrides it on both sides. The token survives bot restarts, and the overlay
  re-reads the file on every request, so neither side ever needs restarting for the other.
- Every request carries the token; the bridge also refuses requests with an `Origin` header or a non-loopback
  `Host`, so a web page can't talk to it.

A question from the overlay goes in exactly like a DM from the owner (queued, steered into the running task, or
handed to a parallel agent; or the answer to a waiting `dm.py ask`). What happens to the answer depends on the
**Discord switch** in the overlay's setup panel (right-click the avatar → Setup…), sent with every question:

- **off** (the default): nothing is posted to Discord. The bot's reply, and whatever it sends with
  `dm.py say/ask/file` (images and files too), go to the overlay only, which gets media through the bridge's
  token-protected `GET /media?k=`. The exchange is still part of the owner conversation, so later turns in Discord
  remember it.
- **on**: the question is mirrored into the DM with its images (`-# <owner_name> via overlay`), and the overlay shows
  the bot's DM messages that follow it.

A bot from before the switch ignores it and always answers in the DM.

On first run the avatar sits in the top-right corner of the main screen, and after setup a one-time "hey! i live
here" callout points at it. Drag it anywhere; it remembers.

The bot itself runs on macOS or Linux. On Windows, run it in WSL2: the bridge notices WSL and also writes the
endpoint file to the Windows `%APPDATA%`, and WSL2 forwards localhost, so the Windows overlay finds it. Or run the bot
on another computer and use remote mode.

### Remote mode (optional, off by default)

An overlay on *another* computer, over Tailscale: set `"overlay_remote": true` in the bot's `config.json` and restart
it. It then also listens on its Tailscale IPv4 only, accepts only nodes owned by the same Tailscale user, and wants a
per-device token: run `python3 overlay_pair.py new` on the bot's computer and type `/pair prom://…` (the link it
prints) in the Windows/Linux overlay's chat box. `overlay_pair.py list` / `revoke <id>` manage devices; see the bot's
`overlay_remote.py` for the security model.

## Build and test

- macOS: `macos/build.sh` (Xcode command line tools). Windows/Linux: `app` with the Tauri CLI, or `app/build.sh`
  (Docker). Details in each folder's README.
- `python3 overlay_bridge.py mock [--log sent.jsonl]` in a prominence-chan checkout serves the real endpoint with a
  stand-in backend (no Discord, no bot) that answers with what it got, including the colors in each quarter of any
  image.
- What changed between versions: [CHANGELOG.md](CHANGELOG.md).
- `tests/e2e.py --bot <prominence-chan checkout>` drives an installed overlay end to end with real mouse and keyboard
  input: opens the chat, asks, captures a region over a known color pattern, checks the bridge got the text and the
  right image and that the reply came back, and saves a screenshot after each step.
- `package/bundle.py` packs the default download (the overlay + a prominence-chan checkout + an installer).
- CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) fetches prominence-chan, builds every artifact on
  macOS, Windows and Ubuntu runners, installs each from its bundle, runs `e2e.py` against it and uploads the
  screenshots (`e2e-<os>`). A `v<version>` tag matching `app/src-tauri/tauri.conf.json` also publishes the release.

## License

MIT, see [LICENSE](LICENSE).
