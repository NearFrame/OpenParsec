import Foundation

struct ConnectionAttemptPolicy {
	private(set) var activePolls = 0
	static let timeoutPolls = 30

	mutating func tick(isActive: Bool) -> Bool {
		guard isActive else { return false }
		activePolls += 1
		return true
	}

	var timedOut: Bool { activePolls >= Self.timeoutPolls }

	static func shouldRetry(isPeerFailure: Bool, alreadyRetried: Bool) -> Bool {
		isPeerFailure && !alreadyRetried
	}
}

struct ConnectAttempt {
	let hostname: String
	let retried: Bool
	let startedAt = Date()
	var polls = 0
	var approvalPolls = 0
	var policy = ConnectionAttemptPolicy()

	var waitingForApproval: Bool { approvalPolls > 0 }
}

struct ReconnectCount {
	enum Next { case wait, retry, giveUp }

	private(set) var attempts = 0
	private(set) var startedAt = Date()
	private(set) var waiting = false
	// a short OK must not shorten the next wait, only 5 good seconds clear this
	private var triesSinceStable = 0
	private var liveAt: Date?
	private var lostAt = Date.distantPast
	private var firstTryAt = Date.distantPast

	mutating func reset() {
		attempts = 0
		triesSinceStable = 0
		waiting = false
		liveAt = nil
	}

	mutating func wentLive() {
		attempts = 0
		liveAt = Date()
	}

	mutating func start(attempt: Int? = nil) {
		if let attempt {
			attempts = attempt
			triesSinceStable = attempt
			firstTryAt = Date()
		}
		waiting = false
		liveAt = nil
		startedAt = Date()
	}

	func running(within seconds: TimeInterval) -> Bool {
		Date().timeIntervalSince(startedAt) < seconds
	}

	mutating func next(lostSince: Date? = nil) -> Next {
		let now = Date()
		if let liveAt {
			lostAt = lostSince ?? now
			if lostAt.timeIntervalSince(liveAt) >= 5 { triesSinceStable = 0 }
			self.liveAt = nil
		}
		// nothing is tried while the app is away, allow one more after that
		guard attempts == 0 || now.timeIntervalSince(firstTryAt) < 120 || !running(within: 30) else {
			reset()
			return .giveUp
		}
		let gap: TimeInterval = triesSinceStable == 0 ? 0 : triesSinceStable == 1 ? 2 : 5
		if now.timeIntervalSince(max(startedAt, lostAt)) < gap {
			waiting = lostAt > startedAt
			return .wait
		}
		if attempts == 0 { firstTryAt = now }
		attempts += 1
		triesSinceStable += 1
		return .retry
	}
}
