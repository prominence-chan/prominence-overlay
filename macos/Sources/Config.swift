import AppKit

/// Where things live. The bot writes its endpoint file ({"port", "token"}, mode 0600) to
/// ~/Library/Application Support/prominence/; PROMINENCE_OVERLAY_ENDPOINT or
/// `defaults write com.prominence.overlay endpointFile <path>` point somewhere else.
enum Config {
    static var endpointFile: URL {
        if let p = ProcessInfo.processInfo.environment["PROMINENCE_OVERLAY_ENDPOINT"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        if let p = UserDefaults.standard.string(forKey: "endpointFile"), !p.isEmpty { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("prominence/overlay_endpoint.json")
    }
    static let supportDir: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ProminenceOverlay")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static var avatarFile: URL { supportDir.appendingPathComponent("avatar.png") }
    /// The setup panel's Discord switch (off by default): on, questions are mirrored into the DM and the bot answers
    /// there too; off, the exchange stays in the overlay. Sent with every /send.
    static var discord: Bool {
        get { UserDefaults.standard.bool(forKey: "discord") }
        set { UserDefaults.standard.set(newValue, forKey: "discord") }
    }
    /// When the panel's resized dimensions reset back to default.
    enum ResizeReset: String, CaseIterable {
        case onOpen
        case onNewConvo
        case remember
        var label: String {
            switch self {
            case .onOpen: return "Reset on open"
            case .onNewConvo: return "Reset on new chat"
            case .remember: return "Remember size"
            }
        }
    }
    static var resizeReset: ResizeReset {
        get { ResizeReset(rawValue: UserDefaults.standard.string(forKey: "resizeReset") ?? "") ?? .onOpen }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "resizeReset") }
    }
    /// Seconds to wait after losing focus before auto-hiding the chat panel:
    /// 0 = instant on click elsewhere, > 0 = delay in seconds (default 60), < 0 = never auto-hide.
    static var autoHideSeconds: Double {
        get { UserDefaults.standard.object(forKey: "autoHideSeconds") as? Double ?? 60 }
        set { UserDefaults.standard.set(newValue, forKey: "autoHideSeconds") }
    }
    static let iconSize: CGFloat = 48  // = Theme.orb
    static let chatWidth: CGFloat = 340
}

func log(_ s: String) {
    FileHandle.standardError.write(("[overlay] " + s + "\n").data(using: .utf8)!)
}

/// Borderless floating panel that shows over everything, fullscreen apps included, and never activates the app.
class FloatingPanel: NSPanel {
    var allowKey = false
    init(rect: NSRect, level: NSWindow.Level = .statusBar) {
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }

    /// The app has no main menu (it's an accessory app), so nothing maps ⌘C/⌘V/⌘X/⌘A/⌘Z to the edit actions; do it
    /// here and send them down the responder chain (the input field's editor, or a selected bubble).
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command || mods == [.command, .shift], let key = e.charactersIgnoringModifiers?.lowercased() {
            let action: Selector?
            switch (key, mods.contains(.shift)) {
            case ("c", false): action = #selector(NSText.copy(_:))
            case ("v", false): action = #selector(NSText.paste(_:))
            case ("x", false): action = #selector(NSText.cut(_:))
            case ("a", false): action = #selector(NSResponder.selectAll(_:))
            case ("z", false): action = Selector(("undo:"))
            case ("z", true): action = Selector(("redo:"))
            default: action = nil
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: e)
    }

    /// The part of the window that takes the mouse (content-view coordinates); nil = all of it. Everywhere else (the
    /// transparent shadow padding) the panel ignores the mouse altogether, so clicks, scrolls and hovers there reach
    /// whatever is underneath. A nil `hitTest` alone isn't enough: the window server still delivers clicks on the
    /// shadow's non-transparent pixels to this window, which would swallow them.
    var hitShape: ((NSPoint) -> Bool)? {
        didSet { ClickThrough.register(self); updateClickThrough() }
    }
    /// Called when the pointer enters/leaves `hitShape` (when the panel starts/stops taking the mouse).
    var onPointerInside: ((Bool) -> Void)?
    private var tracker: PointerTracker?
    private weak var trackedView: NSView?

    /// Re-decide whether the panel takes the mouse, for the pointer at `p` (screen coordinates). Cheap; call it
    /// whenever the shape moves under a still pointer.
    func updateClickThrough(at p: NSPoint = NSEvent.mouseLocation) {
        guard let hitShape, let cv = contentView else { return }
        if trackedView !== cv {  // (re)attach when the content view is set or replaced
            let t = tracker ?? PointerTracker(panel: self)
            cv.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways,
                                                                     .inVisibleRect], owner: t))
            tracker = t
            trackedView = cv
        }
        // never flip in the middle of a press or drag that this panel is handling
        if !ignoresMouseEvents && NSEvent.pressedMouseButtons != 0 { return }
        let inside = isVisible && alphaValue > 0.01 && frame.contains(p)
            && hitShape(cv.convert(convertPoint(fromScreen: p), from: nil))
        guard ignoresMouseEvents == inside else { return }
        ignoresMouseEvents = !inside
        onPointerInside?(inside)
    }
}

/// Feeds pointer movement over a `FloatingPanel` that's taking the mouse back into its click-through decision (the
/// global monitor in `ClickThrough` only sees movement over other apps' windows).
private final class PointerTracker: NSResponder {
    weak var panel: FloatingPanel?
    init(panel: FloatingPanel) { self.panel = panel; super.init() }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseMoved(with e: NSEvent) { panel?.updateClickThrough() }
    override func mouseEntered(with e: NSEvent) { panel?.updateClickThrough() }
    override func mouseExited(with e: NSEvent) { panel?.updateClickThrough() }
}

/// One pair of event monitors for every panel with a `hitShape`: pointer movement anywhere re-decides which of them
/// take the mouse.
enum ClickThrough {
    private final class Ref { weak var panel: FloatingPanel?; init(_ p: FloatingPanel) { panel = p } }
    private static var refs: [Ref] = []
    private static var monitors: [Any] = []

    static func register(_ p: FloatingPanel) {
        refs.removeAll { $0.panel == nil }
        if !refs.contains(where: { $0.panel === p }) { refs.append(Ref(p)) }
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                           .leftMouseUp, .rightMouseUp, .otherMouseUp]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in update() }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in
            // after the event is handled, so a press that ends here can release the panel
            DispatchQueue.main.async { update() }
            return e
        }) { monitors.append(l) }
    }

    static func update() {
        let p = NSEvent.mouseLocation
        for r in refs { r.panel?.updateClickThrough(at: p) }
    }
}
