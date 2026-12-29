import UIKit
import LocalAuthentication

// Covers the app while it is in the background, so the snapshot iOS keeps for the app switcher
// never holds the remote desktop. With App Lock on, the cover stays until Face ID, Touch ID or
// the device passcode succeeds.
final class AppLock {
	static let shared = AppLock()

	private let stateLock = NSLock()
	private var locked = false
	// Read from whichever thread is sending input.
	private(set) var isLocked: Bool {
		get {
			stateLock.lock()
			defer { stateLock.unlock() }
			return locked
		}
		set {
			stateLock.lock()
			locked = newValue
			stateLock.unlock()
		}
	}

	private weak var appWindow: UIWindow?
	private var coverWindow: UIWindow?
	private var promptDue = false
	private var prompting = false

	var isAvailable: Bool {
		LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
	}

	func attach(to window: UIWindow) {
		appWindow = window
		if SettingsHandler.appLock {
			lock()
		}
	}

	func sceneDidEnterBackground() {
		if SettingsHandler.appLock {
			lock()
		} else {
			showCover()
		}
	}

	func sceneWillEnterForeground() {
		if !isLocked {
			hideCover()
		}
	}

	func sceneDidBecomeActive() {
		// The system prompt itself makes the scene inactive and active again, so ask once per
		// lock. After a cancelled prompt the Unlock button asks again.
		guard isLocked, promptDue else { return }
		promptDue = false
		unlock()
	}

	// Asks for authentication in both directions, so turning the lock on proves it can be
	// opened and someone handed an unlocked device cannot turn it off.
	func setEnabled(_ enabled: Bool) {
		authenticate(reason: localizedString("Change App Lock")) { success in
			if success {
				SettingsHandler.appLock = enabled
			}
		}
	}

	private func lock() {
		isLocked = true
		promptDue = true
		showCover()
	}

	private func unlock() {
		authenticate(reason: localizedString("Unlock OpenParsec")) { [weak self] success in
			guard let self = self, success else { return }
			// A result that arrives after the app left again must not open the next session.
			guard UIApplication.shared.applicationState != .background else {
				self.promptDue = true
				return
			}
			self.isLocked = false
			self.hideCover()
		}
	}

	private func authenticate(reason: String, completion: @escaping (Bool) -> Void) {
		guard !prompting else { return }
		let context = LAContext()
		var error: NSError?
		guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
			// Removing the device passcode requires knowing it, so refusing here would only
			// shut the owner out.
			completion(error?.code == LAError.passcodeNotSet.rawValue)
			return
		}
		prompting = true
		context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
			DispatchQueue.main.async {
				self.prompting = false
				completion(success)
			}
		}
	}

	private func showCover() {
		guard let scene = appWindow?.windowScene else { return }
		let window = coverWindow ?? UIWindow(windowScene: scene)
		coverWindow = window
		window.windowLevel = .alert + 1
		window.overrideUserInterfaceStyle = .dark
		window.tintColor = UIColor(named: "AccentColor")
		// Unlocked, the cover matches the screen under it. The lock screen always leaves a way out.
		let hidesStatusBar = !isLocked && scene.statusBarManager?.isStatusBarHidden == true
		window.rootViewController = CoverViewController(hidesStatusBar: hidesStatusBar, unlock: isLocked ? { [weak self] in self?.unlock() } : nil)
		if isLocked {
			// Taking key status keeps typed text away from the window underneath.
			window.makeKeyAndVisible()
		} else {
			window.isHidden = false
		}
		window.layoutIfNeeded()
	}

	private func hideCover() {
		guard let window = coverWindow else { return }
		let wasKey = window.isKeyWindow
		window.isHidden = true
		window.rootViewController = nil
		coverWindow = nil
		if wasKey {
			appWindow?.makeKey()
		}
	}
}

private final class CoverViewController: UIViewController {
	private let hidesStatusBar: Bool
	private let unlock: (() -> Void)?

	init(hidesStatusBar: Bool, unlock: (() -> Void)?) {
		self.hidesStatusBar = hidesStatusBar
		self.unlock = unlock
		super.init(nibName: nil, bundle: nil)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) is not used")
	}

	override var prefersStatusBarHidden: Bool { hidesStatusBar }

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = UIColor(named: "BackgroundGray") ?? .black

		let icon = UIImageView(image: UIImage(named: "IconTransparent"))
		icon.contentMode = .scaleAspectFit
		icon.widthAnchor.constraint(equalToConstant: 80).isActive = true
		icon.heightAnchor.constraint(equalToConstant: 80).isActive = true

		let stack = UIStackView(arrangedSubviews: [icon])
		stack.axis = .vertical
		stack.alignment = .center
		stack.spacing = 24
		stack.translatesAutoresizingMaskIntoConstraints = false

		if unlock != nil {
			var configuration = UIButton.Configuration.filled()
			configuration.title = localizedString("Unlock")
			configuration.image = UIImage(systemName: "lock.fill")
			configuration.imagePadding = 8
			let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.unlock?() })
			stack.addArrangedSubview(button)
		}

		view.addSubview(stack)
		NSLayoutConstraint.activate([
			stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
			stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
		])
	}
}
