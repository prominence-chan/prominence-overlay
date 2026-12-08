import AppKit
import QuartzCore

/// The avatar orb that floats over everything. Drag to move (position is remembered), click to open the chat.
final class IconController {
    let panel: FloatingPanel
    let view: AvatarView
    var onClick: () -> Void = {}
    var onMenu: (NSEvent, NSView) -> Void = { _, _ in }

    init() {
        let side = Config.iconSize + 2 * AvatarView.pad
        panel = FloatingPanel(rect: NSRect(x: 0, y: 0, width: side, height: side))
        panel.hasShadow = false
        view = AvatarView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        panel.contentView = view
        view.controller = self
        panel.hitShape = { [weak view] p in view?.orbContains(p) ?? false }
        panel.onPointerInside = { [weak view] inside in view?.pointerInside(inside) }
        panel.setFrameOrigin(Self.savedOrigin() ?? Self.defaultOrigin())
        clampToScreen()
        panel.orderFrontRegardless()
        view.appear()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.clampToScreen() }
    }

    static func savedOrigin() -> NSPoint? {
        let d = UserDefaults.standard
        guard d.object(forKey: "iconX") != nil else { return nil }
        // the saved origin is the window's; shift it by the change in padding so the orb stays where it was
        // (before "iconPad" was saved: 20pt with "iconPadded", 4pt before the redesign)
        let saved = d.object(forKey: "iconPad") != nil ? d.double(forKey: "iconPad") : (d.bool(forKey: "iconPadded") ? 20 : 4)
        let shift = AvatarView.pad - saved
        return NSPoint(x: d.double(forKey: "iconX") - shift, y: d.double(forKey: "iconY") - shift)
    }

    /// Until it's dragged somewhere: the top-right corner of the main screen, just under the menu bar.
    static func defaultOrigin() -> NSPoint {
        let f = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let inset: CGFloat = 16
        return NSPoint(x: f.maxX - Config.iconSize - inset - AvatarView.pad,
                       y: f.maxY - Config.iconSize - inset - AvatarView.pad)
    }

    func savePosition() {
        UserDefaults.standard.set(panel.frame.origin.x, forKey: "iconX")
        UserDefaults.standard.set(panel.frame.origin.y, forKey: "iconY")
        UserDefaults.standard.set(true, forKey: "iconPadded")
        UserDefaults.standard.set(Double(AvatarView.pad), forKey: "iconPad")
    }

    func clampToScreen() {
        var f = panel.frame
        let screen = NSScreen.screens.first { $0.frame.intersects(f) } ?? NSScreen.main
        guard let vf = screen?.frame else { return }
        let p = AvatarView.pad - 2  // the transparent margin may hang off the edge; the avatar itself may not
        f.origin.x = min(max(f.origin.x, vf.minX - p), vf.maxX - f.width + p)
        f.origin.y = min(max(f.origin.y, vf.minY - p), vf.maxY - f.height + p)
        panel.setFrameOrigin(f.origin)
    }

    func setImage(_ img: NSImage) {
        Accent.update(from: img)
        view.setImage(img)
    }
    /// The orb in screen coordinates.
    var orbFrame: NSRect { panel.frame.insetBy(dx: AvatarView.pad, dy: AvatarView.pad) }
    func setWorking(_ on: Bool) { view.setWorking(on) }
    func setUnread(_ on: Bool) { view.setUnread(on) }
}

/// The icon: a small glass orb (the same `GlassView` as the chat panel, so same material, hairline, rim and shadow)
/// with the avatar seated in it inside a thin accent ring. It grows a hair on hover and dips a hair on press (about its
/// center); while the bot works the ring glows and a pulsing accent dot sits on the orb's edge (a still dot = unread).
final class AvatarView: NSView {
    weak var controller: IconController?
    static let pad: CGFloat = Theme.shadowMargin
    /// avatar inset inside the orb, and the ring's centerline radius offset from the avatar's edge
    static let inset: CGFloat = 4.5
    private let glass = GlassView(radius: Theme.orb / 2)
    private let halo = NSView()          // accent glow behind the orb while working
    private let face = NSView()          // avatar + ring, inside the glass
    private let badge = NSView()         // status dot, above the glass edge
    private let haloLayer = CALayer()
    private let imageLayer = CALayer()
    private let ring = CAShapeLayer()
    private let dot = CALayer()
    private let pulse = CALayer()
    private var downAt: NSPoint?
    private var originAt: NSPoint = .zero
    private var dragging = false
    private var hovering = false
    private var pressed = false
    private var working = false
    private var unread = false

    private var circle: CGRect { bounds.insetBy(dx: Self.pad, dy: Self.pad) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        let c = circle
        let d = c.width
        let local = CGRect(x: 0, y: 0, width: d, height: d)

        halo.frame = bounds
        halo.wantsLayer = true
        halo.layer?.masksToBounds = false
        haloLayer.frame = bounds
        haloLayer.shadowPath = CGPath(ellipseIn: c, transform: nil)
        haloLayer.shadowOffset = .zero
        haloLayer.shadowRadius = 10
        haloLayer.shadowOpacity = 0
        halo.layer?.addSublayer(haloLayer)
        addSubview(halo)

        glass.frame = bounds
        glass.setShape(c, radius: d / 2)
        glass.contentFrame = c
        addSubview(glass)
        face.frame = local
        face.wantsLayer = true
        glass.content.addSubview(face)

        let av = local.insetBy(dx: Self.inset, dy: Self.inset)
        imageLayer.frame = av
        imageLayer.cornerRadius = av.width / 2
        imageLayer.masksToBounds = true
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        face.layer?.addSublayer(imageLayer)
        // accent ring hugging the avatar, half a point of glass between them
        ring.path = CGPath(ellipseIn: av.insetBy(dx: -1.25, dy: -1.25), transform: nil)
        ring.fillColor = nil
        ring.lineWidth = 1.5
        face.layer?.addSublayer(ring)

        badge.frame = bounds
        badge.wantsLayer = true
        badge.layer?.masksToBounds = false
        addSubview(badge)
        // status dot on the orb's lower-right edge
        let ds: CGFloat = 12
        let r = d / 2, k = CGFloat(0.7071)
        let center = CGPoint(x: c.minX + r + r * k - 0.5, y: c.minY + r - r * k + 0.5)
        for l in [pulse, dot] {
            l.bounds = CGRect(x: 0, y: 0, width: ds, height: ds)
            l.position = center
            l.cornerRadius = ds / 2
            l.opacity = 0
            badge.layer?.addSublayer(l)
        }
        dot.borderWidth = 2

        recolor()
        applyRest(animated: false)
        setImage(Avatar.placeholder())
        toolTip = "prominence-chan  ⌃⌥Space"
        setAccessibilityRole(.button)
        setAccessibilityLabel("prominence-chan")
        NotificationCenter.default.addObserver(forName: .accentChanged, object: nil, queue: .main) { [weak self] _ in
            self?.recolor()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func recolor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let accent = Theme.cg(Theme.accent, in: self)
        ring.strokeColor = accent
        haloLayer.shadowColor = accent
        dot.backgroundColor = accent
        pulse.backgroundColor = accent
        dot.borderColor = Theme.cg(Theme.glassSolid, in: self)
        CATransaction.commit()
    }

    /// The transform everything rides on (hover, press, drag, appear, absorb): a pure scale about the orb's center.
    /// It goes on the root layer's `sublayerTransform`, so the window and the view keep their frames and only the
    /// drawing scales. AppKit parks a layer-backed view's anchorPoint at a corner, so the scale is conjugated by a
    /// translation to the orb's center (`Motion.scale(_:about:in:)`), which keeps the center fixed at every frame of
    /// the interpolation too (scale and its compensating translation are both linear in s).
    private func bodyTransform(_ s: CGFloat) -> CATransform3D {
        guard let l = layer else { return CATransform3DIdentity }
        return Motion.scale(s, about: CGPoint(x: bounds.midX, y: bounds.midY), in: l)
    }

    private func setBodyScale(_ s: CGFloat, animated: Bool, duration: CFTimeInterval) {
        guard let l = layer else { return }
        let m = NSValue(caTransform3D: bodyTransform(s))
        if animated {
            Motion.easeTo(l, "sublayerTransform", m, duration: duration)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            l.sublayerTransform = m.caTransform3DValue
            CATransaction.commit()
        }
    }

    /// Grow in from nothing the first time it shows.
    func appear() {
        guard let l = layer else { return }
        let target = l.sublayerTransform
        let small = bodyTransform(0.4)
        l.add(Motion.spring("sublayerTransform", from: NSValue(caTransform3D: small), to: NSValue(caTransform3D: target),
                            stiffness: 260, damping: 15), forKey: "appear")
        let f = CABasicAnimation(keyPath: "opacity")
        f.fromValue = 0; f.toValue = 1; f.duration = 0.2
        l.add(f, forKey: "fade")
    }

    /// A barely-there swell as the chat panel shrinks back into the orb.
    func absorb() {
        guard let l = layer else { return }
        let rest = l.sublayerTransform
        let big = CATransform3DConcat(rest, bodyTransform(1.025))
        let a = CABasicAnimation(keyPath: "sublayerTransform")
        a.fromValue = NSValue(caTransform3D: big)
        a.toValue = NSValue(caTransform3D: rest)
        a.duration = 0.22
        a.timingFunction = Motion.ease
        l.add(a, forKey: "absorb")
    }

    func setImage(_ img: NSImage) {
        imageLayer.contents = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    func setWorking(_ on: Bool) {
        if on == working { return }
        working = on
        refreshDot()
        haloLayer.removeAnimation(forKey: "breathe")
        ring.removeAnimation(forKey: "breathe")
        if on {
            let b = CABasicAnimation(keyPath: "shadowOpacity")
            b.fromValue = 0.2; b.toValue = 0.9
            b.duration = 1.3
            b.autoreverses = true
            b.repeatCount = .infinity
            b.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            haloLayer.add(b, forKey: "breathe")
            let w = CABasicAnimation(keyPath: "lineWidth")
            w.fromValue = 1.5; w.toValue = 2.25
            w.duration = 1.3
            w.autoreverses = true
            w.repeatCount = .infinity
            w.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ring.add(w, forKey: "breathe")
        }
    }

    func setUnread(_ on: Bool) {
        if on == unread { return }
        unread = on
        refreshDot()
    }

    private func refreshDot() {
        let show = working || unread
        let wasShown = dot.opacity > 0.5
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.opacity = show ? 1 : 0
        pulse.opacity = 0
        CATransaction.commit()
        if show && !wasShown {
            dot.add(Motion.spring("transform.scale", from: 0.2, to: 1.0, stiffness: 380, damping: 14), forKey: "pop")
        } else if !show && wasShown {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = 1; f.toValue = 0; f.duration = 0.18
            dot.add(f, forKey: "fade")
        }
        pulse.removeAllAnimations()
        if working {
            let g = CAAnimationGroup()
            let s = CABasicAnimation(keyPath: "transform.scale"); s.fromValue = 1; s.toValue = 2.2
            let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 0.75; o.toValue = 0
            g.animations = [s, o]
            g.duration = 1.5
            g.repeatCount = .infinity
            g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            pulse.add(g, forKey: "pulse")
        }
    }

    // MARK: hover / press

    /// Icon feedback scales, kept small: a hint of lift on hover, a slight dip on press. Pure scale about the orb's
    /// center, no translation, eased (no spring overshoot).
    static let hoverScale: CGFloat = debugScale(0) ?? 1.025
    static let pressScale: CGFloat = debugScale(1) ?? 0.97
    static let dragScale: CGFloat = 1.035
    /// `OV_ICON_SCALES=hover,press` exaggerates them, to check the anchor in frame captures.
    private static func debugScale(_ i: Int) -> CGFloat? {
        let v = ProcessInfo.processInfo.environment["OV_ICON_SCALES"]?.split(separator: ",").compactMap { Double($0) }
        return v.flatMap { $0.indices.contains(i) ? CGFloat($0[i]) : nil }
    }

    private func applyRest(animated: Bool) {
        var s: CGFloat = 1, lift: CGFloat = 0, dur: CFTimeInterval = 0.18
        if pressed {
            s = Self.pressScale; lift = -0.2; dur = 0.1
        } else if dragging {
            s = Self.dragScale; lift = 0.6
        } else if hovering {
            s = Self.hoverScale; lift = 0.3
        }
        setBodyScale(s, animated: animated, duration: dur)
        glass.setLift(lift, animated: animated, duration: dur)
    }

    func setHover(_ on: Bool) { hovering = on; applyRest(animated: true) }

    /// From the panel's click-through tracking: the tracking area below may not report an enter that happened while
    /// the window was still ignoring the mouse.
    func pointerInside(_ inside: Bool) {
        if inside != hovering && !dragging && !pressed { setHover(inside) }
    }
    func setPressed(_ on: Bool) { pressed = on; applyRest(animated: true) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
        applyRest(animated: false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: circle.insetBy(dx: -2, dy: -2),
                                       options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { setHover(true) }
    override func mouseExited(with e: NSEvent) { setHover(false) }

    /// The orb (plus a hair), in this view's coordinates: the only part of the window that takes the mouse.
    func orbContains(_ p: NSPoint) -> Bool {
        let c = circle
        return hypot(p.x - c.midX, p.y - c.midY) <= c.width / 2 + 3
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        orbContains(convert(point, from: superview)) ? self : nil
    }

    /// `--uitest drag`: the lifted mid-drag look (the deepest shadow), without a mouse.
    func uitestDrag() { dragging = true; applyRest(animated: false) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with e: NSEvent) {
        downAt = NSEvent.mouseLocation
        originAt = window?.frame.origin ?? .zero
        dragging = false
        pressed = true
        applyRest(animated: true)
    }

    override func mouseDragged(with e: NSEvent) {
        guard let d = downAt, let w = window else { return }
        let p = NSEvent.mouseLocation
        if !dragging && hypot(p.x - d.x, p.y - d.y) < 3 { return }
        if !dragging {
            dragging = true
            pressed = false
            applyRest(animated: true)
        }
        w.setFrameOrigin(NSPoint(x: originAt.x + p.x - d.x, y: originAt.y + p.y - d.y))
        NotificationCenter.default.post(name: .iconMoved, object: nil)
    }

    override func mouseUp(with e: NSEvent) {
        let wasDragging = dragging
        pressed = false
        dragging = false
        downAt = nil
        hovering = NSMouseInRect(convert(e.locationInWindow, from: nil), circle.insetBy(dx: -2, dy: -2), false)
        applyRest(animated: true)
        if wasDragging {
            controller?.clampToScreen()
            controller?.savePosition()
            NotificationCenter.default.post(name: .iconMoved, object: nil)
        } else if e.modifierFlags.contains(.control) {
            controller?.onMenu(e, self)
        } else {
            controller?.onClick()
        }
    }

    override func rightMouseDown(with e: NSEvent) { controller?.onMenu(e, self) }
}

extension Notification.Name {
    static let iconMoved = Notification.Name("ProminenceIconMoved")
}
