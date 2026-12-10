import AppKit
import QuartzCore

/// The login LaunchAgent (`~/Library/LaunchAgents/com.prominence.overlay.plist`): RunAtLoad starts it at every login,
/// KeepAlive brings it back if it crashes or is killed (a clean Quit stays quit until the next login). build.sh
/// installs it; the setup panel's "Start at login" switch enables/disables it in place.
enum LoginItem {
    static let label = "com.prominence.overlay"
    static var uid: String { String(getuid()) }
    static var plist: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    /// True when this process is the one launchd started (rather than `open` or Finder).
    static var isLaunchdJob: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label }

    @discardableResult
    static func launchctl(_ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, "") }
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self))
    }

    static var isDisabled: Bool {
        let out = launchctl(["print-disabled", "gui/\(uid)"]).1
        return out.split(separator: "\n").contains {
            $0.contains("\"\(label)\"") && ($0.contains("=> disabled") || $0.contains("=> true"))
        }
    }
    static var isLoaded: Bool { launchctl(["print", "gui/\(uid)/\(label)"]).0 == 0 }
    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plist.path) && !isDisabled }

    static func setEnabled(_ on: Bool) {
        if on {
            writePlist()
            launchctl(["enable", "gui/\(uid)/\(label)"])
            // bootstrapping starts a second copy (RunAtLoad) when this one wasn't started by launchd; it sees this one
            // running and exits cleanly, and the job stays loaded for the next login
            if !isLoaded { launchctl(["bootstrap", "gui/\(uid)", plist.path]) }
        } else {
            launchctl(["disable", "gui/\(uid)/\(label)"])   // persists across reboots; this session keeps running
        }
        log("start at login \(on ? "on" : "off")")
    }

    /// The plist from the template build.sh bundles, pointing at this copy of the app.
    static func writePlist() {
        guard let tpl = Bundle.main.url(forResource: label, withExtension: "plist.in")
                .flatMap({ try? String(contentsOf: $0, encoding: .utf8) }) else { return }
        let logFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ProminenceOverlay.log")
        let s = tpl.replacingOccurrences(of: "@APP@", with: Bundle.main.bundlePath)
            .replacingOccurrences(of: "@LOG@", with: logFile.path)
        if (try? String(contentsOf: plist, encoding: .utf8)) == s { return }
        try? FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? s.write(to: plist, atomically: true, encoding: .utf8)
    }
}

/// What the app needs from macOS. Only Screen Recording: the hotkeys go through Carbon's RegisterEventHotKey, which
/// needs no Accessibility grant.
enum Permissions {
    static var screenRecording: Bool { !uitestMissing && Capture.hasPermission }
    static var uitestMissing = false   // `--uitest setup-pending` / `setup-new`
    static var uitestAsked: Bool?      // overrides the "macOS already asked" flag in those states
    static var allGranted: Bool { screenRecording }
}

/// Setup panel, shown on first launch and whenever a permission is missing at launch (and from the icon's menu):
/// one row per thing macOS has to allow, each with a live status and the one button that gets it granted.
final class SetupController: NSObject {
    static let shared = SetupController()
    private var panel: FloatingPanel?
    private var timer: Timer?
    private var screenRow: SetupRow!
    private var loginRow: SetupRow!
    private var discordRow: SetupRow!
    private var autoHideRow: SetupRow!
    private var resizeRow: SetupRow!
    private let screenButton = PillButton(title: "Grant", prominent: true)
    private let relaunchButton = PillButton(title: "Relaunch", prominent: false)
    private let loginSwitch = NSSwitch()
    private let discordSwitch = NSSwitch()
    private let autoHidePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let resizePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private static let autoHideChoices: [(String, Double)] = [
        ("Instant", 0), ("30 sec", 30), ("1 min", 60), ("5 min", 300), ("Never", -1),
    ]
    private let holder = NSView()
    private weak var glass: GlassView?
    private var avatar: CALayer?
    var image: NSImage? { didSet { avatar?.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) } }

    static var needed: Bool { !UserDefaults.standard.bool(forKey: "setupDone") || !Permissions.allGranted }

    var isOpen: Bool { panel?.isVisible == true }
    /// Called after Done closes the panel (the app shows the one-time intro bubble from it).
    var onDone: () -> Void = {}
    var window: NSWindow? { panel }

    func show() {
        if panel == nil { build() }
        guard let panel else { return }
        refresh()
        if !panel.isVisible {
            let f = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2 + f.height * 0.08))
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            if let l = panel.contentView?.layer {
                let c = CGPoint(x: l.bounds.midX, y: l.bounds.midY)
                let a = CABasicAnimation(keyPath: "sublayerTransform")
                a.fromValue = NSValue(caTransform3D: Motion.scale(0.97, about: c, in: l))
                a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                a.duration = 0.22
                a.timingFunction = Motion.ease
                l.add(a, forKey: "appear")
            }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
        }
        timer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh(login: false) }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func close() {
        timer?.invalidate(); timer = nil
        UserDefaults.standard.set(true, forKey: "setupDone")
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; panel.animator().alphaValue = 0 }) { [weak self] in
            panel.orderOut(nil)
            self?.onDone()
        }
    }

    private var loginOn = false

    private func refresh(login: Bool = true) {
        let granted = Permissions.screenRecording
        // the first click prompts (and lists the app in System Settings); once macOS has asked, it only opens the pane
        let asked = Permissions.uitestAsked ?? UserDefaults.standard.bool(forKey: "askedScreen")
        screenRow.set(done: granted, detail: granted ? "on" : "lets /region see your screen")
        screenButton.isHidden = granted
        screenButton.title = asked ? "Open Settings" : "Grant"
        // macOS sometimes only applies a fresh grant after a restart
        relaunchButton.isHidden = granted || !asked
        screenRow.updateLayout()
        if login { loginOn = LoginItem.isEnabled }
        loginSwitch.state = loginOn ? .on : .off
        loginRow.set(done: loginOn)
        discordSwitch.state = Config.discord ? .on : .off
        discordRow.set(done: Config.discord, detail: Config.discord ? "chats also show in your dm" : "chats stay here")
        if let idx = Self.autoHideChoices.firstIndex(where: { $0.1 == Config.autoHideSeconds }) {
            autoHidePopup.selectItem(at: idx)
        }
        autoHideRow.set(done: true)
        if let idx = Config.ResizeReset.allCases.firstIndex(of: Config.resizeReset) {
            resizePopup.selectItem(at: idx)
        }
        resizeRow.set(done: true)
        fit()
    }

    @objc private func pickAutoHide() {
        let idx = autoHidePopup.indexOfSelectedItem
        if idx >= 0 && idx < Self.autoHideChoices.count { Config.autoHideSeconds = Self.autoHideChoices[idx].1 }
    }

    @objc private func pickResizeReset() {
        let idx = resizePopup.indexOfSelectedItem
        if idx >= 0 && idx < Config.ResizeReset.allCases.count { Config.resizeReset = Config.ResizeReset.allCases[idx] }
    }

    @objc private func toggleDiscord() {
        Config.discord = discordSwitch.state == .on
        refresh(login: false)
    }

    @objc private func toggleLogin() {
        LoginItem.setEnabled(loginSwitch.state == .on)
        refresh()
    }

    /// Every first click per launch goes through CGRequestScreenCaptureAccess: it shows the system prompt if this
    /// signature hasn't been asked yet and (re)lists the app in System Settings; later clicks just open the pane.
    private var requestedThisLaunch = false
    private func requestScreen() {
        UserDefaults.standard.set(true, forKey: "askedScreen")
        Permissions.uitestAsked = nil
        if !requestedThisLaunch {
            requestedThisLaunch = true
            if Capture.requestPermission() { refresh(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { Capture.openSettings() }
        } else {
            Capture.openSettings()
        }
        refresh()
    }

    private func build() {
        let m = Theme.shadowMargin, w: CGFloat = 328 + 2 * m   // the glass is 328pt wide
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 0

        // header: the orb's avatar + title
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        let face = NSView()
        face.wantsLayer = true
        face.translatesAutoresizingMaskIntoConstraints = false
        let av = CALayer()
        av.frame = CGRect(x: 3, y: 3, width: 28, height: 28)
        av.cornerRadius = 14
        av.masksToBounds = true
        av.contentsGravity = .resizeAspectFill
        av.contents = (image ?? Avatar.placeholder()).cgImage(forProposedRect: nil, context: nil, hints: nil)
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: 1.75, y: 1.75, width: 30.5, height: 30.5), transform: nil)
        ring.fillColor = nil
        ring.lineWidth = 1.5
        face.layer?.addSublayer(av)
        face.layer?.addSublayer(ring)
        avatar = av
        let recolor = { [weak face] in
            guard let face else { return }
            ring.strokeColor = Theme.cg(Theme.accent, in: face)
        }
        NotificationCenter.default.addObserver(forName: .accentChanged, object: nil, queue: .main) { _ in recolor() }
        let title = NSTextField(labelWithString: "Set up prominence-chan")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = Theme.text
        title.translatesAutoresizingMaskIntoConstraints = false
        for v in [face, title] { header.addSubview(v) }
        NSLayoutConstraint.activate([
            face.widthAnchor.constraint(equalToConstant: 34), face.heightAnchor.constraint(equalToConstant: 34),
            face.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            face.topAnchor.constraint(equalTo: header.topAnchor),
            face.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            title.leadingAnchor.constraint(equalTo: face.trailingAnchor, constant: 12),
            title.centerYAnchor.constraint(equalTo: face.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor),
        ])

        screenRow = SetupRow(symbol: "rectangle.dashed.badge.record", title: "Screen Recording",
                             controls: [relaunchButton, screenButton])
        screenButton.action = { [weak self] in self?.requestScreen() }
        relaunchButton.action = { relaunch() }

        loginSwitch.controlSize = .small
        loginSwitch.target = self
        loginSwitch.action = #selector(toggleLogin)
        loginRow = SetupRow(symbol: "power", title: "Start at login", detail: "opens when you log in", controls: [loginSwitch])

        discordSwitch.controlSize = .small
        discordSwitch.target = self
        discordSwitch.action = #selector(toggleDiscord)
        discordRow = SetupRow(symbol: "bubble.left.and.bubble.right", title: "Discord", controls: [discordSwitch])

        autoHidePopup.controlSize = .small
        autoHidePopup.font = .systemFont(ofSize: 11.5)
        for (title, _) in Self.autoHideChoices { autoHidePopup.addItem(withTitle: title) }
        autoHidePopup.target = self
        autoHidePopup.action = #selector(pickAutoHide)
        autoHideRow = SetupRow(symbol: "clock", title: "Auto-hide", detail: "hide chat when unfocused",
                               controls: [autoHidePopup])

        resizePopup.controlSize = .small
        resizePopup.font = .systemFont(ofSize: 11.5)
        for c in Config.ResizeReset.allCases { resizePopup.addItem(withTitle: c.label) }
        resizePopup.target = self
        resizePopup.action = #selector(pickResizeReset)
        resizeRow = SetupRow(symbol: "arrow.up.left.and.arrow.down.right", title: "Window size",
                             detail: "after resizing the chat", controls: [resizePopup])

        let keysRow = SetupRow(symbol: "command", title: "Shortcuts", detail: "⌃⌥Space ask · ⌃⌥R region")
        keysRow.set(done: true)

        let done = PillButton(title: "Done", prominent: true)
        done.action = { [weak self] in self?.close() }
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(done)
        NSLayoutConstraint.activate([
            done.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            done.topAnchor.constraint(equalTo: footer.topAnchor),
            done.bottomAnchor.constraint(equalTo: footer.bottomAnchor),
        ])

        let seps = (0..<7).map { _ in SetupSeparator() }
        for v in [header, seps[0], screenRow!, seps[1], loginRow!, seps[2], discordRow!, seps[3],
                  autoHideRow!, seps[4], resizeRow!, seps[5], keysRow, seps[6], footer] as [NSView] {
            rows.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        }
        rows.setCustomSpacing(14, after: header)
        rows.setCustomSpacing(14, after: seps[6])

        // the content sizes itself (width fixed, height from the rows); the glass and the window follow it
        rows.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(rows)
        rows.pin(to: holder, NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20))
        holder.translatesAutoresizingMaskIntoConstraints = false
        let glass = GlassView(radius: Theme.panelRadius)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: w, height: 200))
        root.wantsLayer = true
        root.layer?.masksToBounds = false
        glass.frame = root.bounds
        glass.autoresizingMask = [.width, .height]
        root.addSubview(glass)
        glass.content.addSubview(holder)
        NSLayoutConstraint.activate([
            holder.topAnchor.constraint(equalTo: glass.content.topAnchor),
            holder.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor),
            holder.widthAnchor.constraint(equalToConstant: w - 2 * m),
        ])
        self.glass = glass
        let p = FloatingPanel(rect: root.bounds, level: .floating)
        p.hasShadow = false
        p.allowKey = true
        p.hitShape = { [weak glass] q in glass?.contains(q) ?? false }
        p.contentView = root
        panel = p
        recolor()
        fit()
    }

    /// Size the window to the content (keeping its top edge where it is).
    private func fit() {
        guard let panel, let glass else { return }
        let m = Theme.shadowMargin
        holder.layoutSubtreeIfNeeded()
        let h = holder.fittingSize.height + 2 * m
        var f = panel.frame
        if abs(f.height - h) > 0.5 {
            f.origin.y += f.height - h
            f.size.height = h
            panel.setFrame(f, display: true)
        }
        let shape = NSRect(x: 0, y: 0, width: f.width, height: h).insetBy(dx: m, dy: m)
        glass.setShape(shape, radius: Theme.panelRadius)
        glass.contentFrame = shape
    }
}

/// One setup line: a status disc (its symbol while pending, an accent check once done), the name with one short line
/// under it, and its controls on the right. When the controls don't fit beside the text (two buttons), they move to a
/// line of their own under it.
final class SetupRow: NSView {
    private let status = NSImageView()
    private let disc = NSView()
    private let detail = NSTextField(labelWithString: "")
    private let controls = NSStackView()
    private var done = false
    private let symbol: String
    private var inline: [NSLayoutConstraint] = [], below: [NSLayoutConstraint] = []

    init(symbol: String, title: String, detail text: String = "", controls views: [NSView] = []) {
        self.symbol = symbol
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        disc.wantsLayer = true
        disc.layer?.cornerRadius = 14
        disc.translatesAutoresizingMaskIntoConstraints = false
        status.translatesAutoresizingMaskIntoConstraints = false
        status.imageScaling = .scaleNone
        disc.addSubview(status)
        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 13, weight: .medium)
        t.textColor = Theme.text
        t.translatesAutoresizingMaskIntoConstraints = false
        detail.stringValue = text
        detail.font = .systemFont(ofSize: 11.5)
        detail.textColor = Theme.secondary
        detail.lineBreakMode = .byTruncatingTail
        detail.translatesAutoresizingMaskIntoConstraints = false
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controls.orientation = .horizontal
        controls.spacing = 6
        controls.translatesAutoresizingMaskIntoConstraints = false
        views.forEach(controls.addArrangedSubview)
        controls.setContentHuggingPriority(.required, for: .horizontal)
        controls.setContentCompressionResistancePriority(.required, for: .horizontal)
        for v in [disc, t, detail, controls] { addSubview(v) }
        NSLayoutConstraint.activate([
            disc.widthAnchor.constraint(equalToConstant: 28), disc.heightAnchor.constraint(equalToConstant: 28),
            disc.leadingAnchor.constraint(equalTo: leadingAnchor),
            disc.centerYAnchor.constraint(equalTo: t.bottomAnchor, constant: 1),
            status.centerXAnchor.constraint(equalTo: disc.centerXAnchor),
            status.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
            t.leadingAnchor.constraint(equalTo: disc.trailingAnchor, constant: 12),
            t.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            t.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            detail.leadingAnchor.constraint(equalTo: t.leadingAnchor),
            detail.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 1),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
        inline = [
            detail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11),
            t.trailingAnchor.constraint(lessThanOrEqualTo: controls.leadingAnchor, constant: -10),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: controls.leadingAnchor, constant: -10),
            controls.trailingAnchor.constraint(equalTo: trailingAnchor),
            controls.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
        ]
        below = [
            controls.leadingAnchor.constraint(equalTo: t.leadingAnchor),
            controls.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 9),
            controls.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ]
        NotificationCenter.default.addObserver(forName: .accentChanged, object: nil, queue: .main) { [weak self] _ in
            self?.recolor()
        }
        recolor()
        updateLayout()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// One visible control sits beside the text; two get their own line.
    func updateLayout() {
        let wide = controls.arrangedSubviews.filter { !$0.isHidden }.count > 1
        NSLayoutConstraint.deactivate(wide ? inline : below)
        NSLayoutConstraint.activate(wide ? below : inline)
    }

    func set(done: Bool, detail text: String? = nil) {
        if let text { detail.stringValue = text }
        let changed = done != self.done
        self.done = done
        recolor()
        if changed && done, let l = disc.layer {
            let a = CABasicAnimation(keyPath: "transform")
            a.fromValue = NSValue(caTransform3D: Motion.scale(0.85, about: CGPoint(x: 14, y: 14), in: l))
            a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            a.duration = 0.22
            a.timingFunction = Motion.ease
            l.add(a, forKey: "done")
        }
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); recolor() }

    private func recolor() {
        disc.layer?.backgroundColor = Theme.cg(done ? Theme.accentSoft : Theme.botBubble, in: self)
        status.image = done ? Theme.symbol("checkmark", size: 12, weight: .bold) : Theme.symbol(symbol, size: 12)
        status.contentTintColor = done ? Theme.accentText : Theme.secondary
    }
}

private final class SetupSeparator: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 1).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Theme.separator.cgColor }
}

/// Capsule text button in the panel's language: accent fill (prominent) or a soft accent tint.
final class PillButton: NSView {
    var action: () -> Void = {}
    var title: String { didSet { text.stringValue = title; invalidateIntrinsicContentSize() } }
    private let prominent: Bool
    private let text = NSTextField(labelWithString: "")
    private var hovering = false
    private var pressed = false

    init(title: String, prominent: Bool) {
        self.title = title
        self.prominent = prominent
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 13
        translatesAutoresizingMaskIntoConstraints = false
        text.stringValue = title
        text.font = .systemFont(ofSize: 12, weight: .semibold)
        text.translatesAutoresizingMaskIntoConstraints = false
        text.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(text)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setAccessibilityRole(.button)
        NotificationCenter.default.addObserver(forName: .accentChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hovering = true; refresh() }
    override func mouseExited(with e: NSEvent) { hovering = false; refresh() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { pressed = true; refresh() }
    override func mouseUp(with e: NSEvent) {
        pressed = false
        refresh()
        if bounds.contains(convert(e.locationInWindow, from: nil)) { action() }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }

    private func refresh() {
        let fill: NSColor = prominent ? Theme.accent : (pressed ? Theme.accentSofter : Theme.accentSoft)
        layer?.backgroundColor = Theme.cg(fill, in: self)
        layer?.opacity = prominent && (pressed || hovering) ? (pressed ? 0.8 : 0.9) : 1
        text.textColor = prominent ? Theme.onAccent : Theme.accentText
        setAccessibilityLabel(title)
    }
}
