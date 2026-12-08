"""Pack the default release download: the overlay together with prominence-chan (the bot it needs), plus an
installer.

  python package/bundle.py <macos|windows|linux> <version> <overlay file or .app> [...] --bot <dir> --out dist

--bot is a git checkout of prominence-chan (CI fetches it from github.com/prominence-chan/prominence-chan at build
time); the bot part is its tracked files at HEAD without .github/ (git archive), so the bundle has exactly what a
clone has. Layout of the archive (a .zip on macOS and Windows, a .tar.gz on Linux):

  prominence-overlay-with-bot-<version>-<os>/
    README.txt            what's inside and what to do next
    install.sh | install.ps1 + install.cmd
    prominence-chan/      the bot
    overlay/              the overlay (ProminenceOverlay.app, the -setup.exe, or the .AppImage)
"""
import io, os, shutil, subprocess, sys, tarfile, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
NAME = "prominence-overlay-with-bot-{version}-{os}"

README = """prominence overlay {version} + prominence-chan ({os})

This folder installs both:
  - prominence-chan (commit {bot_commit}), the Discord bot. The overlay needs it: the overlay is only a window
    onto the bot's owner conversation, and talks to the bot running on the same computer.
  - the desktop overlay: a floating avatar + chat box above every app, with region screenshots.

Install: {how}

That copies the bot to ~/prominence-chan (PROMINENCE_DIR=<folder> picks another place; an existing copy is left
alone) and installs the overlay. Then set the bot up: follow prominence-chan/SETUP.md (a Discord application, a
config.json, Claude Code), start it, and the overlay connects by itself.

{extra}Already running prominence-chan? Download the overlay-only file for your OS from the same release instead.
Docs: https://github.com/prominence-chan/prominence-overlay and https://github.com/prominence-chan/prominence-chan
"""
HOW = {
    "macos": "open Terminal in this folder and run ./install.sh (or right-click install.command > Open).",
    "linux": "run ./install.sh in this folder.",
    "windows": "double-click install.cmd (or run install.ps1 in PowerShell).",
}
EXTRA = {
    "macos": "The app is ad-hoc signed, not notarized: install.sh clears the download quarantine so it opens.\n"
             "On first launch it asks for Screen Recording (for region screenshots).\n\n",
    "linux": "",
    "windows": "The bot itself runs on macOS or Linux, which on Windows means WSL2: install the bot inside WSL\n"
               "(see SETUP.md); it also writes its endpoint file to Windows so this overlay finds it. Or run the\n"
               "bot on another computer and pair the overlay with it over Tailscale (remote mode, in the\n"
               "overlay's README).\n\n",
}


def bot_files(bot):
    """(path, bytes, mode) for every tracked file at HEAD of the prominence-chan checkout, outside .github/."""
    if not os.path.isfile(os.path.join(bot, "overlay_bridge.py")):
        sys.exit(f"{bot} isn't a prominence-chan checkout with overlay_bridge.py")
    raw = subprocess.run(["git", "archive", "--format=tar", "HEAD"], cwd=bot, check=True, capture_output=True).stdout
    with tarfile.open(fileobj=io.BytesIO(raw)) as t:
        for m in t.getmembers():
            if m.isfile() and not m.name.startswith(".github/"):
                yield m.name, t.extractfile(m).read(), m.mode


def main(argv):
    opts = {k: argv[argv.index(k) + 1] for k in ("--out", "--bot") if k in argv}
    args = [a for i, a in enumerate(argv) if a not in opts and (i == 0 or argv[i - 1] not in opts)]
    out, bot = opts.get("--out", "dist"), opts.get("--bot")
    if not bot:
        sys.exit("--bot <prominence-chan checkout> is required")
    osname, version, overlay = args[0], args[1].lstrip("v"), args[2:]
    name = NAME.format(version=version, os=osname)
    commit = subprocess.run(["git", "rev-parse", "--short=12", "HEAD"], cwd=bot, check=True, capture_output=True,
                            text=True).stdout.strip()
    stage = os.path.join(out, ".stage", name)
    shutil.rmtree(os.path.dirname(stage), ignore_errors=True)
    os.makedirs(os.path.join(stage, "overlay"))
    for path, data, mode in bot_files(bot):
        dst = os.path.join(stage, "prominence-chan", path)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        with open(dst, "wb") as f:
            f.write(data)
        os.chmod(dst, mode & 0o777 or 0o644)
    for src in overlay:
        dst = os.path.join(stage, "overlay", os.path.basename(src.rstrip("/")))
        if os.path.isdir(src):
            # ditto keeps the .app's signature intact
            subprocess.run(["ditto", src, dst], check=True) if sys.platform == "darwin" else shutil.copytree(src, dst)
        else:
            shutil.copy2(src, dst)
    if osname == "windows":
        shutil.copy2(os.path.join(HERE, "install.ps1"), stage)
        with open(os.path.join(stage, "install.cmd"), "w", newline="\r\n") as f:
            f.write('@echo off\npowershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*\npause\n')
    else:
        shutil.copy2(os.path.join(HERE, "install.sh"), stage)
        os.chmod(os.path.join(stage, "install.sh"), 0o755)
        if osname == "macos":
            with open(os.path.join(stage, "install.command"), "w") as f:
                f.write('#!/bin/bash\ncd "$(dirname "$0")" && ./install.sh\n')
            os.chmod(os.path.join(stage, "install.command"), 0o755)
    with open(os.path.join(stage, "README.txt"), "w", newline="\r\n" if osname == "windows" else "\n") as f:
        f.write(README.format(version=version, os=osname, how=HOW[osname], extra=EXTRA[osname],
                              bot_commit=commit))
    os.makedirs(out, exist_ok=True)
    if osname == "linux":
        dst = os.path.join(out, name + ".tar.gz")
        with tarfile.open(dst, "w:gz") as t:
            t.add(stage, arcname=name)
    elif sys.platform == "darwin":
        dst = os.path.join(out, name + ".zip")
        subprocess.run(["ditto", "-c", "-k", "--keepParent", stage, dst], check=True)
    else:
        dst = os.path.join(out, name + ".zip")
        with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as z:
            for d, _, files in os.walk(stage):
                for fn in files:
                    p = os.path.join(d, fn)
                    z.write(p, os.path.join(name, os.path.relpath(p, stage)))
    shutil.rmtree(os.path.dirname(stage), ignore_errors=True)
    print(dst)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
