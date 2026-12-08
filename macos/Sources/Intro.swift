import AppKit
import QuartzCore

/// The one-time intro after the first setup's Done: a small glass speech bubble beside the icon ("hey! i live here")
/// with its tail pointing at the orb. The bubble is the orb stretched into a capsule (same 48pt height, same glass,
/// hairline, rim and shadow), centered on the orb's height, on whichever side has room. It fades in, fades out by
/// itself after a few seconds, and goes away at once when the icon (the click still opens the chat, as always) or the
/// bubble is clicked. Shown once (`introShown`).
final class IntroCallout {
    static let shared = IntroCallout()
    static let key = "introShown"
    static var seen: Bool { UserDefaults.standard.bool(forKey: key) }

    private var panel: FloatingPanel?
    private var view: CalloutView?
    private weak var icon: IconController?
    private var timer: Timer?
    private var moved: NSObjectProtocol?
    var isShown: Bool { panel?.isVisible == true && view != nil }

    /// `persist` false for `--uitest` (it shares the app's defaults); `hold` keeps it up (no auto fade).
    func show(near icon: IconController, persist: Bool = true, hold: Bool = false) {
        if persist { UserDefaults.standard.set(true, forKey: Self.key) }
        self.icon = icon
        let v = CalloutView(title: "hey! i live here", detail: "click me or press ⌃⌥Space")
        let p = FloatingPanel(rect: NSRect(origin: .zero, size: v.frame.size))
        p.hasShadow = false
        p.contentView = v
        p.hitShape = { [weak v] q in v?.bubbleContains(q) ?? false }
        v.onClick = { [weak self] in self?.dismiss() }
        panel = p
        view = v
        place()
        p.alphaValue = 0
        p.orderFrontRegardless()
        icon.panel.orderFrontRegardless()  // the orb stays on top of the bubble's shadow padding
        // a gentle fade with a few points of drift toward the orb, eased, no spring
        if let l = v.layer {
            let a = CABasicAnimation(keyPath: "sublayerTransform")
            a.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(v.pointsRight ? -6 : 6, 0, 0))
            a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            a.duration = 0.45
            a.timingFunction = Motion.ease
            l.add(a, forKey: "appear")
        }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.4; p.animator().alphaValue = 1 }
        moved = NotificationCenter.default.addObserver(forName: .iconMoved, object: nil, queue: .main) { [weak self] _ in
            self?.place()
        }
        timer?.invalidate()
        if !hold {
            let t = Timer(timeInterval: 9, repeats: false) { [weak self] _ in self?.dismiss() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    /// Fade out (no-op if it isn't up).
    func dismiss() {
        timer?.invalidate(); timer = nil
        if let moved { NotificationCenter.default.removeObserver(moved) }
        moved = nil
        guard let p = panel else { return }
        panel = nil
        view = nil
        p.hitShape = { _ in false }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; p.animator().alphaValue = 0 }) { p.orderOut(nil) }
    }

    /// Beside the orb, vertically centered on it, tail toward it: on the orb's left when it sits on the right half of
    /// its screen (or there's no room on the right), else on its right.
    private func place() {
        guard let p = panel, let v = view, let icon else { return }
        let orb = icon.orbFrame
        let screen = NSScreen.screens.first { $0.frame.intersects(orb) } ?? NSScreen.main
        let sf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let need = v.bubbleSize.width + CalloutView.tail + CalloutView.gap
        let roomLeft = orb.minX - sf.minX, roomRight = sf.maxX - orb.maxX
        let left = (orb.midX > sf.midX && roomLeft >= need) || roomRight < need
        v.pointsRight = left
        let m = CalloutView.margin
        let x = left ? orb.minX - CalloutView.gap - CalloutView.tail - v.bubbleSize.width - m
                     : orb.maxX + CalloutView.gap - m
        p.setFrameOrigin(NSPoint(x: x, y: orb.midY - v.frame.height / 2))
        p.updateClickThrough()
    }
}

/// The bubble: a 48pt glass capsule with a soft tail out of one round end, drawn as one outline so the vibrancy, the
/// hairline, the lit rim and the shadow all follow the tail too.
final class CalloutView: NSView {
    static let height: CGFloat = Theme.orb
    static let tail: CGFloat = 10     // how far the tail reaches past the capsule's round end
    static let gap: CGFloat = 6       // tail tip to the orb's edge
    static let margin = Theme.shadowMargin
    var onClick: () -> Void = {}
    /// Tail on the right (bubble left of the orb) or on the left.
    var pointsRight = true { didSet { if pointsRight != oldValue { layoutShape() } } }
    let bubbleSize: NSSize

    private let effect = NSVisualEffectView()
    private let keyShadow = CALayer(), contactShadow = CALayer()
    private let inside = CALayer(), outside = CALayer()     // clip to the shape / to everything but the shape
    private let insideMask = CAShapeLayer(), outsideMask = CAShapeLayer()
    private let rim = CAGradientLayer(), rimMask = CAShapeLayer()
    private let hairline = CAShapeLayer()
    private let titleLabel: NSTextField, detailLabel: NSTextField
    private var path = CGMutablePath()

    init(title: String, detail: String) {
        titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = Theme.text
        detailLabel = NSTextField(labelWithString: detail)
        detailLabel.font = .systemFont(ofSize: 11.5)
        detailLabel.textColor = Theme.secondary
        let tw = ceil(max(titleLabel.intrinsicContentSize.width, detailLabel.intrinsicContentSize.width))
        bubbleSize = NSSize(width: tw + 2 * 20, height: Self.height)
        let m = Self.margin
        super.init(frame: NSRect(x: 0, y: 0, width: bubbleSize.width + Self.tail + 2 * m, height: Self.height + 2 * m))
        wantsLayer = true
        layer?.masksToBounds = false
        for l in [keyShadow, contactShadow] {
            l.shadowColor = NSColor.black.cgColor
            l.frame = bounds
            let cut = CAShapeLayer(); cut.fillRule = .evenOdd
            l.mask = cut
            layer?.addSublayer(l)
        }
        effect.material = Theme.material
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.frame = bounds
        effect.autoresizingMask = [.width, .height]
        addSubview(effect)
        for t in [titleLabel, detailLabel] { t.translatesAutoresizingMaskIntoConstraints = true; effect.addSubview(t) }
        for (c, mk) in [(inside, insideMask), (outside, outsideMask)] {
            c.frame = bounds
            c.zPosition = 100
            c.mask = mk
            layer?.addSublayer(c)
        }
        outsideMask.fillRule = .evenOdd
        rim.frame = bounds
        rim.locations = [0, 0.5, 1]
        rim.startPoint = CGPoint(x: 0.5, y: 1)
        rim.endPoint = CGPoint(x: 0.5, y: 0)
        rimMask.fillColor = nil
        rimMask.strokeColor = NSColor.black.cgColor
        rimMask.lineWidth = 2      // half of it lands inside the shape: a 1pt inner rim
        rim.mask = rimMask
        inside.addSublayer(rim)
        hairline.fillColor = nil
        setAccessibilityRole(.button)
        setAccessibilityLabel(title + ", " + detail)
        layoutShape()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var bubbleRect: CGRect {
        let m = Self.margin
        return CGRect(x: m + (pointsRight ? 0 : Self.tail), y: m, width: bubbleSize.width, height: bubbleSize.height)
    }

    /// Capsule plus tail as one outline. The tail leaves the round end tangentially (at 45° above and below the
    /// axis), narrows along two curves and ends in a small rounded tip on the axis.
    static func outline(_ b: CGRect, right: Bool) -> CGMutablePath {
        let r = b.height / 2, cy = b.midY
        let p = CGMutablePath()
        // built with the tail on the right, then mirrored about the bubble's center if needed
        let cl = CGPoint(x: b.minX + r, y: cy), cr = CGPoint(x: b.maxX - r, y: cy)
        let a = CGFloat.pi / 4, k = CGFloat(0.7071)
        let top = CGPoint(x: cr.x + r * k, y: cy + r * k), bot = CGPoint(x: cr.x + r * k, y: cy - r * k)
        let tip = CGPoint(x: b.maxX + tail, y: cy)
        p.move(to: CGPoint(x: cl.x, y: b.maxY))
        p.addLine(to: CGPoint(x: cr.x, y: b.maxY))
        p.addArc(center: cr, radius: r, startAngle: .pi / 2, endAngle: a, clockwise: true)
        // leave the circle along its tangent (down-right), arrive at the tip almost level
        p.addCurve(to: CGPoint(x: tip.x - 2.6, y: cy + 2.0),
                   control1: CGPoint(x: top.x + 5 * k, y: top.y - 5 * k),
                   control2: CGPoint(x: tip.x - 6.5, y: cy + 3.0))
        p.addQuadCurve(to: CGPoint(x: tip.x - 2.6, y: cy - 2.0), control: CGPoint(x: tip.x + 0.3, y: cy))
        p.addCurve(to: bot,
                   control1: CGPoint(x: tip.x - 6.5, y: cy - 3.0),
                   control2: CGPoint(x: bot.x + 5 * k, y: bot.y + 5 * k))
        p.addArc(center: cr, radius: r, startAngle: -a, endAngle: -.pi / 2, clockwise: true)
        p.addLine(to: CGPoint(x: cl.x, y: b.minY))
        p.addArc(center: cl, radius: r, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: true)
        p.closeSubpath()
        if right { return p }
        // mirrored about the capsule's center: the tail comes out of its left end
        let q = CGMutablePath()
        q.addPath(p, transform: CGAffineTransform(translationX: b.maxX + b.minX, y: 0).scaledBy(x: -1, y: 1))
        return q
    }

    private func layoutShape() {
        let b = bubbleRect
        path = Self.outline(b, right: pointsRight)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // vibrancy clipped to the outline
        let sz = bounds.size
        let shape = path
        effect.maskImage = NSImage(size: sz, flipped: false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.addPath(shape); c.setFillColor(NSColor.black.cgColor); c.fillPath()
            return true
        }
        insideMask.path = path
        let cut = CGMutablePath()
        cut.addRect(bounds.insetBy(dx: -80, dy: -80))
        cut.addPath(path)
        outsideMask.path = cut
        for l in [keyShadow, contactShadow] {
            l.shadowPath = path
            (l.mask as? CAShapeLayer)?.path = cut
        }
        rimMask.path = path
        hairline.path = path
        CATransaction.commit()
        // text: left-aligned in the capsule, the two lines centered on its height
        let pad: CGFloat = 20
        let th = titleLabel.intrinsicContentSize.height, dh = detailLabel.intrinsicContentSize.height
        let gap: CGFloat = 0
        let total = th + dh + gap
        let y0 = b.midY - total / 2
        titleLabel.frame = NSRect(x: b.minX + pad, y: y0 + dh + gap, width: b.width - 2 * pad + 8, height: th)
        detailLabel.frame = NSRect(x: b.minX + pad, y: y0, width: b.width - 2 * pad + 8, height: dh)
        updateColors()
    }

    /// Light: hairline just outside the shape, white rim on the edge; dark: hairline on the edge, dim rim inside
    /// (as `GlassView`).
    private func updateColors() {
        let dark = Theme.isDark(self)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hairline.removeFromSuperlayer()
        (dark ? inside : outside).addSublayer(hairline)
        hairline.frame = bounds
        hairline.lineWidth = (window?.backingScaleFactor ?? 2) > 1 ? 1 : 2   // half shows on the chosen side
        hairline.strokeColor = Theme.cg(Theme.hairline, in: self)
        rim.colors = [Theme.cg(Theme.rimTop, in: self), Theme.cg(Theme.rimMid, in: self), Theme.cg(Theme.rimBottom, in: self)]
        let k = Theme.Shadow.key(dark: dark), c = Theme.Shadow.contact(dark: dark)
        keyShadow.shadowRadius = k.radius
        keyShadow.shadowOffset = CGSize(width: 0, height: k.offset)
        keyShadow.shadowOpacity = k.opacity
        contactShadow.shadowRadius = c.radius
        contactShadow.shadowOffset = CGSize(width: 0, height: c.offset)
        contactShadow.shadowOpacity = c.opacity
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateColors() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateColors() }

    /// `p` in this view's coordinates.
    func bubbleContains(_ p: NSPoint) -> Bool { path.contains(p) }
    override func hitTest(_ point: NSPoint) -> NSView? { bubbleContains(convert(point, from: superview)) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { onClick() }
}
