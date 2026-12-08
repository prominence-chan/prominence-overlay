"""End-to-end test of an installed desktop overlay, the same on macOS, Windows and Linux (what CI runs):

  python tests/e2e.py [--bot <prominence-chan checkout>] --out shots -- <command that starts the overlay>

1. starts the stand-in bot (prominence-chan's `overlay_bridge.py mock`: the real endpoint code, a canned backend)
   and writes its endpoint file where the overlay looks. --bot (or $PROMINENCE_CHAN_DIR) is a prominence-chan
   checkout; default ./prominence-chan, then ../prominence-chan;
2. shows a known pattern (red / green / blue / yellow quarters) in a plain window on the left of the screen;
3. puts the orb on the right edge, a bit below the middle (as if dragged there: at the default top-right spot the
   panel grows downward, so its input row wouldn't stay level with the orb), starts the overlay and finds the orb
   on screen (the mock's avatar is a magenta disc);
4. clicks the orb, types a question, presses Enter, waits until the bridge has the text and the reply was picked
   up, checks the panel changed on screen and that the question went out with Discord off (the default);
5. types /region, drags a rectangle across the middle of the pattern, asks about it, and checks the bridge got
   the text plus a PNG whose four quarters are red, green, blue and yellow;
6. saves a screenshot after every step (1-orb.png ... 7-region-reply.png) and a summary in result.json.

Needs: pip install pyautogui pillow mss (mss isn't used on macOS: screencapture is). Exit 0 = passed.
"""
import json, os, shutil, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
PATTERN = {"x": 60, "y": 90, "size": 320}  # screen points, top-left origin
COLORS = ["#e53935", "#43a047", "#1e88e5", "#fdd835"]  # = overlay_bridge.COLORS red, green, blue, yellow


def pattern_window(x, y, size):
    """The known pattern: a borderless window with four colored quarters, above everything but the overlay."""
    import tkinter as tk
    root = tk.Tk()
    root.title("e2e pattern")
    if sys.platform.startswith("linux"):
        # a desktop-type window: undecorated and in the bottom layer, so the window manager keeps the overlay's
        # selector above it (an override-redirect window would stay on top of it and take the drag)
        root.attributes("-type", "desktop")
    else:
        root.overrideredirect(True)
        root.attributes("-topmost", True)
    root.geometry(f"{size}x{size}+{x}+{y}")
    c = tk.Canvas(root, width=size, height=size, highlightthickness=0, bd=0)
    c.pack()
    h = size // 2
    for i, col in enumerate(COLORS):
        cx, cy = (i % 2) * h, (i // 2) * h
        c.create_rectangle(cx, cy, cx + h, cy + h, fill=col, outline=col)
    root.after(600000, root.destroy)
    root.mainloop()


class Run:
    def __init__(self, out, cmd):
        self.out, self.cmd = out, cmd
        self.log = os.path.join(out, "sent.jsonl")
        self.tmp = tempfile.mkdtemp(prefix="overlay-e2e-")
        self.procs, self.steps, self.n = [], [], 0
        os.makedirs(out, exist_ok=True)
        if os.path.exists(self.log):
            os.remove(self.log)
        import pyautogui
        pyautogui.FAILSAFE = False
        pyautogui.PAUSE = 0.05
        self.gui = pyautogui

    # --- plumbing ---
    def step(self, name, ok=True, **info):
        self.steps.append({"step": name, "ok": bool(ok), **info})
        print(("ok   " if ok else "FAIL ") + name + (" " + json.dumps(info) if info else ""), flush=True)
        return ok

    def spawn(self, cmd, name, env=None):
        f = open(os.path.join(self.out, name + ".log"), "w")
        p = subprocess.Popen(cmd, stdout=f, stderr=subprocess.STDOUT, env=env)
        self.procs.append(p)
        return p

    def grab(self):
        """Full-screen screenshot as a PIL image, in pixels."""
        from PIL import Image
        if sys.platform == "darwin":
            path = os.path.join(self.tmp, "grab.png")  # (screencapture won't write a dot-file)
            subprocess.run(["screencapture", "-x", "-C", path], check=True)
            im = Image.open(path)
            im.load()
            return im.convert("RGB")
        import mss
        with mss.mss() as s:
            g = s.grab(s.monitors[1])
            return Image.frombytes("RGB", g.size, g.bgra, "raw", "BGRX")

    def shot(self, name):
        self.n += 1
        im = self.grab()
        im.save(os.path.join(self.out, f"{self.n}-{name}.png"))
        return im

    def scale(self, im):
        return im.width / self.gui.size()[0]

    def sent(self):
        try:
            return [json.loads(line) for line in open(self.log) if line.strip()]
        except OSError:
            return []

    def wait_sent(self, text, timeout=40):
        """Wait until the bridge got `text` and the overlay picked up the reply; returns the send entry or None."""
        end = time.time() + timeout
        while time.time() < end:
            rows = self.sent()
            got = next((r for r in rows if r.get("text") == text), None)
            if got and any(r.get("delivered") and r.get("id") == got["id"] for r in rows):
                return got
            time.sleep(0.5)
        return next((r for r in self.sent() if r.get("text") == text), None)

    @staticmethod
    def magenta(im):
        """Center (pixels) and pixel count of the magenta avatar on screen, or None."""
        small = im.resize((im.width // 2, im.height // 2))
        px = small.load()
        xs, ys = [], []
        for y in range(small.height):
            for x in range(small.width):
                r, g, b = px[x, y]
                if r > 190 and b > 190 and g < 90:
                    xs.append(x)
                    ys.append(y)
        if len(xs) < 40:
            return None
        xs.sort()
        ys.sort()
        return (xs[len(xs) // 2] * 2, ys[len(ys) // 2] * 2), len(xs) * 4

    @staticmethod
    def changed(a, b, box):
        """Share of pixels in `box` (pixels) that differ noticeably between two screenshots."""
        from PIL import ImageChops
        box = (max(0, box[0]), max(0, box[1]), min(a.width, box[2]), min(a.height, box[3]))
        if box[2] <= box[0] or box[3] <= box[1]:
            return 0.0
        d = ImageChops.difference(a.crop(box), b.crop(box)).convert("L").point(lambda v: 255 if v > 24 else 0)
        return sum(1 for v in d.getdata() if v) / (d.width * d.height)

    def place_orb(self):
        """Save an orb position the way a drag would: its circle's center 160pt in from the right edge and 55% of the
        way down the main screen (macOS: the app's defaults, in points; Windows/Linux: config.json, in pixels)."""
        w, h = self.gui.size()
        cx, cy = w - 160, int(h * 0.55)
        if sys.platform == "darwin":
            pad, orb = 44, 48  # AvatarView.pad (= Theme.shadowMargin), Config.iconSize
            for key, val in (("iconX", cx - orb / 2 - pad), ("iconY", h - cy - orb / 2 - pad), ("iconPad", pad)):
                subprocess.run(["defaults", "write", "com.prominence.overlay", key, "-float", str(val)], check=True)
            return cx, cy
        k = self.scale(self.grab())
        if sys.platform == "win32":
            base = os.environ.get("APPDATA") or os.path.expanduser("~\\AppData\\Roaming")
        else:
            base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
        path = os.path.join(base, "chat.prominence.overlay", "config.json")
        try:
            cfg = json.load(open(path))
        except (OSError, ValueError):
            cfg = {}
        cfg["orb"] = [round((cx - 36) * k), round((cy - 36) * k)]  # the 72px orb window around the 48px circle
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            json.dump(cfg, f)
        return cx, cy

    def type_line(self, text):
        self.gui.write(text, interval=0.03)
        time.sleep(0.3)
        self.gui.press("enter")

    # --- the test ---
    def run(self):
        g = self.gui
        mock = [sys.executable, os.path.join(self.bot, "overlay_bridge.py"), "mock", "--log", self.log,
                "--save", os.path.join(self.out, "received"), "--delay", "2"]
        self.spawn(mock, "mock-bot")
        self.spawn([sys.executable, os.path.abspath(__file__), "pattern", str(PATTERN["x"]), str(PATTERN["y"]),
                    str(PATTERN["size"])], "pattern")
        time.sleep(3)
        self.step("orb placed", at=self.place_orb())
        env = dict(os.environ, PROMINENCE_OVERLAY_SHOW_IN_CAPTURES="1")
        app = self.spawn(self.cmd, "overlay", env=env)
        self.step("screen", size=list(g.size()))

        # 1. the orb
        found, end = None, time.time() + 120
        while time.time() < end and not found:
            time.sleep(2)
            if app.poll() is not None:
                return self.step("overlay running", False, exit=app.returncode)
            found = self.magenta(self.grab())
        im = self.shot("orb")
        if not self.step("orb on screen", found, at=found and found[0]):
            return False
        k = self.scale(im)
        ox, oy = found[0][0] / k, found[0][1] / k

        # 2. open the panel
        g.moveTo(ox, oy, duration=0.3)
        time.sleep(0.5)
        g.click()
        time.sleep(2.5)
        opened = self.shot("panel")
        delta = self.changed(im, opened, (0, 0, im.width, im.height))
        self.step("panel opened", delta > 0.003, changed=round(delta, 4))
        area = (int((ox - 480) * k), int((oy - 520) * k), int((ox + 60) * k), int((oy + 60) * k))
        time.sleep(1)
        self.reopen_if_collapsed(im, area, ox, oy, "after opening")
        self.focus_input(ox, oy)

        # 3. a question
        q1 = "hello from the e2e test"
        before = self.grab()
        self.type_line(q1)
        got = self.wait_sent(q1, timeout=20)
        if not got:  # the keystrokes went nowhere (the panel folded up as they were typed): once more
            self.step("question not sent, retrying", True)
            self.reopen_if_collapsed(im, area, ox, oy, "before the retry")
            self.focus_input(ox, oy)
            self.gui.hotkey("command" if sys.platform == "darwin" else "ctrl", "a")
            before = self.grab()
            self.type_line(q1)
            got = self.wait_sent(q1)
        time.sleep(3)
        after = self.shot("reply")
        self.step("bridge got the question", got and not got["images"], entry=got)
        if got and "discord" in got:  # (a bridge from before the Discord switch doesn't log it)
            self.step("sent with discord off", got["discord"] is False)
        self.step("reply picked up", got and any(r.get("delivered") and r.get("id") == got["id"] for r in self.sent()))
        delta = self.changed(before, after, area)
        self.step("reply rendered", delta > 0.01, changed=round(delta, 4))

        # 4. region capture of the pattern
        self.type_line("/region")
        time.sleep(3)
        self.shot("selector")
        s, x0, y0 = PATTERN["size"], PATTERN["x"], PATTERN["y"]
        a, b = (x0 + s * 0.2, y0 + s * 0.2), (x0 + s * 0.8, y0 + s * 0.8)
        g.moveTo(*a, duration=0.3)
        time.sleep(0.3)
        g.mouseDown()
        g.moveTo((a[0] + b[0]) / 2, (a[1] + b[1]) / 2, duration=0.4)
        g.moveTo(*b, duration=0.4)
        time.sleep(0.3)
        g.mouseUp()
        time.sleep(2.5)
        self.shot("attached")
        self.reopen_if_collapsed(im, area, ox, oy, "after the selector")
        self.focus_input(ox, oy)
        q2 = "what is in this region"
        self.type_line(q2)
        got = self.wait_sent(q2)
        time.sleep(3)
        self.shot("region-reply")
        self.step("bridge got the region question", got and got["text"] == q2, entry=got)
        img_ok = bool(got and len(got["images"]) == 1)
        self.step("bridge got one image", img_ok, images=got and got["images"])
        if img_ok:
            w, h = (int(v) for v in got["images"][0].split("x"))
            want = s * 0.6 * k
            self.step("image size matches the drag", abs(w - want) < want * 0.15 and abs(h - want) < want * 0.15,
                      got=[w, h], want=round(want))
            self.step("image shows the pattern", got["quarters"] == [["red", "green", "blue", "yellow"]],
                      quarters=got["quarters"])
        return all(st["ok"] for st in self.steps)

    def reopen_if_collapsed(self, closed, area, ox, oy, when):
        """The panel can lose the keyboard and fold back into the orb (on CI a system prompt can take it), right after
        it opened or after the region selector closes. Any attachment stays, so a click on the orb brings it all
        back."""
        delta = self.changed(closed, self.grab(), area)
        if delta < 0.003:
            self.step(f"panel collapsed {when}, reopening", True, changed=round(delta, 4))
            self.point_and_click(ox, oy)
            time.sleep(2.5)

    def point_and_click(self, x, y):
        """Glide there, wait, then click. The macOS panels let clicks through their transparent padding and only
        start taking the mouse once they've seen the pointer move over their glass; an instant jump-and-click can
        get there first and land on whatever is underneath."""
        self.gui.moveTo(x, y, duration=0.3)
        time.sleep(0.4)
        self.gui.click()

    def focus_input(self, ox, oy):
        """Click the text field so it surely has the keyboard: the input row is level with the orb, its text starts
        about 300pt left of the orb's center on every OS, and its chips sit at the right end."""
        self.point_and_click(ox - 250, oy)
        time.sleep(0.6)

    def close(self):
        for p in reversed(self.procs):
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(5)
                except subprocess.TimeoutExpired:
                    p.kill()
        with open(os.path.join(self.out, "result.json"), "w") as f:
            json.dump({"passed": all(st["ok"] for st in self.steps) and bool(self.steps), "steps": self.steps,
                       "sent": self.sent()}, f, indent=1)
        shutil.rmtree(self.tmp, ignore_errors=True)


def find_bot(given=None):
    """The prominence-chan checkout whose overlay_bridge.py serves the stand-in endpoint."""
    for d in [given, os.environ.get("PROMINENCE_CHAN_DIR"), os.path.join(ROOT, "prominence-chan"),
              os.path.join(os.path.dirname(ROOT), "prominence-chan")]:
        if d and os.path.isfile(os.path.join(d, "overlay_bridge.py")):
            return os.path.abspath(d)
    return None


def main(argv):
    if argv and argv[0] == "pattern":
        return pattern_window(*(int(v) for v in argv[1:4])) or 0
    if "--" not in argv or "--out" not in argv:
        print(__doc__.strip())
        return 2
    out = argv[argv.index("--out") + 1]
    cmd = argv[argv.index("--") + 1:]
    bot = find_bot(argv[argv.index("--bot") + 1] if "--bot" in argv[:argv.index("--")] else None)
    if not bot:
        print("no prominence-chan checkout with overlay_bridge.py found: pass --bot <dir>")
        return 2
    r = Run(os.path.abspath(out), cmd)
    r.bot = bot
    try:
        ok = r.run()
    except Exception as e:
        import traceback
        traceback.print_exc()
        r.step("no crash", False, error=repr(e))
        ok = False
    finally:
        r.close()
    print("E2E PASSED" if ok else "E2E FAILED", flush=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
