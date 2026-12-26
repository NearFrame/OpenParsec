import UIKit
import CoreMotion
import ParsecSDK

/// All coordinates are relative to the safe area. Leave room for the stream menu.
struct HUDLayout {
    let stick: CGRect
    let functions: [CGRect]
    let actions: [CGRect]
    let spells: [CGRect]

    init(size: CGSize, right: Bool) {
        let w = size.width, h = size.height
        let columns = w >= 88 + 14 * 42 ? 14 : 7
        let pitch = min(52, (w - 88) / CGFloat(columns))
        let row = min(46, max(38, pitch), h * 0.14)
        let start = 80 + (w - 88 - pitch * CGFloat(columns)) / 2
        functions = (0..<14).map { i in
            CGRect(x: start + CGFloat(i % columns) * pitch + 2,
                   y: 6 + CGFloat(i / columns) * row, width: pitch - 4, height: row - 4)
        }

        let unit = min(60, (w - 24) / 6.2, (h - 100) / 4)
        let x = right ? 8 : w - 8 - 3 * unit
        let y = h - 8 - 3 * unit
        actions = (0..<8).map { i in
            let width: CGFloat = i == 7 ? 2 * unit : unit
            return CGRect(x: x + CGFloat(i % 3) * unit + 3,
                          y: y + CGFloat(i / 3) * unit + 3,
                          width: width - 6, height: unit - 6)
        }
        let side = min(150, unit * 2.5, (h - 144) / 1.2)
        stick = CGRect(x: right ? w - 1.2 * side : 0.2 * side,
                       y: h - 1.2 * side, width: side, height: side)

        // Wide displays fit spells between the thumbs. Stack above the actions in portrait.
        let gap = w - 16 - 3 * unit - 1.2 * side
        let between = gap >= 4 * 40
        let count = between && gap < 8 * 42 ? 4 : 8
        let cell = min(52, (between ? gap : w - 16) / CGFloat(count))
        let center = between ? (right ? x + 3 * unit : 8 + 1.2 * side) + gap / 2 : w / 2
        let left = center - CGFloat(count) * cell / 2
        let top = (between ? h - 8 : y - 4) - CGFloat(8 / count) * cell
        spells = (0..<8).map { i in
            CGRect(x: left + CGFloat(i % count) * cell + 2,
                   y: top + CGFloat(i / count) * cell + 2, width: cell - 4, height: cell - 4)
        }
    }
}

final class TouchHUDView: UIView {
    let joystick = JoystickBaseView()
    private let escape = GameButtonView("ESC", 41)
    private let expand = GameButtonView("›")
    private let functions = (1...12).map { GameButtonView("F\($0)", UInt32(57 + $0)) }
    private let spells = (1...8).map { GameButtonView("\($0)", UInt32(29 + $0)) }
    private let alt = GameButtonView("ALT")
    private let confirm = GameButtonView("F", 9)
    private let aim = GameButtonView("MIRA")
    var aiming: Bool { aim.item.action == 0 && aim.highlightedInput }
    private let motion = CMMotionManager()
    private var gyroRemainder = CGPoint.zero
    private var design = HUDDesign()
    private var extras: [GameButtonView] = []
    private var autoRun: GameButtonView?
    private var cameraZone = false
    private(set) var aimSpeed: CGFloat = 1

    func camera(at point: CGPoint) -> Bool {
        !isHidden && cameraZone && (right ? point.x < bounds.midX : point.x > bounds.midX)
    }

    func reloadDesign() {
        reset()
        design = HUDDesign.load()
        let defaults = UserDefaults.standard
        joystick.floating = defaults.bool(forKey: "hud.floating")
        cameraZone = defaults.bool(forKey: "hud.camera")
        aimSpeed = CGFloat(defaults.object(forKey: "hud.aimSpeed") as? Double ?? 1)
        joystick.isHidden = design.items["Joystick"]?.removed == true
        joystick.alpha = design.items["Joystick"]?.opacity ?? 1
        for button in extras { button.removeFromSuperview() }
        extras = design.extras.map { GameButtonView($0) }
        autoRun = nil
        if defaults.bool(forKey: "hud.run") {
            let run = GameButtonView("RUN")
            autoRun = run
            extras.append(run)
        }
        for button in extras {
            button.onCancel = { [weak self] in self?.reset() }
            addSubview(button)
        }
        for button in buttons + extras {
            let config = design.items[button.identifier] ?? HUDItem()
            button.item = config
            button.text = config.label.isEmpty ? button.identifier : config.label
            button.isHidden = config.removed
        }
        autoRun?.item = HUDItem(action: 26, mode: "Alternar")
        setTargeting(false)
        toggleFunctions(close: true)
        setNeedsLayout()
    }

    private func updateGyro() {
        motion.stopGyroUpdates()
        gyroRemainder = .zero
        guard aiming, motion.isGyroAvailable, UserDefaults.standard.bool(forKey: "hud.gyro") else { return }
        motion.gyroUpdateInterval = 1.0 / 60
        motion.startGyroUpdates(to: .main) { [weak self] sample, _ in
            guard let self, self.aiming, !self.isHidden, self.window != nil,
                  UIApplication.shared.applicationState == .active,
                  let rate = sample?.rotationRate else { return }
            let delta: CGPoint
            switch self.window?.windowScene?.interfaceOrientation {
            case .landscapeLeft: delta = CGPoint(x: rate.x, y: rate.y)
            case .landscapeRight: delta = CGPoint(x: -rate.x, y: -rate.y)
            case .portraitUpsideDown: delta = CGPoint(x: rate.y, y: -rate.x)
            default: delta = CGPoint(x: -rate.y, y: rate.x)
            }
            guard hypot(delta.x, delta.y) > 0.025 else { return }
            self.gyroRemainder.x += delta.x * self.aimSpeed * 12
            self.gyroRemainder.y += delta.y * self.aimSpeed * 12
            let x = Int32(self.gyroRemainder.x), y = Int32(self.gyroRemainder.y)
            self.gyroRemainder.x -= CGFloat(x)
            self.gyroRemainder.y -= CGFloat(y)
            if x != 0 || y != 0 { CParsec.sendMouseDelta(x, y) }
        }
    }

    deinit { motion.stopGyroUpdates() }
    private let attack = GameButtonView("ATQ")
    private let wheel = [GameButtonView("▲"), GameButtonView("▼")]
    private lazy var actions = [alt, GameButtonView("H", 11), GameButtonView("CTRL", 224),
                                confirm, aim, attack, GameButtonView("E", 8), GameButtonView("SPACE", 44)]
    private lazy var buttons = [escape, expand] + functions + spells + actions + wheel
    private var expanded = false
    private var lastFunction: Int?
    private var targeting = false
    var right = false {
        didSet { if oldValue != right { reset(); setNeedsLayout() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(joystick)
        joystick.onCancel = { [weak self] in self?.reset() }
        for button in buttons {
            button.onCancel = { [weak self] in self?.reset() }
            addSubview(button)
        }
        expand.accessibilityLabel = "Teclas de función"
        expand.onRelease = { [weak self] in self?.toggleFunctions() }
        for (index, button) in functions.enumerated() {
            button.onRelease = { [weak self] in
                self?.lastFunction = index
                self?.toggleFunctions(close: true)
            }
        }
        alt.onPress = { [weak self] in
            guard let self else { return }
            self.setTargeting(!self.targeting)
        }
        confirm.onRelease = { [weak self] in self?.setTargeting(false) }
        escape.onPress = { [weak self] in
            self?.setAiming(false)
            self?.setTargeting(false)
        }
        for (i, button) in wheel.enumerated() {
            button.accessibilityLabel = i == 0 ? "Rueda arriba" : "Rueda abajo"
            button.onPress = {
                // Queue alongside the keyboard events so Alt is already down.
                DispatchQueue.main.async {
                    // Send a full wheel notch instead of a single high-resolution unit.
                    let delta: Int32 = i == 0 ? -120 : 120
                    #if DEBUG
                    print("[HUD] wheel \(delta)")
                    #endif
                    CParsec.sendWheelMsg(x: 0, y: delta)
                }
            }
        }
        aim.accessibilityLabel = "Apuntar"
        attack.accessibilityLabel = "Atacar"
        aim.onPress = { [weak self] in
            guard let self else { return }
            if self.targeting { self.setTargeting(false) }
            self.setAiming(!self.aiming)
        }
        attack.onPress = { [weak self] in
            if self?.targeting == true { self?.setTargeting(false) }
            InputStateManager.shared.mouse(MOUSE_L, down: true, source: "hud")
        }
        attack.onLift = { InputStateManager.shared.mouse(MOUSE_L, down: false, source: "hud") }
        setTargeting(false)
        toggleFunctions(close: true)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func setAiming(_ enabled: Bool) {
        guard aiming != enabled else { return }
        aim.highlightedInput = enabled
        updateGyro()
        aim.accessibilityTraits = enabled ? [.button, .selected] : .button
        InputStateManager.shared.mouse(MOUSE_R, down: enabled, source: "hud")
    }

    private func setTargeting(_ enabled: Bool) {
        if enabled { setAiming(false) }
        targeting = enabled
        alt.highlightedInput = enabled
        if enabled {
            InputStateManager.shared.keyDown(keyCode: 226, source: "target")
        } else {
            InputStateManager.shared.keyUp(keyCode: 226, source: "target")
        }
        for i in wheel.indices {
            let hidden = enabled ? actions[i + 1] : wheel[i]
            hidden.reset()
            actions[i + 1].isHidden = enabled || actions[i + 1].item.removed
            wheel[i].isHidden = !enabled
        }
    }

    private func toggleFunctions(close: Bool = false) {
        expanded = close ? false : !expanded
        expand.text = expand.item.label.isEmpty ? (expanded ? "‹" : "›") : expand.item.label
        for (i, button) in functions.enumerated() {
            button.isHidden = button.item.removed || (!expanded && lastFunction != i)
            if button.isHidden { button.reset() }
        }
        setNeedsLayout()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let target = super.hitTest(point, with: event)
        if target === self && joystick.floating && !joystick.isHidden && !joystick.trackingThumb &&
            point.y > bounds.height * 0.4 && (right ? point.x > bounds.midX : point.x < bounds.midX) {
            return joystick
        }
        return target === self ? nil : target
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width >= 200, bounds.height >= 200 else { return }
        let layout = HUDLayout(size: bounds.size, right: right)
        if !joystick.trackingThumb {
            joystick.frame = (design.items["Joystick"] ?? HUDItem()).frame(layout.stick, in: bounds.size)
        }
        var bar = [escape] + functions.filter { !$0.isHidden }
        bar.append(expand)
        for (button, frame) in zip(bar, layout.functions) { button.frame = frame }
        for (button, frame) in zip(actions, layout.actions) { button.frame = frame }
        for (button, frame) in zip(spells, layout.spells) { button.frame = frame }
        for button in buttons + extras {
            if button === autoRun {
                let x = right ? bounds.width - 58 : 8
                button.frame = CGRect(x: x, y: max(0, layout.stick.minY - 44), width: 50, height: 40)
            } else {
                let base = extras.contains(button) ? CGRect(x: bounds.midX - 26, y: bounds.midY - 26, width: 52, height: 52) : button.frame
                button.frame = button.item.frame(base, in: bounds.size)
            }
        }
        for i in wheel.indices { wheel[i].frame = actions[i + 1].frame }
    }

    func reset() {
        setAiming(false)
        joystick.cancelInput()
        for button in buttons + extras { button.reset() }
        setTargeting(false)
        toggleFunctions(close: true)
        InputStateManager.shared.releaseAll()
    }
}
