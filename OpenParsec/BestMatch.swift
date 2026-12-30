import ParsecSDK
import UIKit

struct PictureSize: Codable, Equatable {
	var width: Int
	var height: Int

	/// Asking for 0 leaves the computer at its own size.
	static let unchanged = PictureSize(width: 0, height: 0)

	// Encoders round the edges off some sizes.
	private static let slack = 16

	func isClose(to other: PictureSize) -> Bool {
		abs(width - other.width) <= Self.slack && abs(height - other.height) <= Self.slack
	}

	func fits(in other: PictureSize) -> Bool {
		width <= other.width + Self.slack && height <= other.height + Self.slack
	}
}

/// Decides which picture size to ask a computer for, and which sizes to offer for it.
///
/// A computer doesn't say what its display can show, and a size that is too big can leave the display blank and the
/// stream broken. So this looks at the computer's own size before asking for another, checks the picture that
/// comes back after each request, and remembers what didn't work.
enum BestMatch {
	private struct Computer: Codable {
		/// The biggest picture it has shown at its own size.
		var own: PictureSize?
		/// Sizes it didn't switch to, or that this device couldn't decode.
		var unusable: [PictureSize] = []
		/// False for a computer that ignores every request, as a Mac does.
		var canChange: Bool?

		func offers(_ resolution: ParsecResolution) -> Bool {
			if resolution == .best || resolution == .host { return true }
			return canChange != false && !unusable.contains(resolution.size) && (own.map(resolution.size.fits) ?? true)
		}
	}

	private static let common = [(3840, 2160), (2560, 1600), (2560, 1440), (1920, 1200), (1920, 1080), (1280, 800), (1280, 720)]
		.map { PictureSize(width: $0.0, height: $0.1) }
	private static let mostCommon = PictureSize(width: 1920, height: 1080)

	static var onKeptOwnSize: (() -> Void)?
	static var onFellBack: ((_ failed: ParsecResolution) -> Void)?

	private static var peerID = ""
	private static var askedAt: CFTimeInterval = 0
	private static var checked = false
	/// What was set before the resolution picked in the last few seconds.
	private static var replaced: ParsecResolution?
	/// How often the stream broke at the size being asked for now, and when that and the trouble as a whole began.
	private static var failures = 0
	private static var sizeSince: CFTimeInterval = 0
	private static var troubleSince: CFTimeInterval?
	/// A computer keeps the size it had when the stream broke, and asking it for its own size doesn't undo that.
	private static var ownFailed = false

	// MARK: - What to ask for

	static var asked: PictureSize {
		guard computer.own != nil else { return ownFailed ? best : .unchanged }
		switch shown() {
		case .best:
			return best
		case .host:
			guard ownFailed else { return .unchanged }
			return computer.own.flatMap { computer.unusable.contains($0) ? nil : $0 } ?? best
		case let picked:
			return picked.size
		}
	}

	private static var best: PictureSize {
		guard computer.canChange != false else { return .unchanged }
		let left = candidates
		// Nearly every display has this size, so a computer that ignores it too is one that never changes.
		if computer.canChange == nil, !computer.unusable.isEmpty, left.contains(mostCommon) { return mostCommon }
		return left.first ?? .unchanged
	}

	private static var candidates: [PictureSize] {
		ranked(own: computer.own, pixels: UIScreen.app.nativeBounds.size, scale: UIScreen.app.nativeScale)
			.filter { !computer.unusable.contains($0) }
	}

	/// Best first. A size close to the screen's own stays sharp, and a similar shape leaves less of the screen black.
	static func ranked(own: PictureSize?, pixels: CGSize, scale: CGFloat) -> [PictureSize] {
		let width = max(pixels.width, pixels.height), height = min(pixels.width, pixels.height)
		func fit(_ size: PictureSize) -> CGFloat {
			min(width / CGFloat(size.width), height / CGFloat(size.height))
		}
		func cost(_ size: PictureSize) -> CGFloat {
			let shown = CGFloat(size.width * size.height) * fit(size) * fit(size) / (width * height)
			return abs(log2(fit(size))) + 2 * (1 - shown)
		}
		var sizes = common
		if let own {
			sizes = sizes.filter { $0.fits(in: own) }
			if !sizes.contains(where: own.isClose) { sizes.append(own) }
		}
		// More than three of the computer's pixels to a point is too small to read, which rules out the biggest on a phone.
		return sizes.filter { fit($0) * 3 >= scale }.sorted { cost($0) < cost($1) }
	}

	// MARK: - What to offer

	/// Between streams, `anywhere` offers what at least one computer can use.
	static func offered(anywhere: Bool = false) -> [ParsecResolution] {
		let known = anywhere ? Array(computers.values) : [computer]
		return ParsecResolution.resolutions.filter { resolution in
			known.isEmpty || known.contains { $0.offers(resolution) }
		}
	}

	/// The resolution in effect. A size this computer can't use stays saved for the others, with the best match used here.
	static func shown(anywhere: Bool = false) -> ParsecResolution {
		offered(anywhere: anywhere).contains(SettingsHandler.resolution) ? SettingsHandler.resolution : .best
	}

	// MARK: - Watching what comes back

	static func start(_ peerID: String) {
		if peerID != self.peerID {
			replaced = nil
			ownFailed = false
			troubleSince = nil
		}
		self.peerID = peerID
		requested()
	}

	static func requested() {
		askedAt = CACurrentMediaTime()
		checked = false
	}

	/// Call after a resolution is picked by hand.
	static func picked(replacing old: ParsecResolution) {
		replaced = old
		ownFailed = false
		troubleSince = nil
		if SettingsHandler.resolution == .best, computer.canChange == false {
			computer.canChange = nil
			computer.unusable = []
		}
	}

	/// Call regularly while there is a picture.
	static func saw(_ seen: PictureSize) {
		guard seen.width > 0, seen.height > 0 else { return }
		let waited = CACurrentMediaTime() - askedAt
		if waited > 8 {
			replaced = nil
			troubleSince = nil
			// It works after all.
			if computer.unusable.contains(where: seen.isClose) { computer.unusable.removeAll(where: seen.isClose) }
		}
		guard !checked else { return }
		let size = asked
		// Changing a display takes a computer a second or two.
		if size == .unchanged {
			guard waited > 2 else { return }
			learnOwn(seen)
		} else if seen.isClose(to: size) {
			if let own = computer.own {
				if !size.isClose(to: own) { computer.canChange = true }
			} else {
				learnOwn(seen)
			}
		} else {
			guard waited > 5 else { return }
			missed(size, seen)
		}
		checked = true
		if asked != size { ask() }
	}

	private static func learnOwn(_ seen: PictureSize) {
		if let own = computer.own {
			guard seen.width * seen.height > own.width * own.height else { return }
			// A bigger display, so what failed on the last one doesn't count.
			computer.unusable = []
		}
		computer.own = seen
		appNote("[picture] the computer's own size is %dx%d", seen.width, seen.height)
	}

	private static func missed(_ size: PictureSize, _ seen: PictureSize) {
		appNote("[picture] asked for %dx%d and got %dx%d", size.width, size.height, seen.width, seen.height)
		drop(size)
		guard computer.canChange == nil else { return }
		if let own = computer.own, !seen.isClose(to: own) {
			computer.canChange = true
		} else if candidates.isEmpty || computer.unusable.count > 1 && !candidates.contains(mostCommon) {
			computer.canChange = false
			onKeptOwnSize?()
		}
	}

	private static func drop(_ size: PictureSize) {
		let failed = shown()
		computer.unusable.append(size)
		if failed.size == size {
			if let replaced { SettingsHandler.resolution = computer.offers(replaced) ? replaced : .best }
			onFellBack?(failed)
		}
		replaced = nil
	}

	private static func ask() {
		CParsec.applyConfig()
		CParsec.updateHostVideoConfig()
	}

	// MARK: - When the stream breaks

	/// True if the size is the likely reason. Once a picture has been fine for a while, something else is.
	static func brokeStream(_ status: ParsecStatus) -> Bool {
		let justAsked = CACurrentMediaTime() - askedAt < 8
		if status.isScreenFailure { return justAsked && replaced != nil }
		return status.isDecodeFailure && (justAsked || CParsec.runningRenderer == .metal && !CParsec.pictureArrived)
	}

	/// Moves to a size that should work before reconnecting. Returns false when it's time to give up.
	static func recover() -> Bool {
		let now = CACurrentMediaTime()
		if troubleSince == nil {
			troubleSince = now
			startCounting()
		}
		guard now - troubleSince! < 30 else {
			// Nothing worked, so no size is to blame.
			troubleSince = nil
			computer.unusable = []
			computer.canChange = nil
			return false
		}
		failures += 1
		let size = asked
		ownFailed = true
		if size == .unchanged {
			startCounting()
			return true
		}
		// The computer needs time to change its display, so the first pictures after reconnecting can still be the old
		// size. Only a size picked just now is dropped at once.
		guard replaced != nil || failures > 2 && now - sizeSince > 6 else { return true }
		appNote("[picture] %dx%d broke the stream", size.width, size.height)
		computer.canChange = true
		drop(size)
		startCounting()
		return true

		func startCounting() {
			failures = 0
			sizeSince = now
		}
	}

	// MARK: - Remembering

	private static let savedKey = "computerSizes"

	private static var computers: [String: Computer] = {
		UserDefaults.standard.data(forKey: savedKey).flatMap { try? JSONDecoder().decode([String: Computer].self, from: $0) } ?? [:]
	}() {
		didSet { UserDefaults.standard.set(try? JSONEncoder().encode(computers), forKey: savedKey) }
	}

	// Each of a computer's displays has sizes of its own.
	private static var computer: Computer {
		get { computers[key] ?? Computer() }
		set { computers[key] = newValue }
	}

	private static var key: String {
		DataManager.model.output == "none" ? peerID : peerID + " " + DataManager.model.output
	}

	static func forgetAll() {
		computers = [:]
		UserDefaults.standard.removeObject(forKey: savedKey)
	}
}
