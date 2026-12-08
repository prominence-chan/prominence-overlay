"""Release notes: which file is which. Usage: notes.py <version> <prominence-chan commit> > notes.md"""
import os, re, sys

V = sys.argv[1].lstrip("v")
BOT = sys.argv[2] if len(sys.argv) > 2 else "main"


def changes(version):
    """This version's section of CHANGELOG.md (without its heading), or ""."""
    try:
        text = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "CHANGELOG.md")).read()
    except OSError:
        return ""
    m = re.search(rf"^## {re.escape(version)}\s*\n(.*?)(?=^## |\Z)", text, re.S | re.M)
    return m.group(1).strip() if m else ""


NEW = changes(V)
print(f"""prominence overlay {V}: a floating avatar + chat box above every app that talks to your own prominence-chan's
owner conversation, region screenshots included. **The overlay needs [prominence-chan](https://github.com/prominence-chan/prominence-chan)**:
it is a window onto the bot running on the same computer, so the default downloads bring both.
{"" if not NEW else chr(10) + "### What's new" + chr(10) + chr(10) + NEW + chr(10)}
### Overlay + prominence-chan (start here)

| OS | file | install |
| --- | --- | --- |
| macOS 14+ (Apple silicon and Intel) | `prominence-overlay-with-bot-{V}-macos.zip` | unzip, run `./install.sh` (or open `install.command`) |
| Windows 10/11 x64 | `prominence-overlay-with-bot-{V}-windows.zip` | unzip, double-click `install.cmd` |
| Linux x86_64 | `prominence-overlay-with-bot-{V}-linux.tar.gz` | extract, run `./install.sh` |

Each installs the bot (prominence-chan at [`{BOT[:12]}`](https://github.com/prominence-chan/prominence-chan/commit/{BOT})) to
`~/prominence-chan` and the overlay, then points you at the bot's `SETUP.md` (Discord application, `config.json`,
Claude Code). On Windows the bot runs in WSL2 (or on another computer, paired over Tailscale); see the README.

### Overlay only (you already run prominence-chan)

| OS | file |
| --- | --- |
| macOS | `ProminenceOverlay-{V}-macos.zip` (ad-hoc signed: after unzipping, `xattr -dr com.apple.quarantine ProminenceOverlay.app`) |
| Windows | `Prominence.Overlay_{V}_x64-setup.exe` (per-user, no admin) or `Prominence.Overlay_{V}_x64_en-US.msi` |
| Linux | `Prominence.Overlay_{V}_amd64.deb` or `Prominence.Overlay_{V}_amd64.AppImage` |

It connects to the bot on the same computer through the endpoint file the bot's `overlay_bridge.py` writes
(`~/Library/Application Support/prominence/`, `%APPDATA%\\prominence\\`, `~/.config/prominence/`), so the bot needs
`overlay_bridge.py`: update it first (`python3 upstream.py`).

Every artifact here was built by CI, installed on a fresh macOS, Windows and Linux runner, and driven end to end
(open the chat, ask, capture a region, get the reply) before this release was made.""")
