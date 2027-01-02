import UIKit
import SwiftUI
import Combine
import AVFoundation
import GLKit
import ParsecSDK

protocol RenderLoop: AnyObject {
	var isPaused: Bool { get set }
}

extension GLKViewController: RenderLoop {}

enum StreamOverlay {
	case hidden, lost, noNetwork, reconnecting, waitingForPicture

	var isReconnecting: Bool { self == .reconnecting || self == .waitingForPicture }
}

class ParsecBackgroundManager: ObservableObject {
	static let shared = ParsecBackgroundManager()

	private(set) var hasActiveConnection = false
	private(set) var endedByUser = false
	private(set) var lastPeerId: String? {
		didSet { UserDefaults.standard.set(lastPeerId, forKey: "lastConnectedPeerId") }
	}
	private(set) var resumeOnLaunch: Bool {
		get { UserDefaults.standard.bool(forKey: "resumeLastHost") }
		set { UserDefaults.standard.set(newValue, forKey: "resumeLastHost") }
	}
	var lastHostname: String? {
		didSet {
			UserDefaults.standard.set(lastHostname, forKey: "lastConnectedHostname")
			updateShortcut()
			updateSuggestion()
		}
	}
	private var didDisconnectDueToBackground = false
	private(set) var isReconnecting = false
	var reconnectCount = ReconnectCount()
	var resumedAt: Date?
	var isPaused = false
	private var holdTask: UIBackgroundTaskIdentifier = .invalid
	private var audioCheck: Timer?
	var streamMuted = false
	private var backgroundAt: Date?
	private var endedInBackground = false
	var onResumeEndedSession: (() -> Void)?
	var onEndedInBackground: (() -> Void)?
	var onNextFrame: (() -> Void)?
	var onRendererFallback: (() -> Void)?
	var onSilentDisconnect: (() -> Void)?
	weak var glkViewController: RenderLoop?

	@Published var overlay = StreamOverlay.hidden
	@Published var showEnded = false
	@Published var endedText = ""
	let polled = PassthroughSubject<ParsecClientStatus, Never>()
	private weak var streamController: ParsecViewController?
	private var pollTimer: Timer?
	private var networkFailureSince: Date?
	private var frameHeld = false
	private var liveSince: CFTimeInterval?
	private var seenInterfaceChanges = 0

	var onShouldReconnect: ((String) -> Void)?
	var onShortcutReconnect: (() -> Void)?
	var reconnectPending = false
	static let reconnectShortcut = "reconnect"
	static let reconnectActivity = "com.aigch.OpenParsec.reconnect"
	private var suggestion: NSUserActivity?

	var isMarkedForReconnect: Bool {
		return didDisconnectDueToBackground || isReconnecting
	}

	private init() {
		lastPeerId = UserDefaults.standard.string(forKey: "lastConnectedPeerId")
		lastHostname = UserDefaults.standard.string(forKey: "lastConnectedHostname")
		NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
			self?.audioInterrupted(note)
		}
	}

	private func audioInterrupted(_ note: Notification) {
		guard hasActiveConnection, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
		if type == .began {
			appNote("[audio] interrupted")
			return
		}
		appNote("[audio] interruption ended, restarting the audio")
		try? AVAudioSession.sharedInstance().setActive(true)
		CParsec.restartAudio()
	}

	func updateShortcut() {
		UIApplication.shared.shortcutItems = lastHostname.map { [UIApplicationShortcutItem(type: Self.reconnectShortcut, localizedTitle: localizedFormat("Reconnect to %@", $0), localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "arrow.clockwise"), userInfo: nil)] }
	}

	private func updateSuggestion() {
		suggestion?.invalidate()
		suggestion = nil
		guard let host = lastHostname else {
			NSUserActivity.deleteSavedUserActivities(withPersistentIdentifiers: [Self.reconnectActivity]) { }
			return
		}
		let activity = NSUserActivity(activityType: Self.reconnectActivity)
		activity.title = localizedFormat("Reconnect to %@", host)
		activity.isEligibleForPrediction = true
		activity.persistentIdentifier = Self.reconnectActivity
		activity.becomeCurrent()
		suggestion = activity
	}

	func connectionDidStart() {
		hasActiveConnection = true
		didDisconnectDueToBackground = false
		isReconnecting = false
		isPaused = false
	}

	func connectionDidGoLive(peerId: String, hostname: String) {
		endedByUser = false
		overlay = .hidden
		showEnded = false
		lastPeerId = peerId
		lastHostname = hostname
		resumeOnLaunch = true
	}

	func connectionDidEnd() {
		hasActiveConnection = false
		isPaused = false
	}

	func startPolling(_ controller: ParsecViewController) {
		streamController = controller
		networkFailureSince = nil
		frameHeld = false
		liveSince = nil
		seenInterfaceChanges = NetworkWatcher.shared.interfaceChanges
		pollTimer?.invalidate()
		let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
		RunLoop.main.add(timer, forMode: .common)
		pollTimer = timer
	}

	func stopPolling() {
		pollTimer?.invalidate()
		pollTimer = nil
	}

	private func holdFrame(_ hold: Bool) {
		var pumping = false
		if #available(iOS 15.0, *) { pumping = PictureInPictureManager.shared.isPumping }
		if hold {
			frameHeld = true
			if !pumping { glkViewController?.isPaused = true }
		} else if frameHeld {
			frameHeld = false
			if !pumping { glkViewController?.isPaused = false }
		}
	}

	private func pictureBack() {
		guard overlay.isReconnecting, liveSince != nil else { return }
		onNextFrame = nil
		liveSince = nil
		withAnimation(.easeOut(duration: 0.3)) { overlay = .hidden }
		appNote("[reconnect] picture back")
	}

	private func poll() {
		guard UIApplication.shared.applicationState != .inactive else { return }
		if showEnded || isPaused || endedByUser {
			return
		}

		var pcs = ParsecClientStatus()
		var status = CParsec.getStatusEx(&pcs)
		// the sdk can still say OK after we called it lost, keep it lost until the next try
		if status == PARSEC_OK && reconnectCount.waiting { status = NETWORK_ERR_INTERRUPTED }

		var pipActive = false
		if #available(iOS 15.0, *) {
			pipActive = PictureInPictureManager.shared.isPiPActive
		}
		let offline = NetworkWatcher.shared.noNetwork

		if overlay == .noNetwork {
			if offline {
				holdFrame(true)
				return
			}
			overlay = .hidden
			if let peerId = lastPeerId {
				appNote("[reconnect] network back, reconnecting")
				overlay = .reconnecting
				streamController?.resetKeyState()
				CParsec.reconnect(peerId)
				reconnectCount.start(attempt: 1)
				return
			}
		}

		if status == PARSEC_OK && !overlay.isReconnecting && !pipActive {
			if offline {
				appNote("[stream] no network, not waiting on sdk")
				status = NETWORK_ERR_INTERRUPTED
			} else if SettingsHandler.autoReconnect && NetworkWatcher.shared.interfaceChanges != seenInterfaceChanges {
				appNote("[stream] network interface changed, reconnecting")
				status = NETWORK_ERR_INTERRUPTED
			}
		}
		if NetworkWatcher.shared.interfaceChanges != seenInterfaceChanges {
			reconnectCount.reset()
			seenInterfaceChanges = NetworkWatcher.shared.interfaceChanges
		}

		var lostSince: Date?
		if status == PARSEC_OK && pcs.networkFailure && !overlay.isReconnecting && !pipActive {
			if networkFailureSince == nil { networkFailureSince = Date() }
			let lost = Date().timeIntervalSince(networkFailureSince!)
			let justResumed = Date().timeIntervalSince(resumedAt ?? .distantPast) < 10
			if overlay != .lost { overlay = .lost }
			if lost >= 3 || justResumed {
				lostSince = networkFailureSince
				networkFailureSince = nil
				overlay = .hidden
				resumedAt = nil
				status = NETWORK_ERR_INTERRUPTED
				appNote("[stream] network failure held, treating it as a lost connection")
			}
		} else {
			networkFailureSince = nil
			if overlay == .lost { overlay = .hidden }
		}

		if status != PARSEC_OK {
			liveSince = nil
			if overlay == .waitingForPicture { overlay = .reconnecting }
			onNextFrame = nil
			holdFrame(true)
			if isMarkedForReconnect {
				return
			}

			if offline && !pipActive {
				overlay = .hidden
				if SettingsHandler.autoReconnect && lastPeerId != nil {
					reconnectCount.reset()
					overlay = .noNetwork
					appNote("[stream] no network, waiting")
					return
				}
				appNote("[stream] ended, no network, alert")
				endedText = localizedString("No network connection")
				showEnded = true
				return
			}

			let setupFailure = overlay.isReconnecting && !reconnectCount.waiting ? CParsec.setupError.flatMap { $0.at > reconnectCount.startedAt ? $0.line : nil } : nil

			if overlay.isReconnecting && setupFailure == nil {
				if status == PARSEC_CONNECTING && reconnectCount.running(within: 15) { return }
				if status == CONNECT_WRN_APPROVAL && reconnectCount.running(within: 60) { return }
			}

			// PiP: connection died (screen lock killed GPU). Kill connection+audio once,
			// subsequent polls exit via isMarkedForReconnect above.
			if pipActive && !reconnectCount.waiting {
				appNote("[stream] lost during picture in picture, status %d, reconnect owed", status.rawValue)
				CParsec.disconnect()
				try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
				connectionDidEnd()
				markForReconnect()
				return
			}

			let signInLost = overlay.isReconnecting && [WS_ERR_READ, WS_ERR_WRITE, WS_ERR_CONNECT, WS_ERR_CLOSE, WS_ERR_INVALID_MSG].contains(status)
			let retrySetupOnce = (setupFailure != nil || signInLost) && reconnectCount.attempts == 0
			let approvalSetupFailed = status == CONNECT_WRN_APPROVAL && setupFailure != nil && reconnectCount.attempts < 3
			if SettingsHandler.autoReconnect || retrySetupOnce, !status.isPermanentFailure || approvalSetupFailed, let peerId = lastPeerId {
				switch reconnectCount.next(lostSince: lostSince) {
				case .wait:
					if !overlay.isReconnecting { overlay = .reconnecting }
					return
				case .retry:
					if let setupFailure {
						appNote("[reconnect] attempt %d after status %d, SDK setup failed: %@", reconnectCount.attempts, status.rawValue, setupFailure)
					} else {
						appNote("[reconnect] attempt %d after status %d", reconnectCount.attempts, status.rawValue)
					}
					overlay = .reconnecting
					streamController?.resetKeyState()
					CParsec.reconnect(peerId)
					reconnectCount.start()
					return
				case .giveUp:
					break
				}
			}

			overlay = .hidden
			let silent = SettingsHandler.autoReconnect && !SettingsHandler.errorPrompts && !status.isPermanentFailure
			appNote("[stream] ended, status %d, %@", status.rawValue, localizedString(silent ? "silent" : "alert"))
			if silent {
				// silent: auto-reconnect spent its retries, dont nag with an alert
				onSilentDisconnect?()
			} else {
				if status == CONNECT_WRN_APPROVAL { CParsec.disconnect() }
				endedText = status.connectionMessage()
				showEnded = true
			}
			return
		}

		holdFrame(overlay == .lost)

		if overlay.isReconnecting {
			if liveSince == nil {
				liveSince = CACurrentMediaTime()
				withAnimation(.easeInOut(duration: 0.2)) { overlay = .waitingForPicture }
				onNextFrame = { [weak self] in self?.pictureBack() }
				reconnectCount.wentLive()
				appNote("[reconnect] live again")
				ParsecView.getHostUserData()
				// SDK forgets stream dims on reconnect, re-send them so the frame fills not corners
				if let vc = streamController {
					let viewport = vc.streamViewportFrame(in: vc.view.bounds)
					CParsec.setFrame(viewport.width, viewport.height, UIScreen.main.scale)
				}
			}
			if CParsec.runningRenderer != .metal || CACurrentMediaTime() - liveSince! > 6 {
				pictureBack()
			}
		}

		polled.send(pcs)
	}

	func sceneDidBecomeActive() {
		audioCheck?.invalidate()
		audioCheck = nil
		// Takes priority over isPiPActive check because stopPiP() is async
		if didDisconnectDueToBackground, let peerId = lastPeerId {
			didDisconnectDueToBackground = false
			isReconnecting = true

			DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
				self?.onShouldReconnect?(peerId)
			}
		}
	}

	func pauseInBackground(hold: Bool) {
		glkViewController?.isPaused = true
		CParsec.sendReleaseMessage()
		isPaused = true
		if hold && SettingsHandler.backgroundAudio && !streamMuted {
			keepAudioInBackground()
		} else {
			CParsec.pause()
			if hold { holdSessionInBackground() }
		}
	}

	private func keepAudioInBackground() {
		CParsec.pause(video: true, audio: false)
		try? AVAudioSession.sharedInstance().setActive(true)
		if backgroundAt == nil { backgroundAt = Date() }
		var failingSince: Date?
		audioCheck?.invalidate()
		audioCheck = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
			var pcs = ParsecClientStatus()
			let status = CParsec.getStatusEx(&pcs)
			let decodeError = (DECODE_ERR_BUFFER.rawValue...DECODE_ERR_INIT.rawValue).contains(status.rawValue)
			if (status == PARSEC_OK || decodeError) && !pcs.networkFailure {
				failingSince = nil
				return
			}
			if failingSince == nil { failingSince = Date() }
			if (status != PARSEC_OK && !decodeError) || Date().timeIntervalSince(failingSince!) >= 10 {
				self?.endSessionInBackground("the stream stopped while its audio played")
			}
		}
		appNote("[background] audio stays on, video paused")
	}

	func holdSessionInBackground() {
		guard holdTask == .invalid else { return }
		backgroundAt = Date()
		holdTask = UIApplication.shared.beginBackgroundTask(withName: "stream") { [weak self] in
			self?.endSessionInBackground("background time ran out")
		}
		guard holdTask != .invalid else {
			endSessionInBackground("no background time")
			return
		}
		appNote("[background] holding stream")
	}

	private func endSessionInBackground(_ reason: String) {
		if hasActiveConnection && !endedInBackground {
			appNote("[background] %@, ending stream", localizedString(reason))
			CParsec.disconnect()
			isPaused = true
			endedInBackground = true
			onEndedInBackground?()
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
			for scene in UIApplication.shared.connectedScenes {
				UIApplication.shared.requestSceneSessionRefresh(scene.session)
			}
		}
		endHoldTask()
	}

	private func endHoldTask() {
		audioCheck?.invalidate()
		audioCheck = nil
		guard holdTask != .invalid else { return }
		UIApplication.shared.endBackgroundTask(holdTask)
		holdTask = .invalid
	}

	func sceneWillEnterForeground() {
		guard backgroundAt != nil else { return }
		backgroundAt = nil
		endHoldTask()
		if endedInBackground {
			endedInBackground = false
			isPaused = false
			appNote("[foreground] stream ended in the background")
			glkViewController?.isPaused = false
			onResumeEndedSession?()
		} else if hasActiveConnection {
			appNote("[foreground] stream held, resuming")
		}
	}

	func markForReconnect() {
		guard lastPeerId != nil else { return }
		didDisconnectDueToBackground = true
	}

	func endSession() {
		didDisconnectDueToBackground = false
		endedByUser = true
		endedInBackground = false
		isReconnecting = false
		reconnectCount.reset()
		resumeOnLaunch = false
	}

	func disableAutoReconnect() {
		endSession()
		lastPeerId = nil
		lastHostname = nil
	}
}
