import AppKit

/// A soft accent dot that breathes while a task runs (the spinner for task bubbles).
private final class PulseDot: NSView {
    private let dot = CALayer()
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 8, height: 8))
        wantsLayer = true
        dot.frame = CGRect(x: 0, y: 0, width: 8, height: 8)
        dot.cornerRadius = 4
        layer?.addSublayer(dot)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 8), heightAnchor.constraint(equalToConstant: 8)])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { dot.backgroundColor = Theme.accentText.cgColor }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, dot.animation(forKey: "pulse") == nil else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0.25
        a.duration = 0.75
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.add(a, forKey: "pulse")
    }
}

/// Rounded bubble background that follows light/dark.
private final class TrayBubble: NSView {
    var onClick: (() -> Void)?
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Theme.bubbleRadius
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Theme.botBubble.cgColor }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { if onClick == nil { super.mouseDown(with: e) } }
    override func mouseUp(with e: NSEvent) {
        guard let onClick else { return super.mouseUp(with: e) }
        if bounds.contains(convert(e.locationInWindow, from: nil)) { onClick() }
    }
    override func resetCursorRects() { if onClick != nil { addCursorRect(bounds, cursor: .pointingHand) } }
}

/// One task: [pulse] [one line of what she's doing] [stop], in a bubble that hugs its text.
private final class TaskRow: NSStackView {
    let label = NSTextField(labelWithString: "")
    let stop = ChipButton(symbol: "stop.fill", size: 8.5, tip: "Stop this one")
    private let bubble = TrayBubble()
    private var labelMax: NSLayoutConstraint!
    /// The widest the row may be (the panel's bubble width); follows a panel resize.
    var maxW: CGFloat { didSet { labelMax.constant = maxW - 62 } }
    init(maxW: CGFloat) {
        self.maxW = maxW
        super.init(frame: .zero)
        let pulse = PulseDot()
        label.font = .systemFont(ofSize: 12)
        label.textColor = Theme.secondary
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.usesSingleLineMode = true
        label.setContentCompressionResistancePriority(.init(10), for: .horizontal)
        labelMax = label.widthAnchor.constraint(lessThanOrEqualToConstant: maxW - 62)
        labelMax.isActive = true
        let inner = NSStackView(views: [pulse, label, stop])
        inner.orientation = .horizontal
        inner.alignment = .centerY
        inner.spacing = 7
        inner.setCustomSpacing(2, after: label)
        bubble.addSubview(inner)
        inner.pin(to: bubble, NSEdgeInsets(top: 3, left: 11, bottom: 3, right: 4))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        addArrangedSubview(bubble)
        addArrangedSubview(spacer)
        orientation = .horizontal
        alignment = .centerY
        spacing = 0
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(title: String?, line: String) {
        if let title {  // in the expanded list: what was asked, then what she's doing about it
            let s = NSMutableAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                                                                          .foregroundColor: Theme.text])
            s.append(NSAttributedString(string: "  " + line, attributes: [.font: NSFont.systemFont(ofSize: 12),
                                                                          .foregroundColor: Theme.secondary]))
            label.attributedStringValue = s
        } else {
            label.stringValue = line
        }
        label.toolTip = (title.map { $0 + "\n" } ?? "") + line
    }
}

/// The running tasks under the chat: one bubble with a live line per task, and once there's more than one, a
/// "N tasks running" header that expands into the list (one line each, with its own stop) and folds back.
final class TaskTray: NSStackView {
    struct Item {
        let key: Int
        var serverId: String?
        var title: String
        var line: String
        var stopping = false
    }
    private(set) var items: [Item] = []
    var onStop: (Item) -> Void = { _ in }
    var onChange: () -> Void = {}
    private var nextKey = 0
    private var expanded = false
    private var rows: [Int: TaskRow] = [:]
    private let header = NSStackView()
    private let headerBubble = TrayBubble()
    private let headerLabel = NSTextField(labelWithString: "")
    private let chevron = NSImageView()
    /// The panel's bubble width: the rows truncate their line to it. Set again when the panel is resized.
    var maxW: CGFloat { didSet { if maxW != oldValue { rows.values.forEach { $0.maxW = maxW } } } }
    private var shape = ""

    init(maxW: CGFloat) {
        self.maxW = maxW
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 4
        translatesAutoresizingMaskIntoConstraints = false
        headerLabel.font = .systemFont(ofSize: 12, weight: .medium)
        headerLabel.textColor = Theme.secondary
        chevron.imageScaling = .scaleNone
        chevron.contentTintColor = Theme.secondary
        let inner = NSStackView(views: [PulseDot(), headerLabel, chevron])
        inner.orientation = .horizontal
        inner.alignment = .centerY
        inner.spacing = 7
        headerBubble.addSubview(inner)
        inner.pin(to: headerBubble, NSEdgeInsets(top: 8, left: 11, bottom: 8, right: 11))
        headerBubble.onClick = { [weak self] in self?.toggle() }
        headerBubble.setAccessibilityRole(.button)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        header.setViews([headerBubble, spacer], in: .leading)
        header.orientation = .horizontal
        header.spacing = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    var isEmpty: Bool { items.isEmpty }

    @discardableResult
    func add(title: String) -> Int {
        nextKey += 1
        let t = title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        items.append(Item(key: nextKey, serverId: nil, title: t.isEmpty ? "screenshot" : t, line: "sending"))
        refresh()
        return nextKey
    }

    func started(_ key: Int, id: String) {
        guard let i = items.firstIndex(where: { $0.key == key }) else { return }
        items[i].serverId = id
        if items[i].line == "sending" { items[i].line = "thinking" }
        refresh()
    }

    func update(_ key: Int, line: String) {
        guard let i = items.firstIndex(where: { $0.key == key }), !items[i].stopping else { return }
        let l = line.isEmpty ? "thinking" : line
        guard items[i].line != l else { return }
        items[i].line = l
        refresh()
    }

    func remove(_ key: Int) {
        items.removeAll { $0.key == key }
        rows[key]?.removeFromSuperview()
        rows[key] = nil
        refresh()
    }

    private func stop(_ key: Int) {
        guard let i = items.firstIndex(where: { $0.key == key }), !items[i].stopping else { return }
        items[i].stopping = true
        items[i].line = "stopping…"
        refresh()
        onStop(items[i])
    }

    private func toggle() {
        expanded.toggle()
        refresh()
    }

    private func row(for it: Item) -> TaskRow {
        if let r = rows[it.key] { return r }
        let r = TaskRow(maxW: maxW)
        let key = it.key
        r.stop.action = { [weak self] in self?.stop(key) }
        rows[it.key] = r
        return r
    }

    /// Update the lines in place; re-lay out only when the shape changes (count, expanded), then tell the panel.
    private func refresh() {
        let many = items.count > 1
        let n = items.count
        headerLabel.stringValue = "\(n) task\(n == 1 ? "" : "s") running"
        chevron.image = Theme.symbol(expanded ? "chevron.down" : "chevron.right", size: 9, weight: .semibold)
        headerBubble.toolTip = expanded ? "Hide the details" : "Show each one"
        for it in items { row(for: it).show(title: many ? it.title : nil, line: it.line) }
        let newShape = many ? (expanded ? "list:" + items.map { String($0.key) }.joined(separator: ",") : "folded")
                            : (items.first.map { "one:\($0.key)" } ?? "none")
        guard newShape != shape else { return }
        shape = newShape
        for v in arrangedSubviews { removeArrangedSubview(v); v.removeFromSuperview() }
        var views: [NSView] = []
        if many {
            views.append(header)
            if expanded { views += items.map { row(for: $0) } }
        } else if let it = items.first {
            views.append(row(for: it))
        }
        for v in views {
            addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        onChange()
    }
}
