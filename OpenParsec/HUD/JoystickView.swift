import UIKit
import SwiftUI
import ParsecSDK

/// Código de tecla WASD según KeyCodeTranslators.swift (HID usage del SDK de Parsec).
private enum WASDKey: UInt32 {
    case w = 26
    case a = 4
    case s = 22
    case d = 7
}

/// Zona muerta por defecto (fracción del radio de la base, 0.0 - 1.0).
private let defaultDeadzone: Double = 0.20

/// Las 8 direcciones cardinales y diagonales, más el centro.
enum JoystickDirection: Int, CaseIterable {
    case center
    case north
    case northEast
    case east
    case southEast
    case south
    case southWest
    case west
    case northWest
}

/// UIKit mantiene el mismo dedo aunque salga del círculo.
final class JoystickBaseView: UIView {

    // MARK: - Configuración

    var deadzone: Double = defaultDeadzone
    var sensitivity: Double = 1.0
    var sourceId: String = "joystick.left"

    // MARK: - Subvistas

    private let baseView = UIView()
    private let knobView = UIView()

    // MARK: - Estado

    var floating = false
    var trackingThumb: Bool { finger != nil }
    var onCancel: (() -> Void)?
    private var sprinting = false
    private var finger: UITouch?
    private var lastTouchLocation: CGPoint = .zero
    private var baseCenter: CGPoint = .zero
    private var baseRadius: CGFloat = 0
    private var knobRadius: CGFloat = 0

    private var currentDirection: JoystickDirection = .center
    private var activeKeys: Set<WASDKey> = []

    /// Callback opcional para notificar cambios de dirección.
    var onDirectionChanged: ((JoystickDirection) -> Void)?

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        isUserInteractionEnabled = true
        isMultipleTouchEnabled = true
        isExclusiveTouch = false   // permitir multitouch con otros controles (botones, etc.)
        backgroundColor = .clear

        baseView.backgroundColor = UIColor.white.withAlphaComponent(0.20)
        baseView.layer.borderWidth = 1
        baseView.layer.borderColor = UIColor.white.withAlphaComponent(0.40).cgColor
        baseView.isUserInteractionEnabled = false
        addSubview(baseView)

        knobView.backgroundColor = UIColor.white.withAlphaComponent(0.60)
        knobView.layer.shadowColor = UIColor.black.cgColor
        knobView.layer.shadowOpacity = 0.3
        knobView.layer.shadowRadius = 4
        knobView.layer.shadowOffset = .zero
        knobView.isUserInteractionEnabled = false
        addSubview(knobView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        let size = min(bounds.width, bounds.height)
        baseRadius = size * 0.45
        knobRadius = size * 0.20
        baseCenter = CGPoint(x: bounds.midX, y: bounds.midY)

        baseView.frame = CGRect(
            x: baseCenter.x - baseRadius,
            y: baseCenter.y - baseRadius,
            width: baseRadius * 2,
            height: baseRadius * 2
        )
        baseView.layer.cornerRadius = baseRadius

        knobView.frame = CGRect(
            x: baseCenter.x - knobRadius,
            y: baseCenter.y - knobRadius,
            width: knobRadius * 2,
            height: knobRadius * 2
        )
        knobView.layer.cornerRadius = knobRadius

        if finger != nil {
            updateKnob(at: lastTouchLocation)
        } else {
            resetKnob(animated: false)
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        hypot(point.x - baseCenter.x, point.y - baseCenter.y) <= baseRadius
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard finger == nil, let touch = touches.first(where: { $0.type == .direct }) else { return }
        if floating, let parent = superview {
            center = touch.location(in: parent)
            layoutIfNeeded()
        }
        finger = touch
        knobView.layer.removeAllAnimations()
        touchesMoved(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger, touches.contains(finger) else { return }
        lastTouchLocation = finger.location(in: self)
        updateKnob(at: lastTouchLocation)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger, touches.contains(finger) else { return }
        cancelInput()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let onCancel { onCancel() } else { cancelInput() }
    }

    func cancelInput() {
        finger = nil
        if floating { superview?.setNeedsLayout() }
        resetKnob()
    }

    private func updateKnob(at location: CGPoint) {
        let dx = location.x - baseCenter.x
        let dy = -(location.y - baseCenter.y)   // invertir Y: arriba es positivo
        let distance = sqrt(dx * dx + dy * dy)

        guard baseRadius > 0 else { return }
        let normalized = min(1, distance / baseRadius * CGFloat(sensitivity))
        let threshold = currentDirection == .center ? deadzone : deadzone * 0.8
        guard distance > 0, normalized >= threshold else {
            resetKnob(animated: false)
            return
        }

        var angle = atan2(dx, dy)
        if angle < 0 { angle += 2 * .pi }

        // Raw travel, independent of the sensitivity and the clamped knob.
        setSprint(distance >= baseRadius * (sprinting ? 1.15 : 1.35))
        let newDirection = directionFromAngle(angle)
        setDirection(newDirection)

        let knobDistance: CGFloat = normalized * (baseRadius - knobRadius)
        let knobX = baseCenter.x + sin(angle) * knobDistance
        let knobY = baseCenter.y - cos(angle) * knobDistance  // desinvertir Y para pantalla
        knobView.center = CGPoint(x: knobX, y: knobY)
    }

    private func directionFromAngle(_ angle: CGFloat) -> JoystickDirection {
        // Mantener el sector actual hasta superar su borde en 4 grados.
        if currentDirection != .center {
            let axis = CGFloat(currentDirection.rawValue - 1) * .pi / 4
            let delta = abs(angle - axis)
            if min(delta, 2 * .pi - delta) < .pi / 8 + .pi / 45 { return currentDirection }
        }
        let sector = Int((angle + .pi / 8) / (.pi / 4)) % 8
        switch sector {
        case 0: return .north
        case 1: return .northEast
        case 2: return .east
        case 3: return .southEast
        case 4: return .south
        case 5: return .southWest
        case 6: return .west
        case 7: return .northWest
        default: return .center
        }
    }

    private func setDirection(_ newDirection: JoystickDirection) {
        guard newDirection != currentDirection else { return }

        let oldKeys = activeKeys
        currentDirection = newDirection
        activeKeys = directionKeyMap[newDirection] ?? []

        for key in oldKeys where !activeKeys.contains(key) {
            InputStateManager.shared.keyUp(keyCode: key.rawValue, source: sourceId)
        }
        for key in activeKeys where !oldKeys.contains(key) {
            InputStateManager.shared.keyDown(keyCode: key.rawValue, source: sourceId)
        }

        #if DEBUG
        print("[HUD] \(newDirection) WASD=\(activeKeys.map { $0.rawValue }.sorted())")
        #endif
        onDirectionChanged?(newDirection)
    }

    private func setSprint(_ enabled: Bool) {
        guard enabled != sprinting else { return }
        sprinting = enabled
        if enabled {
            InputStateManager.shared.keyDown(keyCode: 225, source: sourceId)
        } else {
            InputStateManager.shared.keyUp(keyCode: 225, source: sourceId)
        }
        knobView.backgroundColor = enabled ? .systemGreen : UIColor.white.withAlphaComponent(0.60)
        baseView.layer.borderColor = (enabled ? UIColor.systemGreen : UIColor.white.withAlphaComponent(0.40)).cgColor
    }

    private func resetKnob(animated: Bool = true) {
        setSprint(false)
        let animations = {
            self.knobView.center = self.baseCenter
        }
        if animated {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: animations)
        } else {
            animations()
        }
        if currentDirection != .center {
            setDirection(.center)
        }
    }
}

// MARK: - Dirección → teclas

private let directionKeyMap: [JoystickDirection: Set<WASDKey>] = [
    .north:     [.w],
    .south:     [.s],
    .west:      [.a],
    .east:      [.d],
    .northEast: [.w, .d],
    .southEast: [.s, .d],
    .southWest: [.s, .a],
    .northWest: [.w, .a],
    .center:    []
]

// MARK: - SwiftUI integration

/// Wrapper de SwiftUI para JoystickBaseView.
struct JoystickRepresentable: UIViewRepresentable {
    @ObservedObject private var settings = SettingsStore.shared

    func makeUIView(context: Context) -> JoystickBaseView {
        let view = JoystickBaseView()
        view.sourceId = "joystick.left"
        view.deadzone = settings.touchHUDDeadzone
        view.sensitivity = settings.touchHUDSensitivity
        return view
    }

    func updateUIView(_ uiView: JoystickBaseView, context: Context) {
        uiView.deadzone = settings.touchHUDDeadzone
        uiView.sensitivity = settings.touchHUDSensitivity
    }
}
