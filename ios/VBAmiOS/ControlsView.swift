import SwiftUI
import UIKit

/// Button masks understood by the bridge (must match VBAmBridge.h).
enum GBAKey {
    static let a: UInt32 = 1 << 0
    static let b: UInt32 = 1 << 1
    static let select: UInt32 = 1 << 2
    static let start: UInt32 = 1 << 3
    static let right: UInt32 = 1 << 4
    static let left: UInt32 = 1 << 5
    static let up: UInt32 = 1 << 6
    static let down: UInt32 = 1 << 7
    static let r: UInt32 = 1 << 8
    static let l: UInt32 = 1 << 9
}

// MARK: - Single key button

/// Visual role of a hardware key. A/B get the accent gradient, shoulders and
/// system keys stay neutral so the whole deck reads as one controller.
enum KeyStyle {
    case standard
    case shoulder
    case faceA
    case faceB
    case glass
}

/// A game button drawn by hand instead of `UIButton.Configuration`: the
/// configuration's internal title layout proved unreliable when the button was
/// offset inside a SwiftUI ZStack (labels drifted to the top-left corner), and
/// a plain control also lets a press survive dragging the thumb off the button,
/// which is how a real D-pad / face button behaves.
final class KeyControl: UIControl {
    private let label = UILabel()
    private let gradientLayer = CAGradientLayer()
    private(set) var keyMask: UInt32 = 0
    var onPress: ((UInt32, Bool) -> Void)?
    private var pressed = false

    var style: KeyStyle = .standard {
        didSet { applyAppearance() }
    }

    var fontSize: CGFloat = 16 {
        didSet { label.font = .systemFont(ofSize: fontSize, weight: fontWeight) }
    }

    private var fontWeight: UIFont.Weight {
        switch style {
        case .faceA, .faceB: return .bold
        default: return .semibold
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.cornerCurve = .continuous
        layer.insertSublayer(gradientLayer, at: 0)
        gradientLayer.cornerCurve = .continuous
        gradientLayer.masksToBounds = true

        label.textAlignment = .center
        label.textColor = .white
        label.font = .systemFont(ofSize: fontSize, weight: fontWeight)
        label.shadowColor = UIColor.black.withAlphaComponent(0.28)
        label.shadowOffset = CGSize(width: 0, height: 0.5)
        addSubview(label)

        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(title: String, mask: UInt32) {
        label.text = title
        keyMask = mask
        accessibilityLabel = title
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
        // Every button in the app is either square (A/B) or a pill
        // (L/R/SELECT/START), and both want a fully rounded end.
        let radius = min(bounds.width, bounds.height) / 2
        layer.cornerRadius = radius
        gradientLayer.frame = bounds
        gradientLayer.cornerRadius = radius
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        setPressed(true)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        setPressed(false)
    }

    override func cancelTracking(with event: UIEvent?) {
        setPressed(false)
    }

    private func setPressed(_ value: Bool) {
        guard value != pressed else { return }
        pressed = value
        applyAppearance()
        UIView.animate(withDuration: 0.09,
                       delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction],
                       animations: {
            self.transform = value ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        })
        onPress?(keyMask, value)
    }

    private func applyAppearance() {
        let palette: (top: UIColor, bottom: UIColor, border: UIColor, glow: UIColor, glowOpacity: Float)

        switch style {
        case .faceA:
            palette = pressed
                ? (UIColor(red: 0.72, green: 0.50, blue: 1.00, alpha: 1),
                   UIColor(red: 0.42, green: 0.18, blue: 0.83, alpha: 1),
                   UIColor.white.withAlphaComponent(0.42),
                   UIColor(red: 0.56, green: 0.30, blue: 0.96, alpha: 1), 0.42)
                : (UIColor(red: 0.58, green: 0.39, blue: 0.94, alpha: 1),
                   UIColor(red: 0.33, green: 0.13, blue: 0.72, alpha: 1),
                   UIColor.white.withAlphaComponent(0.30),
                   UIColor(red: 0.46, green: 0.22, blue: 0.86, alpha: 1), 0.32)
        case .faceB:
            palette = pressed
                ? (UIColor(red: 0.48, green: 0.52, blue: 1.00, alpha: 1),
                   UIColor(red: 0.26, green: 0.25, blue: 0.78, alpha: 1),
                   UIColor.white.withAlphaComponent(0.38),
                   UIColor(red: 0.35, green: 0.36, blue: 0.92, alpha: 1), 0.38)
                : (UIColor(red: 0.38, green: 0.41, blue: 0.88, alpha: 1),
                   UIColor(red: 0.19, green: 0.18, blue: 0.60, alpha: 1),
                   UIColor.white.withAlphaComponent(0.26),
                   UIColor(red: 0.27, green: 0.28, blue: 0.78, alpha: 1), 0.28)
        case .shoulder:
            palette = pressed
                ? (UIColor(red: 0.42, green: 0.46, blue: 0.56, alpha: 1),
                   UIColor(red: 0.24, green: 0.27, blue: 0.35, alpha: 1),
                   UIColor.white.withAlphaComponent(0.20),
                   UIColor.black.withAlphaComponent(0.32), 0.18)
                : (UIColor(red: 0.30, green: 0.33, blue: 0.41, alpha: 1),
                   UIColor(red: 0.17, green: 0.19, blue: 0.25, alpha: 1),
                   UIColor.white.withAlphaComponent(0.14),
                   UIColor.black.withAlphaComponent(0.30), 0.22)
        case .standard:
            palette = pressed
                ? (UIColor(red: 0.40, green: 0.43, blue: 0.52, alpha: 1),
                   UIColor(red: 0.23, green: 0.25, blue: 0.32, alpha: 1),
                   UIColor.white.withAlphaComponent(0.20),
                   UIColor.black.withAlphaComponent(0.30), 0.18)
                : (UIColor(red: 0.28, green: 0.31, blue: 0.38, alpha: 1),
                   UIColor(red: 0.15, green: 0.17, blue: 0.22, alpha: 1),
                   UIColor.white.withAlphaComponent(0.13),
                   UIColor.black.withAlphaComponent(0.28), 0.20)
        case .glass:
            // Nearly clear pill with a hairline rim, used for fullscreen
            // SELECT/START so the game image shows through the controls.
            palette = pressed
                ? (UIColor.white.withAlphaComponent(0.24),
                   UIColor.white.withAlphaComponent(0.08),
                   UIColor.white.withAlphaComponent(0.36),
                   UIColor.black.withAlphaComponent(0.25), 0.10)
                : (UIColor.white.withAlphaComponent(0.10),
                   UIColor.white.withAlphaComponent(0.02),
                   UIColor.white.withAlphaComponent(0.20),
                   UIColor.black.withAlphaComponent(0.20), 0.08)
        }

        gradientLayer.colors = [palette.top.cgColor, palette.bottom.cgColor]
        gradientLayer.locations = [0, 1]
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 1)

        layer.borderWidth = 1
        layer.borderColor = palette.border.cgColor
        layer.shadowColor = palette.glow.cgColor
        layer.shadowOpacity = pressed ? palette.glowOpacity * 0.6 : palette.glowOpacity
        layer.shadowOffset = CGSize(width: 0, height: pressed ? 1 : 3)
        layer.shadowRadius = pressed ? 4 : 8
        label.font = .systemFont(ofSize: fontSize, weight: fontWeight)
    }
}

struct KeyButton: UIViewRepresentable {
    let title: String
    let mask: UInt32
    let engine: EmulatorEngine
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat
    var fontSize: CGFloat?
    var style: KeyStyle = .standard

    func makeUIView(context: Context) -> KeyControl {
        let control = KeyControl()
        control.configure(title: title, mask: mask)
        control.style = style
        control.fontSize = fontSize ?? max(12, min(width, height) * 0.36)
        control.onPress = { [weak coordinator = context.coordinator] keyMask, pressed in
            coordinator?.engine.setKey(keyMask, pressed: pressed)
        }
        return control
    }

    func updateUIView(_ uiView: KeyControl, context: Context) {
        context.coordinator.engine = engine
        uiView.configure(title: title, mask: mask)
        uiView.style = style
        uiView.fontSize = fontSize ?? max(12, min(width, height) * 0.36)
    }

    /// Without this the wrapper reports the control's intrinsic size and the
    /// fixed width/height are ignored, so buttons stretch to fill their row.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KeyControl, context: Context) -> CGSize? {
        CGSize(width: width, height: height)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    final class Coordinator {
        var engine: EmulatorEngine

        init(engine: EmulatorEngine) {
            self.engine = engine
        }
    }
}

// MARK: - Joystick-style D-pad

/// MOBA-style virtual stick: a light circular base, a thumb that follows the
/// finger, and eight-direction output (a GBA has no analog input, so diagonals
/// are expressed as two simultaneous key bits). Tapping a direction works the
/// same way as dragging there — there is no separate "press the arrow" state.
final class DPadControl: UIControl {
    private(set) var directionMask: UInt32 = 0
    var onMaskChange: ((UInt32) -> Void)?

    private var thumbOffset: CGPoint = .zero

    /// Geometry is derived from the control's square bounds so the same code
    /// works for the large portrait pad and the smaller landscape one.
    private var radius: CGFloat { min(bounds.width, bounds.height) / 2 }
    private var travelRadius: CGFloat { radius * 0.42 }
    private var deadRadius: CGFloat { radius * 0.16 }
    private var knobRadius: CGFloat { radius * 0.22 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = false
        isExclusiveTouch = false
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = L("方向摇杆")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        update(with: touch.location(in: self))
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        update(with: touch.location(in: self))
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        update(with: nil)
    }

    override func cancelTracking(with event: UIEvent?) {
        update(with: nil)
    }

    private func update(with point: CGPoint?) {
        guard let point else {
            thumbOffset = .zero
            apply(0)
            setNeedsDisplay()
            return
        }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = hypot(dx, dy)

        // The thumb tracks the finger but never leaves the base. This is the
        // visual cue that makes the stick feel like a MOBA joystick instead of
        // four separate buttons.
        if distance > travelRadius {
            thumbOffset = CGPoint(x: dx / distance * travelRadius,
                                  y: dy / distance * travelRadius)
        } else {
            thumbOffset = CGPoint(x: dx, y: dy)
        }

        var value: UInt32 = 0
        if distance > deadRadius {
            let ax = abs(dx)
            let ay = abs(dy)
            let longer = max(ax, ay)
            // 8-way sectoring: a nearby diagonal is a diagonal, otherwise the
            // dominant axis wins. All four diagonals are just two key bits,
            // which is exactly how the original hardware reports them.
            if min(ax, ay) > longer * 0.45 {
                if dx < 0 { value |= GBAKey.left } else { value |= GBAKey.right }
                if dy < 0 { value |= GBAKey.up } else { value |= GBAKey.down }
            } else if ax >= ay {
                value |= dx < 0 ? GBAKey.left : GBAKey.right
            } else {
                value |= dy < 0 ? GBAKey.up : GBAKey.down
            }
        }
        apply(value)
        setNeedsDisplay()
    }

    private func apply(_ value: UInt32) {
        guard value != directionMask else { return }
        directionMask = value
        accessibilityValue = directionLabel(value)
        onMaskChange?(value)
    }

    private func directionLabel(_ mask: UInt32) -> String {
        if mask == 0 { return L("中") }
        let names: [(UInt32, String)] = [
            (GBAKey.up, L("上")), (GBAKey.down, L("下")),
            (GBAKey.left, L("左")), (GBAKey.right, L("右")),
        ]
        let active = names.filter { mask & $0.0 != 0 }.map(\.1)
        return active.isEmpty ? L("方向") : active.joined()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setShouldAntialias(true)

        let center = CGPoint(x: rect.midX, y: rect.midY)
        let r = radius - 1
        let active = directionMask != 0
        let violet = UIColor(red: 0.45, green: 0.29, blue: 0.86, alpha: 1)

        // 1. Raised light base with a soft shadow and a clean porcelain border.
        let base = circle(center: center, radius: r)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 4),
                          blur: 12,
                          color: UIColor.black.withAlphaComponent(0.13).cgColor)
        UIColor.white.setFill()
        base.fill()
        context.restoreGState()

        context.saveGState()
        base.addClip()
        let baseColors: [CGColor] = [
            UIColor(white: 1.0, alpha: 1).cgColor,
            UIColor(red: 0.92, green: 0.94, blue: 0.98, alpha: 1).cgColor,
        ]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: baseColors as CFArray,
                                     locations: [CGFloat(0), CGFloat(1)]) {
            context.drawLinearGradient(gradient,
                                       start: CGPoint(x: center.x, y: center.y - r),
                                       end: CGPoint(x: center.x, y: center.y + r),
                                       options: [])
        }
        context.restoreGState()

        UIColor(red: 0.84, green: 0.86, blue: 0.92, alpha: 1).setStroke()
        base.lineWidth = 1
        base.stroke()

        // 2. Recessed inner well: the thumb's permitted travel area.
        let well = circle(center: center, radius: r * 0.66)
        UIColor.white.withAlphaComponent(0.52).setFill()
        well.fill()
        UIColor(white: 0.80, alpha: 0.70).setStroke()
        well.lineWidth = 0.8
        well.stroke()

        // 3. Slim outlined chevrons instead of chunky solid triangles.
        let markerSize = r * 0.115
        let d = r * 0.83
        let markers: [(UInt32, CGPoint, CGFloat)] = [
            (GBAKey.up, CGPoint(x: center.x, y: center.y - d), 0),
            (GBAKey.down, CGPoint(x: center.x, y: center.y + d), .pi),
            (GBAKey.left, CGPoint(x: center.x - d, y: center.y), -.pi / 2),
            (GBAKey.right, CGPoint(x: center.x + d, y: center.y), .pi / 2),
        ]
        for (mask, point, angle) in markers {
            let held = directionMask & mask != 0
            let path = chevron(center: point, size: markerSize, angle: angle)

            if held {
                context.setShadow(offset: CGSize(width: 0, height: 1),
                                  blur: 5,
                                  color: violet.withAlphaComponent(0.50).cgColor)
            }
            (held ? violet : UIColor(red: 0.60, green: 0.64, blue: 0.72, alpha: 1)).setStroke()
            path.lineWidth = held ? 3.0 : 2.2
            path.stroke()
            context.setShadow(offset: .zero, blur: 0, color: nil)
        }

        // 4. Soft glow behind the cap while steering.
        let knobCenter = CGPoint(x: center.x + thumbOffset.x,
                                 y: center.y + thumbOffset.y)
        if active {
            let glow = circle(center: knobCenter, radius: knobRadius * 1.85)
            violet.withAlphaComponent(0.16).setFill()
            glow.fill()
        }

        // 5. Thumb cap: a small raised puck, not a flat gray dot.
        let knob = circle(center: knobCenter, radius: knobRadius)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 2),
                          blur: 5,
                          color: UIColor.black.withAlphaComponent(0.20).cgColor)
        UIColor.white.setFill()
        knob.fill()
        context.restoreGState()

        context.saveGState()
        knob.addClip()
        let capColors: [CGColor] = active
            ? [UIColor(red: 0.63, green: 0.45, blue: 0.98, alpha: 1).cgColor,
               UIColor(red: 0.34, green: 0.18, blue: 0.75, alpha: 1).cgColor]
            : [UIColor(white: 1.0, alpha: 1).cgColor,
               UIColor(red: 0.87, green: 0.89, blue: 0.94, alpha: 1).cgColor]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: capColors as CFArray,
                                     locations: [CGFloat(0), CGFloat(1)]) {
            context.drawLinearGradient(gradient,
                                       start: CGPoint(x: knobCenter.x, y: knobCenter.y - knobRadius),
                                       end: CGPoint(x: knobCenter.x, y: knobCenter.y + knobRadius),
                                       options: [])
        }
        context.restoreGState()

        UIColor.white.withAlphaComponent(active ? 0.70 : 0.95).setStroke()
        knob.lineWidth = 1.6
        knob.stroke()

        let innerRing = circle(center: knobCenter, radius: knobRadius * 0.72)
        violet.withAlphaComponent(active ? 0.35 : 0.18).setStroke()
        innerRing.lineWidth = 0.9
        innerRing.stroke()

        let dot = circle(center: knobCenter, radius: knobRadius * 0.26)
        (active ? UIColor.white.withAlphaComponent(0.92)
                : UIColor(red: 0.62, green: 0.66, blue: 0.74, alpha: 0.85)).setFill()
        dot.fill()

        // Tiny specular highlight at the upper-left of the cap.
        let highlight = circle(center: CGPoint(x: knobCenter.x - knobRadius * 0.30,
                                               y: knobCenter.y - knobRadius * 0.34),
                               radius: knobRadius * 0.17)
        UIColor.white.withAlphaComponent(active ? 0.32 : 0.75).setFill()
        highlight.fill()
    }

    private func circle(center: CGPoint, radius: CGFloat) -> UIBezierPath {
        UIBezierPath(arcCenter: center, radius: radius,
                     startAngle: 0, endAngle: .pi * 2, clockwise: true)
    }

    /// Open chevron pointing away from the centre; rotated for each direction.
    private func chevron(center: CGPoint, size: CGFloat, angle: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: -size * 0.78, y: size * 0.34))
        path.addLine(to: CGPoint(x: 0, y: -size * 0.66))
        path.addLine(to: CGPoint(x: size * 0.78, y: size * 0.34))
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        var transform = CGAffineTransform(translationX: center.x, y: center.y)
        transform = transform.rotated(by: angle)
        path.apply(transform)
        return path
    }
}

struct DPadView: UIViewRepresentable {
    let engine: EmulatorEngine
    let size: CGFloat

    func makeUIView(context: Context) -> DPadControl {
        let control = DPadControl()
        control.backgroundColor = .clear
        control.isOpaque = false
        control.widthAnchor.constraint(equalToConstant: size).isActive = true
        control.heightAnchor.constraint(equalToConstant: size).isActive = true
        control.onMaskChange = { [weak coordinator = context.coordinator] newMask in
            guard let coordinator else { return }
            coordinator.apply(newMask)
        }
        return control
    }

    func updateUIView(_ uiView: DPadControl, context: Context) {
        context.coordinator.engine = engine
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: DPadControl, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    func makeCoordinator() -> Coordinator { Coordinator(engine: engine) }

    /// Converts a full D-pad mask into per-key press/release events.
    final class Coordinator {
        var engine: EmulatorEngine
        private var applied: UInt32 = 0

        init(engine: EmulatorEngine) { self.engine = engine }

        func apply(_ mask: UInt32) {
            let changed = mask ^ applied
            guard changed != 0 else { return }
            let pressed = mask & changed
            let released = applied & changed
            if pressed != 0 { engine.setKey(pressed, pressed: true) }
            if released != 0 { engine.setKey(released, pressed: false) }
            applied = mask
        }
    }
}

// MARK: - Emulator chrome (save / load / pause / mute / speed / stop)

/// Where an icon button sits: on the normal app background, or on the black
/// landscape stage where system colours would disappear.
enum IconButtonTone {
    case system
    case dark
}

/// The circle + glyph + optional badge, shared by plain buttons and by the
/// speed menu so every icon in the app is drawn exactly the same way. One
/// visual language for save / load / pause / mute / speed in both orientations.
struct IconChrome: View {
    let symbol: String
    var size: CGFloat = 34
    var tone: IconButtonTone = .system
    var active: Bool = false
    var enabled: Bool = true
    /// Tiny corner badge, used to show the current speed multiplier.
    var badge: String?

    private var accent: Color {
        Color(red: 0.47, green: 0.31, blue: 0.88)
    }

    private var fill: Color {
        switch tone {
        case .system:
            return active ? accent.opacity(0.18) : Color.primary.opacity(0.07)
        case .dark:
            return active
                ? Color(red: 0.64, green: 0.47, blue: 1.0).opacity(0.30)
                : Color.white.opacity(0.12)
        }
    }

    private var tint: Color {
        switch tone {
        case .system:
            return active ? accent : Color.primary.opacity(enabled ? 0.95 : 0.28)
        case .dark:
            return Color.white.opacity(enabled ? 0.94 : 0.26)
        }
    }

    private var border: Color {
        switch tone {
        case .system: return Color.primary.opacity(active ? 0.18 : 0.07)
        case .dark: return Color.white.opacity(active ? 0.32 : 0.13)
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .overlay(Circle().stroke(border, lineWidth: 0.8))
            .shadow(color: tone == .dark ? .black.opacity(0.35) : .black.opacity(0.08),
                    radius: 3, y: 1)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Text(badge)
                        .font(.system(size: size * 0.26, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, size * 0.11)
                        .frame(minHeight: size * 0.34)
                        .background(Color(red: 1.0, green: 0.42, blue: 0.30), in: Capsule())
                        .overlay(Capsule().stroke(Color.black.opacity(0.25), lineWidth: 1))
                        .offset(x: size * 0.16, y: size * 0.10)
                }
            }
    }
}

struct IconActionButton: View {
    let symbol: String
    var size: CGFloat = 34
    var tone: IconButtonTone = .system
    var active: Bool = false
    var enabled: Bool = true
    var badge: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            IconChrome(symbol: symbol, size: size, tone: tone,
                       active: active, enabled: enabled, badge: badge)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

// MARK: - Portrait control deck

struct ControlsView: View {
    @ObservedObject var engine: EmulatorEngine
    /// Usable width; every control size derives from it so nothing clips.
    let width: CGFloat

    private var key: CGFloat { max(40, min(width / 7.6, 60)) }
    private var pillHeight: CGFloat { key * 0.72 }
    private var pillWidth: CGFloat { pillHeight * 2.5 }

    var body: some View {
        VStack(spacing: key * 0.34) {
            HStack {
                KeyButton(title: "L", mask: GBAKey.l, engine: engine,
                          width: pillWidth, height: pillHeight,
                          cornerRadius: pillHeight / 2, fontSize: 15,
                          style: .shoulder)
                Spacer(minLength: 8)
                KeyButton(title: "R", mask: GBAKey.r, engine: engine,
                          width: pillWidth, height: pillHeight,
                          cornerRadius: pillHeight / 2, fontSize: 15,
                          style: .shoulder)
            }

            HStack(alignment: .center, spacing: 12) {
                DPadView(engine: engine, size: key * 2.9)
                    .frame(width: key * 2.9, height: key * 2.9)

                Spacer(minLength: 12)

                ZStack(alignment: .center) {
                    KeyButton(title: "B", mask: GBAKey.b, engine: engine,
                              width: key * 1.12, height: key * 1.12,
                              cornerRadius: key * 0.56, fontSize: key * 0.42,
                              style: .faceB)
                        .offset(x: -key * 0.56, y: key * 0.30)
                    KeyButton(title: "A", mask: GBAKey.a, engine: engine,
                              width: key * 1.12, height: key * 1.12,
                              cornerRadius: key * 0.56, fontSize: key * 0.42,
                              style: .faceA)
                        .offset(x: key * 0.56, y: -key * 0.30)
                }
                .frame(width: key * 2.24, height: key * 1.72)
            }

            HStack(spacing: key * 0.42) {
                KeyButton(title: "SELECT", mask: GBAKey.select, engine: engine,
                          width: pillWidth, height: pillHeight,
                          cornerRadius: pillHeight / 2, fontSize: 13,
                          style: .standard)
                KeyButton(title: "START", mask: GBAKey.start, engine: engine,
                          width: pillWidth, height: pillHeight,
                          cornerRadius: pillHeight / 2, fontSize: 13,
                          style: .standard)
            }
        }
        .disabled(!engine.isRunning)
        .opacity(engine.isRunning ? 1 : 0.45)
    }
}
