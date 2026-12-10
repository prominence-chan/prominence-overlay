import AppKit

private final class FlippedView: NSView { override var isFlipped: Bool { true } }

private extension CGFloat { var nonZero: CGFloat? { self > 0 ? self : nil } }

/// A view filled with a (dynamic) color and continuous rounded corners; recolors itself on appearance changes.
private final class FillView: NSView {
    var fill: NSColor { didSet { needsDisplay = true } }
    var stroke: NSColor? { didSet { needsDisplay = true } }
    init(fill: NSColor, radius: CGFloat = 0) {
        self.fill = fill
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        NotificationCenter.default.addObserver(forName: .accentChanged, object: nil, queue: .main) { [weak self] _ in
            self?.needsDisplay = true
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = fill.cgColor
        layer?.borderColor = stroke?.cgColor
        layer?.borderWidth = stroke == nil ? 0 : 0.5
    }
}

/// Image with rounded corners, a hairline edge and aspect-fill; opens `url` on click when set.
private final class RoundedImage: NSView {
    var url: URL?
    private let img = CALayer()
    var image: NSImage? {
        didSet { img.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    }
    init(radius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        img.contentsGravity = .resizeAspectFill
        img.cornerCurve = .continuous
        layer?.addSublayer(img)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.borderColor = Theme.hairline.cgColor
        layer?.borderWidth = 0.5
        layer?.backgroundColor = Theme.botBubble.cgColor
    }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        img.frame = bounds
        CATransaction.commit()
    }
    override func mouseDown(with event: NSEvent) { if let url { NSWorkspace.shared.open(url) } }
    override func resetCursorRects() { if url != nil { addCursorRect(bounds, cursor: .pointingHand) } }
}

/// Three dots that breathe while the bot is thinking.
private final class TypingDots: NSView {
    private var dots: [CALayer] = []
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 10))
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 24), heightAnchor.constraint(equalToConstant: 10)])
        for i in 0..<3 {
            let d = CALayer()
            d.frame = CGRect(x: CGFloat(i) * 9, y: 2, width: 6, height: 6)
            d.cornerRadius = 3
            layer?.addSublayer(d)
            dots.append(d)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { for d in dots { d.backgroundColor = Theme.accentText.cgColor } }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        let now = CACurrentMediaTime()
        for (i, d) in dots.enumerated() where d.animation(forKey: "blink") == nil {
            let o = CAKeyframeAnimation(keyPath: "opacity")
            o.values = [0.3, 1, 0.3, 0.3]
            o.keyTimes = [0, 0.25, 0.5, 1]
            let y = CAKeyframeAnimation(keyPath: "transform.translation.y")
            y.values = [0, 2, 0, 0]
            y.keyTimes = [0, 0.25, 0.5, 1]
            let g = CAAnimationGroup()
            g.animations = [o, y]
            g.duration = 1.2
            g.repeatCount = .infinity
            g.beginTime = now + Double(i) * 0.16
            g.fillMode = .backwards
            d.add(g, forKey: "blink")
        }
    }
}

/// Bubble copy: a non-editable, selectable text view sized to its text (wrapping at `maxW`). A text view rather
/// than a label because labels paint links in the system blue; this one paints them in the accent.
private final class BubbleText: NSTextView {
    private var maxW: CGFloat
    /// how much narrower than the panel this text wraps (set by the panel, so a resize can reflow it)
    var inset: CGFloat = 0
    init(_ attr: NSAttributedString, maxW: CGFloat, onAccent: Bool) {
        self.maxW = maxW
        let storage = NSTextStorage(attributedString: attr)
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        let tc = NSTextContainer(size: NSSize(width: maxW, height: .greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0
        tc.widthTracksTextView = false
        lm.addTextContainer(tc)
        super.init(frame: NSRect(x: 0, y: 0, width: maxW, height: 20), textContainer: tc)
        isEditable = false
        isSelectable = true
        drawsBackground = false
        isRichText = true
        textContainerInset = .zero
        isHorizontallyResizable = false
        isVerticallyResizable = false
        linkTextAttributes = [.foregroundColor: onAccent ? Theme.onAccent : Theme.accentText,
                              .cursor: NSCursor.pointingHand]
        selectedTextAttributes = [.backgroundColor: onAccent ? Theme.onAccent.withAlphaComponent(0.2) : Theme.accentSofter]
        translatesAutoresizingMaskIntoConstraints = false
        for o in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            setContentHuggingPriority(.required, for: o)
            setContentCompressionResistancePriority(.required, for: o)
        }
    }
    override init(frame: NSRect, textContainer: NSTextContainer?) { fatalError() }
    required init?(coder: NSCoder) { fatalError() }
    /// Rewrap for a new panel width.
    func reflow(panelWidth: CGFloat) {
        let w = max(120, panelWidth - inset)
        guard abs(w - maxW) > 0.5 else { return }
        maxW = w
        textContainer?.size = NSSize(width: w, height: .greatestFiniteMagnitude)
        invalidateIntrinsicContentSize()
    }
    override var intrinsicContentSize: NSSize {
        guard let lm = layoutManager, let tc = textContainer else { return .zero }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        return NSSize(width: min(maxW, ceil(used.width)), height: ceil(used.height))
    }
}

/// A captured image waiting to be sent, shown inline before the text, with a remove badge on its corner.
private final class ThumbChip: NSView {
    init(image: NSImage, label: String, onRemove: @escaping () -> Void) {
        super.init(frame: NSRect(x: 0, y: 0, width: 46, height: 36))
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 46), heightAnchor.constraint(equalToConstant: 36)])
        let thumb = RoundedImage(radius: 6)
        thumb.image = image
        thumb.translatesAutoresizingMaskIntoConstraints = true
        thumb.frame = NSRect(x: 0, y: 4, width: 40, height: 28)
        thumb.toolTip = label
        addSubview(thumb)
        let badge = RemoveBadge(onRemove)
        badge.frame = NSRect(x: 32, y: 23, width: 14, height: 14)
        addSubview(badge)
        setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { fatalError() }
}

private final class RemoveBadge: NSView {
    let action: () -> Void
    private let x = NSImageView()
    init(_ action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        x.image = Theme.symbol("xmark", size: 6.5, weight: .heavy)
        x.contentTintColor = .white
        x.imageScaling = .scaleNone
        addSubview(x)
        toolTip = "Remove"
        setAccessibilityRole(.button)
        setAccessibilityLabel("Remove attachment")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); x.frame = bounds }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = Theme.dynamic(NSColor(white: 0.32, alpha: 1), NSColor(white: 0.42, alpha: 1)).cgColor
        layer?.borderColor = Theme.dynamic(.white, NSColor(white: 0.16, alpha: 1)).cgColor
        layer?.borderWidth = 1.5
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { action() } }
}

/// Text field with the caret and text selection in the accent color.
private final class InputField: NSTextField {
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if let tv = currentEditor() as? NSTextView {
            tv.insertionPointColor = Theme.accent
            tv.selectedTextAttributes = [.backgroundColor: Theme.accentSofter]
        }
        return ok
    }
}

/// Corner handle on the panel's outer bottom corner (lower left when the orb is on the right): drag sideways for
/// width, down for a taller chat (up for shorter). Works with the orb at the top of the screen too.
private final class ResizeGrip: NSView {
    var onDrag: ((CGFloat, CGFloat) -> Void)?   // screen-space delta since the last event
    var onEnd: (() -> Void)?
    var leftSide = true { didSet { needsDisplay = true } }
    private var last: NSPoint?
    private var hovered = false
    private var dragging = false
    private var area: NSTrackingArea?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with e: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hovered = false; needsDisplay = true }
    override func mouseDown(with e: NSEvent) { dragging = true; last = NSEvent.mouseLocation; needsDisplay = true }
    override func mouseDragged(with e: NSEvent) {
        let p = NSEvent.mouseLocation
        if let l = last { onDrag?(p.x - l.x, p.y - l.y) }
        last = p
    }
    override func mouseUp(with e: NSEvent) { dragging = false; last = nil; needsDisplay = true; onEnd?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func draw(_ dirtyRect: NSRect) {
        guard hovered || dragging else { return }
        // two short diagonal strokes in the corner, like a window's resize grip
        let path = NSBezierPath()
        let w = bounds.width
        let e: CGFloat = 9  // clear of the capsule's rounded end
        for k in [CGFloat(5), 9] {
            if leftSide {
                path.move(to: NSPoint(x: e, y: e + k)); path.line(to: NSPoint(x: e + k, y: e))
            } else {
                path.move(to: NSPoint(x: w - e - k, y: e)); path.line(to: NSPoint(x: w - e, y: e + k))
            }
        }
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        Theme.secondary.withAlphaComponent(0.55).setStroke()
        path.stroke()
    }
}

/// The compact chat panel that springs out of the icon: bubbles above, then one input row with any captured
/// images inline, the text, the region chip, the tools chip and send. Enter sends, Esc or a click elsewhere collapses.
final class ChatController: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    let panel: FloatingPanel
    private let client: BotClient
    private let icon: IconController
    private let root = NSView()
    private let glass = GlassView()
    private let stack = NSStackView()
    private let scroll = NSScrollView()
    private let doc = FlippedView()
    private let bubbles = NSStackView()
    private let separator = FillView(fill: Theme.separator)
    private let inputRow = NSStackView()
    private let attachStrip = NSStackView()
    private let field = InputField()
    private let regionChip = ChipButton(symbol: "viewfinder", size: 13.5, tip: "Region screenshot  ⌃⌥R")
    private let toolsChip = ChipButton(symbol: "plus", size: 13, tip: "Tools: screenshot, clipboard, current app (or type /)")
    private let sendButton = SendButton()
    private let fadeMask = CAGradientLayer()
    private let scrollHost = NSView()  // owns the top fade mask (AppKit leaves this layer alone)
    private var scrollHeight: NSLayoutConstraint!
    private var attachments: [Attachment] = []
    private var workingRow: NSView?
    private var trayWidth: NSLayoutConstraint?
    private lazy var tray: TaskTray = {
        let t = TaskTray(maxW: bubbleMax)
        t.onChange = { [weak self] in self?.trayChanged() }
        t.onStop = { [weak self] item in
            guard let self, let id = item.serverId else { return }
            Task { await self.client.cancel(id: id) }
        }
        return t
    }()
    private struct ChatEntry {
        let text: String
        let localImages: [NSImage]
        let remoteImages: [URL]
        let files: [BotFile]
        let fromUser: Bool
        let isNote: Bool
    }
    private static let inactivityOpenThreshold: TimeInterval = 10 * 60
    private static let inactivitySendThreshold: TimeInterval = 15 * 60
    private static let restoreHintOpens = 5
    private static let restorePlaceholder = "/restore to restore last conversation"

    private var inflight = 0
    private var seen = Set<String>()
    private var entries: [ChatEntry] = []
    private var savedEntries: [ChatEntry] = []
    private var lastOpenedAt: Date?
    private var lastMessageSentAt: Date?
    private var restoreHintRemaining = 0
    private var showRestoreHintThisOpen = false
    private var inactivityTimer: Timer?
    private var suppressCollapse = false
    private var collapseTimer: Timer?
    private var unfocusTimer: Timer?
    private var noteViews: [NSView] = []
    private var clickMonitor: Any?
    private var generation = 0
    private var shown = false
    /// The panel's size is the owner's to choose (drag the corner grip); remembered across launches.
    private var chatWidth = CGFloat(UserDefaults.standard.double(forKey: "chatWidth")).nonZero ?? Config.chatWidth
    /// nil until the owner drags the height: then the bubble area is exactly this tall instead of fitting its content
    private var userScroll: CGFloat? = CGFloat(UserDefaults.standard.double(forKey: "chatScrollHeight")).nonZero
    private var stackWidth: NSLayoutConstraint!
    private let grip = ResizeGrip()
    private var bubbleMax: CGFloat { max(230, chatWidth - 70) }
    private var maxScroll: CGFloat { userScroll ?? 360 }
    /// false once the owner scrolls up to read; new content then leaves the scroll position alone
    private var pinnedToBottom = true
    private var repositioning = false
    private let morph = SpringDriver()
    /// openness of the morph: 0 = the icon's orb, 1 = the full panel
    private var openness: CGFloat = 0
    /// where the glass sits (screen coordinates); the window is bigger, covering the orb too, plus shadow room
    private var glassFrame: NSRect = .zero
    var isOpen: Bool { shown && panel.isVisible }

    init(client: BotClient, icon: IconController) {
        self.client = client
        self.icon = icon
        panel = FloatingPanel(rect: NSRect(x: 0, y: 0, width: Config.chatWidth, height: Theme.orb))
        panel.allowKey = true
        panel.hasShadow = false  // the glass draws the shared shadow itself
        super.init()
        panel.delegate = self
        build()
        panel.hitShape = { [weak self] p in self?.glass.contains(p) ?? false }
        let t = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.checkInactivityClear()
        }
        t.tolerance = 10
        inactivityTimer = t
    }

    // MARK: layout

    private func build() {
        root.frame = panel.contentRect(forFrameRect: panel.frame)
        root.wantsLayer = true
        panel.contentView = root
        glass.frame = root.bounds
        glass.autoresizingMask = [.width, .height]
        root.addSubview(glass)

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        glass.content.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stackWidth = stack.widthAnchor.constraint(equalToConstant: chatWidth)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: glass.content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor),
            stackWidth,
        ])
        grip.frame = NSRect(x: 0, y: 0, width: 24, height: 24)
        grip.toolTip = "Drag to resize"
        grip.onDrag = { [weak self] dx, dy in self?.resize(dx: dx, dy: dy) }
        grip.onEnd = { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set(Double(self.chatWidth), forKey: "chatWidth")
            if let h = self.userScroll { UserDefaults.standard.set(Double(h), forKey: "chatScrollHeight") }
        }
        glass.content.addSubview(grip)

        // bubbles
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.verticalScrollElasticity = .allowed
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView,
                                               queue: .main) { [weak self] _ in self?.notePinned() }
        scrollHost.wantsLayer = true
        scrollHost.addSubview(scroll)
        scroll.pin(to: scrollHost)
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        bubbles.orientation = .vertical
        bubbles.alignment = .leading
        bubbles.spacing = 6
        bubbles.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(bubbles)
        NSLayoutConstraint.activate([
            bubbles.topAnchor.constraint(equalTo: doc.topAnchor, constant: 10),
            bubbles.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 10),
            bubbles.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -10),
            bubbles.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -10),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        scrollHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
        scrollHeight.isActive = true
        scrollHost.isHidden = true
        fadeMask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor]
        fadeMask.startPoint = CGPoint(x: 0.5, y: 1)
        fadeMask.endPoint = CGPoint(x: 0.5, y: 0)

        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true
        separator.isHidden = true

        // input row: [thumbs] [text] [region] [tools] [send]
        attachStrip.orientation = .horizontal
        attachStrip.spacing = 4
        attachStrip.isHidden = true
        field.placeholderAttributedString = placeholder("Ask prominence-chan")
        field.font = .systemFont(ofSize: 14)
        field.textColor = Theme.text
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.lineBreakMode = .byTruncatingHead
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.init(1), for: .horizontal)
        field.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        regionChip.action = { [weak self] in self?.runTool(ToolBox.named("/region")!) }
        toolsChip.action = { [weak self] in self?.showTools() }
        sendButton.action = { [weak self] in self?.submit() }
        for v in [attachStrip, field, regionChip, toolsChip, sendButton] as [NSView] { inputRow.addArrangedSubview(v) }
        inputRow.orientation = .horizontal
        inputRow.alignment = .centerY
        inputRow.spacing = 2
        inputRow.setCustomSpacing(8, after: attachStrip)
        inputRow.setCustomSpacing(6, after: field)
        inputRow.setCustomSpacing(6, after: toolsChip)
        // right inset 12 = (orb - send) / 2: the send disc is concentric with the capsule's round end
        inputRow.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 12)
        inputRow.heightAnchor.constraint(equalToConstant: Theme.orb).isActive = true

        for v in [scrollHost, separator, inputRow] as [NSView] {
            stack.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func placeholder(_ s: String, size: CGFloat = 14) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size),
            .foregroundColor: Theme.placeholder,
            .paragraphStyle: p,
        ])
    }

    private func refreshInputState() {
        let hasContent = !field.stringValue.trimmingCharacters(in: .whitespaces).isEmpty || !attachments.isEmpty
        sendButton.enabled = hasContent
        if !attachments.isEmpty {
            field.placeholderAttributedString = placeholder("Ask about this…")
        } else if showRestoreHintThisOpen {
            field.placeholderAttributedString = placeholder(Self.restorePlaceholder, size: 12.5)
        } else {
            field.placeholderAttributedString = placeholder("Ask prominence-chan")
        }
    }

    /// Whether the owner is looking at the bottom of the chat (within a few points); updated as they scroll.
    private func notePinned() {
        if repositioning { return }
        let clip = scroll.contentView.bounds
        pinnedToBottom = doc.frame.height - clip.maxY < 30
    }

    private func resetSize() {
        chatWidth = Config.chatWidth
        stackWidth.constant = chatWidth
        tray.maxW = bubbleMax
        userScroll = nil
        reflowBubbles()
    }

    private func clearNotes() {
        guard !noteViews.isEmpty || entries.contains(where: { $0.isNote }) else { return }
        for v in noteViews { v.removeFromSuperview() }
        noteViews.removeAll()
        entries.removeAll { $0.isNote }
    }

    private func resize(dx: CGFloat, dy: CGFloat) {
        let leftSide = icon.orbFrame.midX > glassFrame.midX   // panel sits left of the orb: its left edge is the free one
        let vf = (NSScreen.screens.first { $0.frame.intersects(icon.panel.frame) } ?? NSScreen.main!).visibleFrame
        chatWidth = min(max(chatWidth + (leftSide ? -dx : dx), 280), min(900, vf.width - Theme.orb - 40))
        stackWidth.constant = chatWidth
        tray.maxW = bubbleMax
        let current = scrollHost.isHidden ? 0 : scrollHeight.constant
        userScroll = min(max(current - dy, 80), vf.height - Theme.orb - 60)  // the grip is at the bottom: down = taller
        reflowBubbles()
        reposition(scroll: false)
    }

    /// Rewrap every text bubble to the current width.
    private func reflowBubbles() {
        func walk(_ v: NSView) {
            if let t = v as? BubbleText { t.reflow(panelWidth: chatWidth) } else { v.subviews.forEach(walk) }
        }
        walk(bubbles)
    }

    /// Lay the panel out again. The newest message is scrolled into view only when the owner was already at the
    /// bottom (or `force`), so reading back up the chat isn't yanked down while the bot works.
    func reposition(scroll: Bool = true, force: Bool = false) {
        repositioning = true
        defer { repositioning = false }
        let hasBubbles = !bubbles.arrangedSubviews.isEmpty
        scrollHost.isHidden = !hasBubbles
        separator.isHidden = !hasBubbles
        let keepY = self.scroll.contentView.bounds.origin.y
        doc.layoutSubtreeIfNeeded()
        let docH = bubbles.fittingSize.height + 20
        scrollHeight.constant = hasBubbles ? (userScroll ?? min(docH, maxScroll)) : 0
        stack.layoutSubtreeIfNeeded()
        let h = stack.fittingSize.height
        let w = chatWidth
        let orb = icon.orbFrame
        let screen = NSScreen.screens.first { $0.frame.intersects(icon.panel.frame) } ?? NSScreen.main!
        let vf = screen.visibleFrame.intersects(orb) ? screen.visibleFrame : screen.frame
        let gap: CGFloat = 8
        var x = orb.midX > vf.midX ? orb.minX - gap - w : orb.maxX + gap
        x = min(max(x, vf.minX + 8), vf.maxX - w - 8)
        var y = orb.midY - Theme.orb / 2  // the input row is the orb stretched sideways: same height, same center
        if y + h > vf.maxY - 8 { y = vf.maxY - 8 - h }
        y = max(y, vf.minY + 8)
        glassFrame = NSRect(x: x, y: y, width: w, height: h)
        let m = Theme.shadowMargin
        panel.setFrame(glassFrame.union(orb).insetBy(dx: -m, dy: -m), display: false)
        root.layoutSubtreeIfNeeded()
        glass.contentFrame = local(glassFrame)
        applyMorph()
        updateFade(overflowing: hasBubbles && docH > scrollHeight.constant)
        let leftSide = icon.orbFrame.midX > glassFrame.midX
        grip.leftSide = leftSide
        grip.frame.origin = NSPoint(x: leftSide ? 0 : glassFrame.width - grip.frame.width, y: 0)
        grip.isHidden = !hasBubbles
        if force || (scroll && pinnedToBottom) {
            scrollToBottom()
            pinnedToBottom = true
        } else {
            // stay where the owner was reading
            let maxY = max(0, doc.frame.height - self.scroll.contentView.bounds.height)
            self.scroll.contentView.scroll(to: NSPoint(x: 0, y: min(keepY, maxY)))
            self.scroll.reflectScrolledClipView(self.scroll.contentView)
        }
    }

    private func local(_ r: NSRect) -> CGRect { r.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY) }

    /// Put the glass where the morph says: between the orb (0) and the panel (1). Content fades in late and out
    /// early, so the shape leads on the way out of the orb and trails on the way back in.
    private func applyMorph() {
        let v = openness
        let shape = CGRect.lerp(local(icon.orbFrame), local(glassFrame), v)
        glass.setShape(shape, radius: Theme.panelRadius)
        let c = min(1, max(0, (v - 0.35) / 0.45))
        glass.content.alphaValue = c * c * (3 - 2 * c)
        panel.updateClickThrough()
    }

    private func updateFade(overflowing: Bool) {
        guard let l = scrollHost.layer else { return }
        if overflowing {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fadeMask.frame = l.bounds
            let edge = NSNumber(value: Double(min(0.2, 34 / max(l.bounds.height, 1))))
            fadeMask.locations = [0, edge, 1]
            CATransaction.commit()
            l.mask = fadeMask
        } else {
            l.mask = nil
        }
    }

    private func scrollToBottom() {
        doc.layoutSubtreeIfNeeded()
        let y = max(0, doc.frame.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: open / collapse

    func toggle() {
        if isOpen { collapse(force: true) } else { open(key: true) }
    }

    func open(key: Bool) {
        IntroCallout.shared.dismiss()   // the first-run "i live here" bubble, if it's still up
        collapseTimer?.invalidate()
        unfocusTimer?.invalidate(); unfocusTimer = nil
        icon.setUnread(false)
        generation += 1
        let wasShown = isOpen
        if !wasShown {
            clearNotes()
            if Config.resizeReset == .onOpen { resetSize() }
            checkInactivityClear()
            if !showRestoreHintThisOpen && restoreHintRemaining > 0 && !savedEntries.isEmpty && entries.isEmpty {
                showRestoreHintThisOpen = true
                restoreHintRemaining -= 1
            } else if !entries.isEmpty {
                showRestoreHintThisOpen = false
            }
            refreshInputState()
        }
        lastOpenedAt = Date()
        shown = true
        if !wasShown && !morph.isRunning { openness = 0 }
        reposition()
        panel.alphaValue = 1
        // under the icon, so the panel slides out from behind the orb and the orb stays clickable
        // (order(.below, relativeTo:) can drop a nonactivating panel out of sight, so: front, then the icon over it)
        panel.orderFrontRegardless()
        icon.panel.orderFrontRegardless()
        if openness < 1 {
            morph.run(from: openness, to: 1, stiffness: 320, damping: 30, step: { [weak self] v in
                self?.openness = v
                self?.applyMorph()
            })
        }
        if key {
            panel.makeKey()
            panel.makeFirstResponder(field)
            if let editor = field.currentEditor() { editor.selectedRange = NSRange(location: field.stringValue.count, length: 0) }
        } else if Config.autoHideSeconds > 0 {
            scheduleUnfocusCollapse(after: Config.autoHideSeconds)
        }
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.handleOutsideFocusLoss()
            }
        }
        checkOnScreen(generation)
    }

    /// The panel has been seen open as far as AppKit is concerned (visible, key) while the window server showed
    /// nothing, until a relaunch. Not reproduced yet, so record what the window looked like when it happens.
    private func checkOnScreen(_ gen: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.generation == gen, self.shown, self.panel.isVisible else { return }
            let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(self.panel.windowNumber))
                        as? [[String: Any]])?.first
            if (info?[kCGWindowIsOnscreen as String] as? Bool) == true { return }
            log("chat open but not on screen: activeSpace=\(self.panel.isOnActiveSpace)"
                + " occluded=\(!self.panel.occlusionState.contains(.visible)) key=\(self.panel.isKeyWindow)"
                + " appHidden=\(NSApp.isHidden) appActive=\(NSApp.isActive) alpha=\(self.panel.alphaValue)"
                + " level=\(self.panel.level.rawValue) behavior=\(self.panel.collectionBehavior.rawValue)"
                + " frame=\(self.panel.frame) windows=\(NSApp.windows.count) server=\(info == nil ? "no window" : "ordered out")")
        }
    }

    func collapse(force: Bool = false) {
        if suppressCollapse && !force { return }
        collapseTimer?.invalidate()
        unfocusTimer?.invalidate(); unfocusTimer = nil
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        guard shown else { return }
        shown = false
        lastOpenedAt = Date()
        showRestoreHintThisOpen = false
        clearNotes()
        generation += 1
        let gen = generation
        guard panel.isVisible else { return }
        // shrink back into the orb, then hand off to it
        morph.run(from: openness, to: 0, easeIn: 0.2 * Double(max(openness, 0.3)), step: { [weak self] v in
            self?.openness = v
            self?.applyMorph()
        }, done: { [weak self] in
            guard let self, self.generation == gen else { return }
            self.panel.orderOut(nil)
            self.icon.view.absorb()
        })
    }

    /// Hide immediately (before a capture, so the panel is never in the shot).
    private func hideNow() {
        shown = false
        generation += 1
        morph.stop()
        openness = 0
        panel.orderOut(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        unfocusTimer?.invalidate(); unfocusTimer = nil
        // clicking into the panel can raise it; keep the orb on top so it stays clickable and the morph tucks under it
        icon.panel.orderFrontRegardless()
    }

    func windowDidResignKey(_ notification: Notification) {
        handleOutsideFocusLoss()
    }

    private func handleOutsideFocusLoss() {
        let secs = Config.autoHideSeconds
        if secs < 0 { return }   // never auto-hide
        if secs == 0 {
            DispatchQueue.main.async { if !self.panel.isKeyWindow { self.collapse() } }
        } else {
            scheduleUnfocusCollapse(after: secs)
        }
    }

    private func scheduleUnfocusCollapse(after delay: TimeInterval) {
        unfocusTimer?.invalidate()
        unfocusTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, self.isOpen, !self.panel.isKeyWindow else { return }
            let mouseInside = NSMouseInRect(NSEvent.mouseLocation, self.glassFrame, false)
            if !mouseInside && !self.suppressCollapse {
                self.collapse()
            } else {
                self.scheduleUnfocusCollapse(after: 5)
            }
        }
    }

    private func scheduleCollapse(after delay: TimeInterval) {
        collapseTimer?.invalidate()
        collapseTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, self.isOpen else { return }
            let mouseInside = NSMouseInRect(NSEvent.mouseLocation, self.glassFrame, false)
            if self.inflight == 0 && self.field.stringValue.isEmpty && self.attachments.isEmpty && !mouseInside
                && !self.suppressCollapse {
                self.collapse()
            } else {
                self.scheduleCollapse(after: 4)
            }
        }
    }

    func clear(saveForRestore: Bool = true) {
        if saveForRestore && !entries.isEmpty { savedEntries = entries.filter { !$0.isNote } }
        entries.removeAll()
        noteViews.removeAll()
        for v in bubbles.arrangedSubviews where v !== workingRow { v.removeFromSuperview() }
        if Config.resizeReset == .onNewConvo { resetSize() }
        if isOpen { reposition() }
    }

    private func checkInactivityClear(now: Date = Date()) {
        guard !isOpen, inflight == 0, !entries.isEmpty,
              let lastOpen = lastOpenedAt, let lastSent = lastMessageSentAt,
              now.timeIntervalSince(lastOpen) > Self.inactivityOpenThreshold,
              now.timeIntervalSince(lastSent) > Self.inactivitySendThreshold else { return }
        clear(saveForRestore: true)
        restoreHintRemaining = Self.restoreHintOpens
        showRestoreHintThisOpen = false
        refreshInputState()
    }

    private func restoreLastConversation() {
        guard !savedEntries.isEmpty else {
            note("no previous conversation to restore")
            return
        }
        let toRestore = savedEntries
        savedEntries = []
        restoreHintRemaining = 0
        showRestoreHintThisOpen = false
        if !entries.isEmpty { clear(saveForRestore: false) }
        pinnedToBottom = true
        for e in toRestore {
            addBubble(text: e.text, localImages: e.localImages, remoteImages: e.remoteImages,
                      files: e.files, fromUser: e.fromUser, isNote: e.isNote)
        }
        lastMessageSentAt = Date()
        refreshInputState()
        if isOpen { reposition(scroll: true, force: true) }
    }

    // MARK: input

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) { submit(); return true }
        if sel == #selector(NSResponder.cancelOperation(_:)) { collapse(force: true); return true }
        return false
    }

    func controlTextDidChange(_ obj: Notification) {
        collapseTimer?.invalidate()
        refreshInputState()
    }

    private func showTools() {
        let menu = NSMenu()
        for t in ToolBox.all {
            let item = NSMenuItem(title: t.title, action: #selector(toolPicked(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: nil)
            item.representedObject = t.id
            item.target = self
            if t.id == "region" {
                item.keyEquivalent = "r"
                item.keyEquivalentModifierMask = [.control, .option]
            }
            item.toolTip = t.slash
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let hint = NSMenuItem(title: "Type / in the box for these", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        suppressCollapse = true
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: toolsChip.bounds.maxY + 6), in: toolsChip)
        suppressCollapse = false
    }

    @objc private func toolPicked(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let t = ToolBox.all.first(where: { $0.id == id }) else { return }
        DispatchQueue.main.async { self.runTool(t) }
    }

    func runTool(_ t: OverlayTool) {
        let hides = t.id == "region" || t.id == "screen"
        suppressCollapse = true
        if hides { hideNow() }
        t.run { [weak self] result in
            guard let self else { return }
            self.suppressCollapse = false
            switch result {
            case .image(let a):
                self.attachments.append(a)
                self.refreshAttachments()
            case .text(let s):
                self.field.stringValue += s
                self.refreshInputState()
            case .error(let e):
                self.note(e)
            case .permission:
                self.permissionNote()
            case .cancelled:
                break
            }
            self.open(key: true)
        }
    }

    private func permissionNote() {
        UserDefaults.standard.set(true, forKey: "askedScreen")
        note("i need Screen Recording for that. the setup panel has the switch (right-click my icon → Setup)")
        SetupController.shared.show()
    }

    private func refreshAttachments() {
        for v in attachStrip.arrangedSubviews { v.removeFromSuperview() }
        for (i, a) in attachments.enumerated() {
            let chip = ThumbChip(image: a.image, label: a.label) { [weak self] in self?.removeAttachment(i) }
            attachStrip.addArrangedSubview(chip)
        }
        attachStrip.isHidden = attachments.isEmpty
        refreshInputState()
        if isOpen { reposition() }
    }

    private func removeAttachment(_ i: Int) {
        if attachments.indices.contains(i) { attachments.remove(at: i) }
        refreshAttachments()
    }

    func uitestAttach(_ a: Attachment, text: String) {
        attachments.append(a)
        refreshAttachments()
        field.stringValue = text
        refreshInputState()
    }

    private func submit() {
        var text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("/") {
            let word = String(text.split(separator: " ").first ?? "").lowercased()
            if word == "/clear" { field.stringValue = ""; refreshInputState(); clear(); return }
            if word == "/restore" { field.stringValue = ""; refreshInputState(); restoreLastConversation(); return }
            if let t = ToolBox.named(word) {
                field.stringValue = String(text.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)
                refreshInputState()
                runTool(t)
                return
            }
        }
        if text.isEmpty && attachments.isEmpty { return }
        let imgs = attachments
        attachments = []
        showRestoreHintThisOpen = false
        restoreHintRemaining = 0
        refreshAttachments()
        field.stringValue = ""
        refreshInputState()
        pinnedToBottom = true  // sending a message always shows the bottom
        lastMessageSentAt = Date()
        addBubble(text: text, localImages: imgs.map(\.image), fromUser: true)
        if text.isEmpty { text = "" }
        send(text: text, pngs: imgs.map(\.png))
    }

    /// Also used by the self-test: send exactly like the box does.
    func send(text: String, pngs: [Data], finished: (() -> Void)? = nil) {
        lastMessageSentAt = Date()
        inflight += 1
        let key = tray.add(title: text.isEmpty ? "screenshot" : text)
        Task { @MainActor in
            do {
                try await client.ask(text: text, images: pngs, onStarted: { [weak self] id in
                    self?.tray.started(key, id: id)
                }, onWorking: { [weak self] w in
                    guard let self, let w else { return }
                    // no live activity line: a task just shows queued or thinking
                    self.tray.update(key, line: w == "queued" ? w : "")
                }, onMessage: { [weak self] m in self?.receive(m) })
            } catch {
                self.note("couldnt reach the bot: \(error.localizedDescription)")
            }
            self.inflight -= 1
            self.tray.remove(key)
            if self.inflight == 0 {
                if self.isOpen { self.scheduleCollapse(after: 10) }
            }
            finished?()
        }
    }

    private func receive(_ m: BotMessage) {
        if !m.id.isEmpty {
            if seen.contains(m.id) { return }
            seen.insert(m.id)
        }
        addBubble(text: m.text, remoteImages: m.images.compactMap(URL.init(string:)), files: m.files, fromUser: false)
        if !isOpen {
            open(key: false)  // peek: show the reply without taking focus
            icon.setUnread(false)
        }
        scheduleCollapse(after: min(12 + Double(m.text.count) / 20, 45))
    }

    // MARK: bubbles

    private func note(_ s: String) {
        addBubble(text: s, fromUser: false, isNote: true)
        if !isOpen { open(key: false) }
    }

    private var uitestKey: Int?
    func uitestWorking(_ label: String?) {
        if let k = uitestKey { tray.remove(k); uitestKey = nil }
        if let label { uitestKey = tray.add(title: "test"); tray.update(uitestKey!, line: label) }
    }
    /// Freeze the open/close morph at `v` (0 = orb, 1 = panel), for screenshots of the in-between shape.
    func uitestFreeze(_ v: CGFloat) {
        suppressCollapse = true
        if !isOpen { open(key: false) }
        morph.stop(); openness = v; applyMorph()
    }

    /// The task tray lives at the bottom of the bubbles while anything runs (one bubble per task, or the
    /// "N tasks running" header once there are several).
    private func trayChanged() {
        icon.setWorking(!tray.isEmpty)
        if tray.isEmpty {
            workingRow?.removeFromSuperview()
            workingRow = nil
        } else if workingRow == nil {
            workingRow = tray
            bubbles.addArrangedSubview(tray)
            pinTrayWidth()
            fadeIn(tray)
        } else if bubbles.arrangedSubviews.last !== tray {  // keep it at the bottom
            bubbles.removeArrangedSubview(tray)
            bubbles.addArrangedSubview(tray)
            pinTrayWidth()
        }
        if isOpen { reposition() }
    }

    /// One width constraint for the tray, replaced (not added to) each time it's put back in the bubbles: moving it
    /// to the bottom keeps it in the view tree, so the old constraint would otherwise stay and they'd pile up.
    private func pinTrayWidth() {
        trayWidth?.isActive = false
        trayWidth = tray.widthAnchor.constraint(equalTo: bubbles.widthAnchor)
        trayWidth?.isActive = true
    }

    private func fadeIn(_ v: NSView) {
        v.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            v.animator().alphaValue = 1
        }
    }

    func addBubble(text: String, localImages: [NSImage] = [], remoteImages: [URL] = [], files: [BotFile] = [],
                   fromUser: Bool, isNote: Bool = false) {
        entries.append(ChatEntry(text: text, localImages: localImages, remoteImages: remoteImages,
                                 files: files, fromUser: fromUser, isNote: isNote))
        if entries.count > 80 { entries.removeFirst(entries.count - 80) }
        var shown = text
        for f in files { shown += (shown.isEmpty ? "" : "\n") + "[\(f.name)](\(f.url))" }
        var rows: [NSView] = []
        for img in localImages {
            let iv = RoundedImage(radius: 10)
            iv.image = img
            sizeImage(iv, img.size, maxW: 168, maxH: 120)
            rows.append(align(iv, right: fromUser))
        }
        for url in remoteImages {
            let iv = RoundedImage(radius: 10)
            iv.url = url
            let w = sizeImage(iv, NSSize(width: 240, height: 135), maxW: bubbleMax, maxH: 260)
            rows.append(align(iv, right: fromUser))
            Task { @MainActor [weak self] in
                guard let res = try? await URLSession.shared.data(from: url), let img = NSImage(data: res.0) else { return }
                iv.image = img
                NSLayoutConstraint.deactivate(w)
                self?.sizeImage(iv, img.size, maxW: self?.bubbleMax ?? 256, maxH: 260)
                if self?.isOpen == true { self?.reposition() }
            }
        }
        if !shown.isEmpty {
            let row = isNote ? noteRow(shown) : textRow(shown, fromUser: fromUser)
            if isNote { noteViews.append(row) }
            rows.append(row)
        }
        for row in rows {
            if let wr = workingRow { bubbles.insertArrangedSubview(row, at: bubbles.arrangedSubviews.firstIndex(of: wr) ?? 0) }
            else { bubbles.addArrangedSubview(row) }
            row.widthAnchor.constraint(equalTo: bubbles.widthAnchor).isActive = true
            if rows.count > 1 && row !== rows.last { bubbles.setCustomSpacing(3, after: row) }
            fadeIn(row)
        }
        while bubbles.arrangedSubviews.count > 80 { bubbles.arrangedSubviews.first?.removeFromSuperview() }
        if isOpen { reposition() }
    }

    private func align(_ v: NSView, right: Bool) -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let row = NSStackView(views: right ? [spacer, v] : [v, spacer])
        row.orientation = .horizontal
        row.spacing = 0
        row.alignment = .top
        return row
    }

    private func label(_ attr: NSAttributedString, maxW: CGFloat, onAccent: Bool = false) -> NSView {
        let t = BubbleText(attr, maxW: maxW, onAccent: onAccent)
        t.inset = chatWidth - maxW
        return t
    }

    private func textRow(_ s: String, fromUser: Bool) -> NSView {
        let attr = Markdown.render(s, color: fromUser ? Theme.onAccent : Theme.text, size: 13, onAccent: fromUser)
        let bubble = FillView(fill: fromUser ? Theme.userBubble : Theme.botBubble, radius: Theme.bubbleRadius)
        let l = label(attr, maxW: bubbleMax - 24, onAccent: fromUser)
        bubble.addSubview(l)
        l.pin(to: bubble, NSEdgeInsets(top: 7, left: 12, bottom: 8, right: 12))
        return align(bubble, right: fromUser)
    }

    private func noteRow(_ s: String) -> NSView {
        let icon = NSImageView(image: Theme.symbol("exclamationmark.circle", size: 12, weight: .medium)!)
        icon.contentTintColor = Theme.secondary
        icon.imageScaling = .scaleProportionallyDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        let iconBox = NSView()
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(icon)
        NSLayoutConstraint.activate([
            iconBox.widthAnchor.constraint(equalToConstant: 13),
            iconBox.heightAnchor.constraint(equalToConstant: 16),
            icon.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor, constant: -0.5),
            icon.widthAnchor.constraint(equalToConstant: 12),
            icon.heightAnchor.constraint(equalToConstant: 12),
        ])
        let l = label(Markdown.render(s, color: Theme.secondary, size: 12, onAccent: false), maxW: chatWidth - 48)
        let row = NSStackView(views: [iconBox, l])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
        return align(row, right: false)
    }

    @discardableResult
    private func sizeImage(_ iv: NSView, _ size: NSSize, maxW: CGFloat, maxH: CGFloat) -> [NSLayoutConstraint] {
        let aspect = size.height / max(size.width, 1)
        var w = min(maxW, max(size.width, 48))
        var h = w * aspect
        if h > maxH { h = maxH; w = max(48, h / max(aspect, 0.01)) }
        let cs = [iv.widthAnchor.constraint(equalToConstant: w), iv.heightAnchor.constraint(equalToConstant: max(h, 32))]
        NSLayoutConstraint.activate(cs)
        return cs
    }
}

/// Discord-flavoured markdown for bubbles: **bold**, *italic*, `code`, links, ``` blocks, - lists, # headings,
/// -# subtext and > quotes, set in SF Pro with a little line spacing.
enum Markdown {
    static func render(_ s: String, color: NSColor, size: CGFloat, onAccent: Bool) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let codeBG: NSColor = onAccent ? Theme.onAccent.withAlphaComponent(0.14) : Theme.codeFill
        let linkColor: NSColor = onAccent ? Theme.onAccent : Theme.accentText
        var lines = s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
        var inCode = false
        var pendingGap = false

        func newline(gap: CGFloat) {
            guard out.length > 0 else { return }
            out.append(NSAttributedString(string: "\n"))
            if gap > 0 {
                // widen the space under the paragraph that just ended
                var r = NSRange(location: 0, length: 0)
                let idx = max(0, out.length - 2)
                if let p = out.attribute(.paragraphStyle, at: idx, effectiveRange: &r) as? NSParagraphStyle,
                   let m = p.mutableCopy() as? NSMutableParagraphStyle {
                    m.paragraphSpacing = gap
                    out.addAttribute(.paragraphStyle, value: m, range: r)
                }
            }
        }

        for raw in lines {
            if raw.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inCode.toggle()
                continue
            }
            if inCode {
                newline(gap: pendingGap ? 6 : 0); pendingGap = false
                let p = Theme.paragraph(size - 1.5)
                p.lineSpacing = 1
                p.headIndent = 4; p.firstLineHeadIndent = 4
                out.append(NSAttributedString(string: raw.isEmpty ? " " : raw, attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: size - 1.5, weight: .regular), .foregroundColor: color,
                    .backgroundColor: codeBG, .paragraphStyle: p]))
                continue
            }
            var line = raw
            if line.trimmingCharacters(in: .whitespaces).isEmpty { pendingGap = true; continue }
            newline(gap: pendingGap ? 6 : 0); pendingGap = false
            var lineSize = size
            var lineColor = color
            var weight: NSFont.Weight = .regular
            let p = Theme.paragraph(size)
            if line.hasPrefix("-# ") {
                line = String(line.dropFirst(3)); lineSize = size - 2; lineColor = onAccent ? Theme.onAccent.withAlphaComponent(0.7) : Theme.secondary
            } else if let m = line.range(of: #"^#{1,3} "#, options: .regularExpression) {
                line = String(line[m.upperBound...]); weight = .semibold; lineSize = size + 1
            } else if let m = line.range(of: #"^\s*[-*•] "#, options: .regularExpression) {
                let depth = CGFloat(line[..<m.lowerBound].count + line[m].prefix { $0 == " " }.count) / 2
                line = "•\t" + line[m.upperBound...]
                let indent = 14 + depth * 12
                p.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
                p.defaultTabInterval = indent
                p.firstLineHeadIndent = depth * 12
                p.headIndent = indent
            } else if let m = line.range(of: #"^\s*\d+[.)] "#, options: .regularExpression) {
                let num = line[m].trimmingCharacters(in: .whitespaces)
                line = num + "\t" + line[m.upperBound...]
                p.tabStops = [NSTextTab(textAlignment: .left, location: 18)]
                p.headIndent = 18
            } else if line.hasPrefix("> ") {
                line = String(line.dropFirst(2)); lineColor = onAccent ? Theme.onAccent.withAlphaComponent(0.75) : Theme.secondary
                p.firstLineHeadIndent = 8; p.headIndent = 8
            }
            out.append(inline(line, color: lineColor, size: lineSize, weight: weight, para: p, codeBG: codeBG,
                              linkColor: linkColor))
        }
        return out
    }

    private static func inline(_ s: String, color: NSColor, size: CGFloat, weight: NSFont.Weight,
                               para: NSParagraphStyle, codeBG: NSColor, linkColor: NSColor) -> NSAttributedString {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let plain: [NSAttributedString.Key: Any] = [.font: base, .foregroundColor: color, .paragraphStyle: para]
        var opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        opts.failurePolicy = .returnPartiallyParsedIfPossible
        // Discord's __underline__ and ~~strike~~ are close enough to what the parser does; spoilers stay plain text
        guard let a = try? AttributedString(markdown: s, options: opts) else {
            return NSAttributedString(string: s, attributes: plain)
        }
        let out = NSMutableAttributedString()
        for run in a.runs {
            let piece = String(a[run.range].characters)
            var font = base
            let intent = run.inlinePresentationIntent ?? []
            var attrs = plain
            if intent.contains(.code) {
                font = .monospacedSystemFont(ofSize: size - 1.5, weight: .regular)
                attrs[.backgroundColor] = codeBG
            }
            var traits: NSFontDescriptor.SymbolicTraits = []
            if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if intent.contains(.emphasized) { traits.insert(.italic) }
            if !traits.isEmpty {
                if traits == [.bold] && !intent.contains(.code) {
                    font = .systemFont(ofSize: size, weight: .semibold)
                } else if let f = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) {
                    font = f
                }
            }
            attrs[.font] = font
            if let link = run.link {
                attrs[.link] = link
                attrs[.foregroundColor] = linkColor
                attrs[.underlineStyle] = 0
                attrs[.cursor] = NSCursor.pointingHand
            }
            if intent.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            out.append(NSAttributedString(string: piece, attributes: attrs))
        }
        return out
    }
}
