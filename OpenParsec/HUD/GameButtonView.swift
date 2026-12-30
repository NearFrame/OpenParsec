import UIKit
import ParsecSDK

final class GameButtonView: UILabel {
    let identifier: String
    private let source = "hud." + UUID().uuidString
    var item = HUDItem() { didSet { alpha = item.opacity; updateAppearance(); setNeedsLayout() } }
    private var lastTap: TimeInterval?
    private var secondaryTap = false
    private var customDown = false
    private let code: UInt32?
    var onPress: (() -> Void)?
    var onLift: (() -> Void)?
    var onRelease: (() -> Void)?
    var highlightedInput = false { didSet { updateAppearance() } }
    private var finger: UITouch?
    var onCancel: (() -> Void)?

    init(_ title: String, _ code: UInt32? = nil) {
        identifier = title
        self.code = code
        super.init(frame: .zero)
        text = title
        textAlignment = .center
        textColor = .white
        adjustsFontSizeToFitWidth = true
        isUserInteractionEnabled = true
        accessibilityTraits = .button
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.5).cgColor
        clipsToBounds = true
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("Use init(_:_:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = item.round ? bounds.height / 2 : min(14, bounds.height * 0.3)
        font = .systemFont(ofSize: min(17, bounds.height * 0.37), weight: .bold)
    }

    private func updateAppearance() {
        backgroundColor = highlightedInput ? UIColor(red: 0.82, green: 0.63, blue: 1, alpha: 1) : (finger == nil ? HUDItem.colors[item.color].withAlphaComponent(item.color == 0 ? 0.48 : 0.8) : .systemBlue)
        textColor = highlightedInput ? .black : .white
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard finger == nil, let touch = touches.first(where: { $0.type == .direct }) else { return }
        finger = touch
        updateAppearance()
        if UserDefaults.standard.bool(forKey: "hud.haptics") { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        secondaryTap = item.secondary != 0 && touch.timestamp - (lastTap ?? -1) < 0.29
        lastTap = secondaryTap ? nil : touch.timestamp
        if secondaryTap { pulse(item.secondary); return }
        if item.action != 0 {
            if item.mode == "Pulsar" || item.action <= -6 { pulse(item.action) }
            else {
                customDown = item.mode != "Alternar" || !customDown
                highlightedInput = customDown && item.mode == "Alternar"
                send(item.action, customDown, source)
            }
            return
        }
        onPress?()
        if let code { InputStateManager.shared.keyDown(keyCode: code, source: source) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger, touches.contains(finger) else { return }
        finish()
        if !secondaryTap && item.action == 0 { onRelease?() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        onCancel?()
    }

    private func send(_ action: Int, _ down: Bool, _ owner: String) {
        let input = InputStateManager.shared
        if action <= -6 {
            if down { DispatchQueue.main.async { CParsec.sendWheelMsg(x: 0, y: action == -6 ? -120 : 120) } }
        } else if action < 0 {
            input.mouse(ParsecMouseButton(rawValue: UInt32(-action)), down: down, source: owner)
        } else if down {
            input.keyDown(keyCode: UInt32(action), source: owner)
        } else {
            input.keyUp(keyCode: UInt32(action), source: owner)
        }
    }

    private func pulse(_ action: Int) {
        let owner = source + UUID().uuidString
        send(action, true, owner)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) { [self] in send(action, false, owner) }
    }

    func reset() {
        finish()
        lastTap = nil
        if customDown {
            send(item.action, false, source)
            customDown = false
            highlightedInput = false
        }
    }

    private func finish() {
        guard finger != nil else { return }
        finger = nil
        updateAppearance()
        guard !secondaryTap else { return }
        if item.action != 0 {
            if customDown && item.mode == "Mantener" {
                send(item.action, false, source)
                customDown = false
            }
            return
        }
        if let code { InputStateManager.shared.keyUp(keyCode: code, source: source) }
        onLift?()
    }
}
