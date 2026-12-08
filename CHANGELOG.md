# Changelog

## 1.0.0

- **Discord switch** in the setup panel (right-click the avatar → Setup…), on every OS, **off by default**. Off: the
  chat stays in the overlay. Nothing is posted in your Discord DM: the bot's reply and anything it sends with
  `dm.py say/ask/file`, images and files included, show up in the overlay only. The exchange still joins the owner
  conversation, so later Discord turns remember it. On: questions are mirrored into the DM and replies show in both
  places, as in 0.1.0. The app sends the switch with every question (`"discord"` in `POST /send`). Images and files
  from an overlay-only turn come from the bridge's token-protected `GET /media?k=`. The mac app caches them; on
  Windows/Linux images show inline and files are saved to Downloads when clicked. This needs a prominence-chan whose
  `overlay_bridge.py` knows the switch. An older bot ignores it and keeps answering in the DM.
- **First-run intro**: after the first setup's Done, a one-time "hey! i live here" callout points at the avatar from
  whichever side has room: glass on macOS, a TeachingTip on Windows, a popover on GNOME. It fades after 9s or on a
  click (clicking the avatar still opens the chat).
- **Top-right by default**: the avatar starts in the top-right corner of the main screen, 16pt/px in from the menu
  bar or work area and the edge, until you drag it. On Windows/Linux the old bottom-right default used to be saved
  as if it had been dragged there, so it now counts as not dragged and moves to the new corner. Positions you
  actually dragged to stay where they are.
- macOS: `--selftest … --discord on|off`, and `--uitest intro`, `intro-left` and `transcript` states
  (`PROM_UITEST_HOLD`, `PROM_UITEST_DESKTOP`).
- The e2e test also checks that questions go out with Discord off.

## 0.1.0

First release: the macOS app (Swift) and the Windows/Linux app (Tauri 2), region/screen/clipboard/app-title
attachments, the bot-side bridge with its stand-in (`overlay_bridge.py mock`), optional remote mode over Tailscale,
and CI that builds, installs and drives every artifact end to end before releasing.
