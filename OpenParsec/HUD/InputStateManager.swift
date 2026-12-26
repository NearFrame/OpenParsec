import Foundation
import ParsecSDK

/// Gestor centralizado de estado de inputs del teclado.
///
/// Evita KeyDown duplicados y KeyUp incorrectos cuando varios controles
/// comparten la misma tecla. Cada tecla se referencia por origen (source id):
/// si dos controles mantienen presionada la misma tecla, liberar uno no
/// libera la tecla hasta que el último origen la suelte.
///
/// Todas las llamadas al SDK se efectúan en el hilo principal.
final class InputStateManager {
    static let shared = InputStateManager()

    // código de tecla (ParsecKeycode / HID usage) -> conjunto de orígenes activos que la mantienen presionada
    private var pressedKeys: [UInt32: Set<String>] = [:]
    private let lock = NSLock()
    private var mouseSources: [UInt32: Set<String>] = [:]

    // A HUD hold and a cursor gesture can own the same mouse button.
    func mouse(_ button: ParsecMouseButton, down: Bool, source: String) {
        let code = button.rawValue
        lock.lock()
        let previous = mouseSources[code] ?? []
        var next = previous
        if down { next.insert(source) } else { next.remove(source) }
        mouseSources[code] = next.isEmpty ? nil : next
        lock.unlock()
        guard previous.isEmpty != next.isEmpty else { return }
        #if DEBUG
        print("[HUD] mouse \(code) \(down) \(source)")
        #endif
        // Keep mouse transitions ordered with keyboard modifiers on the main queue.
        DispatchQueue.main.async {
            let info = CParsec.mouseInfo
            if down && source.hasPrefix("hud") && !info.mousePositionRelative {
                // With no visible cursor the game's reticle is at the stream center.
                let center = info.cursorHidden || (info.mouseX <= 1 && info.mouseY <= 1)
                let x = center ? Int32(CParsec.clientWidth / 2) : info.mouseX
                let y = center ? Int32(CParsec.clientHeight / 2) : info.mouseY
                CParsec.sendMouseMessage(button, x, y, true)
            } else {
                CParsec.sendMouseClickMessage(button, down)
            }
        }
    }

    private init() {}

    /// Notifica que una tecla ha sido presionada por un origen dado.
    /// Solo envía KeyDown al host si es el primer origen en presionar esa tecla.
    func keyDown(keyCode: UInt32, source: String) {
        lock.lock()
        let sources = pressedKeys[keyCode, default: Set()]
        let wasEmpty = sources.isEmpty
        pressedKeys[keyCode] = sources.union([source])
        lock.unlock()

        guard wasEmpty else { return }

        DispatchQueue.main.async {
            #if DEBUG
            print("[HUD] down \(keyCode)")
            #endif
            CParsec.sendKeyboardMessage(keyCode: keyCode, pressed: true)
        }
    }

    /// Notifica que una tecla ha sido liberada por un origen dado.
    /// Solo envía KeyUp al host cuando el último origen la suelta.
    func keyUp(keyCode: UInt32, source: String) {
        lock.lock()
        var sources = pressedKeys[keyCode, default: Set()]
        guard sources.remove(source) != nil else {
            lock.unlock()
            return
        }
        if sources.isEmpty {
            pressedKeys.removeValue(forKey: keyCode)
        } else {
            pressedKeys[keyCode] = sources
        }
        let isLast = sources.isEmpty
        lock.unlock()

        guard isLast else { return }

        DispatchQueue.main.async {
            #if DEBUG
            print("[HUD] up \(keyCode)")
            #endif
            CParsec.sendKeyboardMessage(keyCode: keyCode, pressed: false)
        }
    }

    /// Libera todas las teclas asociadas a un origen dado.
    func release(source: String) {
        var keysToRelease: [UInt32] = []
        lock.lock()
        for (keyCode, sources) in pressedKeys where sources.contains(source) {
            var updated = sources
            updated.remove(source)
            if updated.isEmpty {
                keysToRelease.append(keyCode)
                pressedKeys.removeValue(forKey: keyCode)
            } else {
                pressedKeys[keyCode] = updated
            }
        }
        lock.unlock()

        for keyCode in keysToRelease {
            DispatchQueue.main.async {
                CParsec.sendKeyboardMessage(keyCode: keyCode, pressed: false)
            }
        }
    }

    /// Libera todas las teclas presionadas independientemente del origen.
    /// Se invoca ante interrupciones: segundo plano, desconexión, cancelación de toque, etc.
    func releaseAll() {
        var keysToRelease: [UInt32] = []
        lock.lock()
        keysToRelease = Array(pressedKeys.keys)
        pressedKeys.removeAll()
        let mouseCodes = Array(mouseSources.keys)
        mouseSources.removeAll()
        lock.unlock()

        for code in mouseCodes {
            DispatchQueue.main.async {
                CParsec.sendMouseClickMessage(ParsecMouseButton(rawValue: code), false)
            }
        }
        for keyCode in keysToRelease {
            DispatchQueue.main.async {
                CParsec.sendKeyboardMessage(keyCode: keyCode, pressed: false)
            }
        }
    }

    /// Devuelve true si la tecla está presionada por al menos un origen.
    func isPressed(keyCode: UInt32) -> Bool {
        lock.lock()
        let pressed = pressedKeys[keyCode, default: Set()].isEmpty == false
        lock.unlock()
        return pressed
    }
}