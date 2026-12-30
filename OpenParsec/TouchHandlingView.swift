import ParsecSDK
import UIKit

class TouchController {

	func onTouch(typeOfTap: Int, location: CGPoint, state: UIGestureRecognizer.State) {

		let x = Int32(location.x)
		let y = Int32(location.y)

		// Send the mouse input to the host
		let parsecTap = ParsecMouseButton(rawValue: UInt32(typeOfTap))
		switch state {
			case .began:
				CParsec.sendMouseMessage(parsecTap, x, y, true)
			case .changed:
				CParsec.sendMousePosition(x, y)
			case .ended, .cancelled:
				CParsec.sendMouseMessage(parsecTap, x, y, false)
			default:
				break
		}
	}

	func onTap(typeOfTap: Int, location: CGPoint) {

		let parsecTap = ParsecMouseButton(rawValue: UInt32(typeOfTap))

		if SettingsHandler.cursorMode == .direct {
			CParsec.sendMousePosition(Int32(location.x), Int32(location.y))
		}
		let source = UUID().uuidString
		InputStateManager.shared.mouse(parsecTap, down: true, source: source)
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
			InputStateManager.shared.mouse(parsecTap, down: false, source: source)
		}
	}

	public func viewDidLoad() { }

}
