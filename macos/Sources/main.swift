import AppKit
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate {
    let client = BotClient()
    var icon: IconController!
    var chat: ChatController!

    func applicationDidFinishLaunching(_ n: Notification) {
        icon = IconController()
        chat = ChatController(client: client, icon: icon)
        icon.onClick = { [unowned self] in chat.toggle() }
        icon.onMenu = { [unowned self] e, v in showMenu(e, v) }
        // after the first setup's Done: point out where the icon lives, once
        SetupController.shared.onDone = { [unowned self] in
            if IntroCallout.seen || chat.isOpen { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { IntroCallout.shared.show(near: self.icon) }
        }
        Avatar.load { [weak self] in self?.icon.setImage($0); SetupController.shared.image = $0 }
        HotKeys.register(id: 1, keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)) { [unowned self] in
            if chat.isOpen && chat.panel.isKeyWindow { chat.collapse(force: true) } else { chat.open(key: true) }
        }
        HotKeys.register(id: 2, keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | optionKey)) { [unowned self] in
            chat.runTool(ToolBox.named("/region")!)
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               app.processIdentifier != getpid() { ToolBox.lastOtherApp = app }
        }
        NotificationCenter.default.addObserver(forName: .iconMoved, object: nil, queue: .main) { [unowned self] _ in
            if chat.isOpen { chat.reposition() }
        }
        log("up; screen recording \(Capture.hasPermission ? "granted" : "not granted")"
            + (LoginItem.isLaunchdJob ? " (launchd)" : ""))
        if SetupController.needed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { SetupController.shared.show() }
        }
    }

    private func showMenu(_ e: NSEvent, _ v: NSView) {
        let m = NSMenu()
        func add(_ title: String, _ symbol: String, key: String = "", mods: NSEvent.ModifierFlags = [],
                 _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            let a = MenuAction(action)
            item.target = a
            item.representedObject = a
            m.addItem(item)
        }
        add("Ask…", "text.bubble", key: " ", mods: [.control, .option]) { [unowned self] in chat.open(key: true) }
        add("Region Screenshot", "viewfinder", key: "r", mods: [.control, .option]) { [unowned self] in
            chat.runTool(ToolBox.named("/region")!)
        }
        m.addItem(.separator())
        add("Clear Chat", "trash") { [unowned self] in chat.clear() }
        add(Permissions.allGranted ? "Setup…" : "Setup: Allow Screen Recording…",
            Permissions.allGranted ? "checkmark.shield" : "exclamationmark.shield") { SetupController.shared.show() }
        m.addItem(.separator())
        add("Relaunch", "arrow.clockwise") { relaunch() }
        add("Quit", "power") { NSApp.terminate(nil) }
        NSMenu.popUpContextMenu(m, with: e, for: v)
    }
}

final class MenuAction: NSObject {
    let action: () -> Void
    init(_ a: @escaping () -> Void) { action = a }
    @objc func fire() { action() }
}

/// Quit and come back: through launchd when the LaunchAgent is loaded (so KeepAlive keeps covering the new copy),
/// else with `open`.
func relaunch() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", "sleep 1; /bin/launchctl kickstart \"gui/$(id -u)/$1\" 2>/dev/null || /usr/bin/open \"$0\"",
                   Bundle.main.bundlePath, LoginItem.label]
    try? p.run()
    NSApp.terminate(nil)
}

/// `ProminenceOverlay --selftest "<question>" [--rect x,y,w,h] [--save file.png] [--discord on|off]`: capture a region of the main
/// screen with the same ScreenCaptureKit path the selector uses, send it through the same client, print the replies.
func selfTest(_ args: [String]) {
    func val(_ k: String) -> String? { args.firstIndex(of: k).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
    let question = val("--selftest") ?? "what's in this picture?"
    let screen = NSScreen.main!
    var rect: CGRect? = nil
    if let r = val("--rect")?.split(separator: ",").compactMap({ Double($0) }), r.count == 4 {
        rect = CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
    }
    print("screen recording permission:", Capture.hasPermission)
    Task {
        do {
            let cg = try await Capture.capture(screen: screen, rect: rect)
            guard let png = Capture.png(cg) else { throw BotError(message: "png encode failed") }
            print("captured \(cg.width)x\(cg.height), \(png.count) bytes")
            if let path = val("--save") { try png.write(to: URL(fileURLWithPath: path)) }
            if args.contains("--capture-only") { exit(0) }
            let discord = val("--discord").map { $0 == "on" || $0 == "true" || $0 == "1" }
            print("discord:", discord ?? Config.discord)
            try await BotClient().ask(text: question, images: [png], discord: discord, onWorking: { w in
                if let w { print("working:", w.isEmpty ? "…" : w) }
            }, onMessage: { m in
                print("BOT:", m.text, m.images.isEmpty ? "" : "\(m.images)", m.files.isEmpty ? "" : "\(m.files.map(\.url))")
            })
            print("done")
            exit(0)
        } catch {
            print("selftest failed:", error.localizedDescription)
            exit(1)
        }
    }
}

/// `--uitest <state> [--dark|--light]`: a second copy staged in one state over a fixed backdrop, for screenshots
/// (no bot traffic). States: icon, hover, working, expanded, thumb, reply, selector, intro, …. Prints `RECT x y w h` (top-left
/// screen points) to capture, and exits after 5s.
final class UITestDelegate: NSObject, NSApplicationDelegate {
    var icon: IconController!
    var chat: ChatController!
    var backdrop: NSWindow!
    var selector: RegionSelector?

    func applicationDidFinishLaunching(_ n: Notification) {
        let args = CommandLine.arguments
        let state = args.firstIndex(of: "--uitest").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } ?? "reply"
        if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if args.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        let dark = args.contains("--dark")
        let sf = NSScreen.main!.frame
        let area = NSRect(x: sf.midX - 260, y: sf.minY + 120, width: 520, height: 560)
        backdrop = NSWindow(contentRect: area, styleMask: [.borderless], backing: .buffered, defer: false)
        backdrop.level = .floating
        backdrop.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backdrop.contentView = BackdropView(dark: dark)
        // PROM_UITEST_DESKTOP=1: no fake backdrop, the clone sits on the real desktop
        if ProcessInfo.processInfo.environment["PROM_UITEST_DESKTOP"] == nil { backdrop.orderFrontRegardless() }

        icon = IconController()
        // the orb at a fixed spot over the backdrop, whatever the window's shadow padding
        icon.panel.setFrameOrigin(NSPoint(x: area.maxX - 108 - AvatarView.pad, y: area.minY + 60 - AvatarView.pad))
        chat = ChatController(client: BotClient(), icon: icon)
        Avatar.load { [weak self] in self?.icon.setImage($0); SetupController.shared.image = $0 }
        let top = sf.maxY - area.maxY
        print("RECT \(Int(area.minX)) \(Int(top)) \(Int(area.width)) \(Int(area.height))")
        fflush(stdout)
        // PROM_UITEST_HOLD=<seconds>: stay up that long (a clone to screenshot by hand) instead of 5 s
        let hold = Double(ProcessInfo.processInfo.environment["PROM_UITEST_HOLD"] ?? "") ?? 5
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) { exit(0) }
        // stage after launch settles (a just-launched accessory app can lose key once)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.stage(state, dark: dark, area: area) }
    }

    func stage(_ state: String, dark: Bool, area: NSRect) {
        let sample = Self.sampleCapture(dark: dark)
        switch state {
        case "setup", "setup-pending", "setup-new":
            if state != "setup" { Permissions.uitestMissing = true; Permissions.uitestAsked = state == "setup-pending" }
            SetupController.shared.show()
            if let w = SetupController.shared.window {  // centered over the backdrop so the RECT captures it
                w.setFrameOrigin(NSPoint(x: area.midX - w.frame.width / 2, y: area.midY - w.frame.height / 2 + 60))
            }
        case "intro", "intro-left":  // the first-run bubble, held (intro-left: orb on the left half, bubble flips right)
            if state == "intro-left" {
                icon.panel.setFrameOrigin(NSPoint(x: area.minX + 60 - AvatarView.pad, y: area.minY + 240 - AvatarView.pad))
            }
            IntroCallout.shared.show(near: icon, persist: false, hold: true)
        case "backdrop": icon.panel.orderOut(nil)  // the backdrop alone, to diff shadows against
        case "hover": icon.view.setHover(true)
        case "drag": icon.view.uitestDrag()
        case "clickthrough":  // prints whether each window takes the mouse on its glass vs. on its shadow padding
            chat.open(key: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let o = self.icon.orbFrame
                func probe(_ name: String, _ w: FloatingPanel, _ p: NSPoint) {
                    w.updateClickThrough(at: p)
                    print("CLICK \(name) takes-mouse=\(!w.ignoresMouseEvents)")
                }
                probe("icon-orb", self.icon.panel, NSPoint(x: o.midX, y: o.midY))
                probe("icon-padding", self.icon.panel, NSPoint(x: o.midX, y: o.minY - 20))
                probe("icon-corner", self.icon.panel, NSPoint(x: o.maxX + 4, y: o.maxY + 4))
                let f = self.chat.panel.frame
                probe("chat-glass", self.chat.panel, NSPoint(x: f.midX, y: f.midY))
                probe("chat-padding", self.chat.panel, NSPoint(x: f.minX + 10, y: f.midY))
                fflush(stdout)
            }
        case "press": icon.view.setHover(true); icon.view.setPressed(true)
        case "hover-slow", "press-slow":  // hover (then press) at 1/20 speed, for frame-by-frame captures
            icon.view.layer?.removeAllAnimations()
            icon.view.layer?.speed = 0.05
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.icon.view.setHover(true)
                if state == "press-slow" { self.icon.view.setPressed(true) }
            }
        case "working": icon.setWorking(true)
        case "unread": icon.setUnread(true)
        case "expanded": chat.open(key: true)
        case "thumb":
            chat.uitestAttach(Attachment(image: sample, png: Data(), label: "region 412×230"), text: "why is this failing")
            chat.open(key: true)
        case "reply", "working-reply":
            chat.addBubble(text: "why is this failing", localImages: [sample], fromUser: true)
            chat.addBubble(text: "the **build step** dies before tests run: `swiftc` cant find `SwiftBridging` because two "
                           + "modulemaps define it.\n\n- hide the stale one with a VFS overlay\n- or reinstall the "
                           + "command line tools\n\nfull log in [build.log](https://example.com/build.log)", fromUser: false)
            chat.addBubble(text: "ok do the overlay one", fromUser: true)
            chat.open(key: true)
            if state == "working-reply" { chat.uitestWorking("reading files") } else { chat.uitestWorking("") }
        case "transcript":  // PROM_UITEST_TRANSCRIPT=<json [{who: "me"|"bot", text}]>: stage a given chat, for screenshots
            let path = ProcessInfo.processInfo.environment["PROM_UITEST_TRANSCRIPT"] ?? ""
            let rows = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path)))) as? [[String: String]] ?? []
            for r in rows { chat.addBubble(text: r["text"] ?? "", fromUser: r["who"] != "bot") }
            chat.open(key: true)
            chat.uitestWorking(nil)
        case "note":
            chat.addBubble(text: "what changed in the overlay?", fromUser: true)
            chat.addBubble(text: "couldnt reach the bot: cant find the bot's endpoint file (is prominence-chan running on this computer?)",
                           fromUser: false, isNote: true)
            chat.open(key: true)
        case "morph", "morph2":  // the open morph frozen part-way (how the panel grows out of the orb)
            chat.open(key: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.chat.uitestFreeze(state == "morph" ? 0.22 : 0.55) }
        case "anim":  // open, then close, for a screen recording of the spring
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.chat.open(key: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { self.chat.collapse(force: true) }
        case "selector-hint":
            let sel = RegionSelector()
            selector = sel
            sel.begin { _ in exit(0) }
        case "selector":
            let sel = RegionSelector()
            selector = sel
            sel.begin { _ in exit(0) }
            sel.uitestSelect(NSRect(x: area.minX + 90, y: area.minY + 170, width: 300, height: 190))
        default: break
        }
    }

    /// A fake terminal-ish screenshot for the attachment states.
    static func sampleCapture(dark: Bool) -> NSImage {
        NSImage(size: NSSize(width: 412, height: 230), flipped: true) { r in
            NSColor(white: 0.11, alpha: 1).setFill(); r.fill()
            let lines: [(String, NSColor)] = [
                ("$ ./build.sh", .white),
                ("error: redefinition of module 'SwiftBridging'", NSColor.systemRed),
                ("  module SwiftBridging {", NSColor(white: 0.7, alpha: 1)),
                ("         ^", NSColor.systemGreen),
                ("note: previous definition is here", NSColor(white: 0.7, alpha: 1)),
                ("1 error generated.", NSColor(white: 0.85, alpha: 1)),
            ]
            for (i, l) in lines.enumerated() {
                NSAttributedString(string: l.0, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                                                             .foregroundColor: l.1])
                    .draw(at: NSPoint(x: 16, y: 16 + CGFloat(i) * 22))
            }
            return true
        }
    }
}

/// Wallpaper plus a mock document window, so screenshots show the vibrancy over something realistic.
final class BackdropView: NSView {
    let dark: Bool
    let wall: NSImage?
    init(dark: Bool) {
        self.dark = dark
        wall = NSImage(contentsOfFile: "/System/Library/Desktop Pictures/.thumbnails/Big Sur Graphic \(dark ? "Dark" : "Light").heic")
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        if let wall {
            let s = max(bounds.width / wall.size.width, bounds.height / wall.size.height)
            let sz = NSSize(width: wall.size.width * s, height: wall.size.height * s)
            wall.draw(in: NSRect(x: bounds.midX - sz.width / 2, y: bounds.midY - sz.height / 2, width: sz.width, height: sz.height))
        }
        let doc = NSRect(x: 24, y: 70, width: 300, height: bounds.height - 110)
        let path = NSBezierPath(roundedRect: doc, xRadius: 12, yRadius: 12)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.3); sh.shadowBlurRadius = 20; sh.set()
        (dark ? NSColor(white: 0.13, alpha: 1) : NSColor.white).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        let ink = dark ? NSColor(white: 0.85, alpha: 1) : NSColor(white: 0.15, alpha: 1)
        NSAttributedString(string: "Release notes", attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .bold),
                                                                 .foregroundColor: ink])
            .draw(at: NSPoint(x: doc.minX + 22, y: doc.maxY - 54))
        let body = "The overlay now floats over fullscreen apps and keeps its place between launches. Region capture " +
            "leaves its own windows out of the shot. Replies arrive in the same conversation as the direct messages."
        NSAttributedString(string: body + " " + body, attributes: [.font: NSFont.systemFont(ofSize: 13),
                                                                   .foregroundColor: ink.withAlphaComponent(0.8)])
            .draw(in: NSRect(x: doc.minX + 22, y: doc.minY + 120, width: doc.width - 44, height: doc.height - 190))
        NSColor.systemOrange.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: doc.minX + 22, y: doc.minY + 22, width: doc.width - 44, height: 86),
                     xRadius: 8, yRadius: 8).fill()
    }
}

let app = NSApplication.shared
let args = CommandLine.arguments
if args.contains("--uitest") {
    let d = UITestDelegate()
    app.delegate = d
    app.setActivationPolicy(.accessory)
    app.run()
} else if args.contains("--selftest") || args.contains("--capture-only") {
    app.setActivationPolicy(.prohibited)
    selfTest(args)
    app.run()
} else {
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        .filter { $0.processIdentifier != getpid() }
    if !others.isEmpty { log("already running"); exit(0) }
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
