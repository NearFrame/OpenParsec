import SwiftUI
import ParsecSDK

struct MainView: View {
	var controller: ContentView?

	@State var refreshedAt: Date?
	@State var hosts: [IdentifiableHostInfo] = []
	private static var lastHosts: [IdentifiableHostInfo] = []
	private static var lastRefresh: Date?

	@State var userInfo: IdentifiableUserInfo?
	@State var friends: [IdentifiableUserInfo] = []

	@State var showBaseAlert: Bool = false
	@State var baseAlertText: String = ""

	@State var isConnecting: Bool = false
	@State var waitingForApproval: Bool = false
	@State var retryingConnect: Bool = false
	@State var connectPolls = 0
	@State var connectingToName: String = ""
	@State var pollTimer: Timer?
	@State var approvalStartedAt: Date?
	@State var connectStartedAt = Date()
	@State private var attemptPolicy = ConnectionAttemptPolicy()
	@State private var approvalPolls = 0
	@State private var showConnectionHelp = false

	@State var isRefreshing: Bool = false
	@State var refreshError: String?

	@State var inSettings: Bool = false
	@State private var inAccount = false
	@State var sessionExpired: Bool = false

	@State private var lastHostShown: String?
	@Environment(\.dynamicTypeSize) private var textSize
	@Environment(\.horizontalSizeClass) private var width

	init(_ controller: ContentView?) {
		self.controller = controller
	}

	// The last-used computer. Parsec may leave it out of the list while it is off, so fall back
	// to the saved name.
	private var recentHost: IdentifiableHostInfo? {
		guard let id = ParsecBackgroundManager.shared.lastPeerId, let name = lastHostShown else { return nil }
		return hosts.first { $0.id == id }
			?? IdentifiableHostInfo(id: id, hostname: name, user: UserInfo(id: 0, name: "", warp: false, team_id: ""), connections: 0, online: false)
	}

	private var otherHosts: [IdentifiableHostInfo] {
		let recent = recentHost?.id
		return hosts.filter { $0.id != recent }
	}

	var body: some View {
		Navigation {
			ScrollView {
				VStack(alignment: .leading, spacing: 24) {
					if sessionExpired {
						NoticeRow(text: localizedString("Your Parsec session expired"), action: "Sign In", perform: logout)
					} else if let refreshError {
						NoticeRow(text: refreshError, action: "Retry", perform: refreshHosts)
					}
					if let recentHost {
						RecentHostCard(host: recentHost, detail: detail(recentHost), connect: reconnectLastHost)
							.contextMenu {
								copyNameButton(recentHost)
								Toggle("Reconnect on app launch", isOn: Binding(
									get: { SettingsHandler.autoConnectOnLaunch },
									set: { SettingsHandler.autoConnectOnLaunch = $0 }
								))
								Button("Forget Last Computer", systemImage: "clock.badge.xmark", action: clearLastHost)
							}
					}
					if !otherHosts.isEmpty {
						VStack(alignment: .leading, spacing: 12) {
							if recentHost != nil {
								Text("Other computers").font(.title3.bold())
							}
							LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 560 : 300), spacing: 12)], spacing: 12) {
								ForEach(otherHosts) { host in
									HostRow(host: host, detail: detail(host)) { connectTo(host) }
										.contextMenu { copyNameButton(host) }
								}
							}
						}
					}
					if let refreshedAt, !hosts.isEmpty {
						Text("Updated at \(refreshedAt, style: .time)")
							.font(.footnote)
							.foregroundStyle(.secondary)
							.frame(maxWidth: .infinity)
					}
				}
				// The same side margins as the large title.
				.scenePadding(.horizontal)
				.padding(.vertical, 12)
				.frame(maxWidth: .infinity)
			}
			.overlay {
				if hosts.isEmpty && recentHost == nil && !sessionExpired && refreshError == nil {
					emptyState
				}
			}
			.navigationTitle("Computers")
			.refreshable {
				refreshHosts()
				while isRefreshing { try? await Task.sleep(nanoseconds: 100_000_000) }
			}
			.logoToolbar(showsName: width == .regular)
			.trailingToolbar {
				Button("Refresh", systemImage: "arrow.clockwise", action: refreshHosts)
					.disabled(isRefreshing)
					.keyboardShortcut("r")
			} second: {
				Button("Account", systemImage: "person.crop.circle") { inAccount = true }
				Button("Settings", systemImage: "gearshape") { withAnimation(.easeInOut(duration: 0.24)) { inSettings = true } }
					.keyboardShortcut(",")
			}
		}
		.disabled(isConnecting)
		.overlay {
			if isConnecting {
				VStack(spacing: 12) {
					ActivityIndicator(isAnimating: $isConnecting, style: .large, tint: .white)
					Text(waitingForApproval ? localizedFormat("Waiting for %@ to approve you...", connectingToName) : retryingConnect ? localizedFormat("%@ didn't answer, trying again...", connectingToName) : localizedFormat("Requesting connection to %@...", connectingToName))
						.font(.system(size: 16, weight: .medium))
						.foregroundColor(.white)
						.multilineTextAlignment(.center)
						.padding(.horizontal)
					Button(action: cancelConnection) {
						Text("Cancel")
							.font(.system(size: 15, weight: .semibold))
							.foregroundColor(.white)
							.padding(.horizontal, 20)
							.frame(minHeight: 44)
							.background(Color.white.opacity(0.2))
							.cornerRadius(8)
					}
					.padding(.top, 4)
					if SettingsHandler.showConnectionLog {
						ConnectionLogPanel()
					}
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.background(Color.black.opacity(0.85).edgesIgnoringSafeArea(.all))
			}
		}
		.overlay { SettingsView(visible: $inSettings) }
		.sheet(isPresented: $inAccount) {
			AccountView(user: userInfo, friends: friends, logout: logout)
		}
		.alert(Text(verbatim: showConnectionHelp ? localizedString("Connection failed") : baseAlertText), isPresented: $showBaseAlert) {
			if showConnectionHelp {
				Button("Open App Settings") {
					if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
				}
			}
			Button("OK", role: .cancel) { }
		} message: {
			if showConnectionHelp { Text(baseAlertText) }
		}
		.onAppear(perform: initView)
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
			if !isConnecting && !ParsecBackgroundManager.shared.hasActiveConnection { refreshHosts() }
		}
		.onDisappear {
			pollTimer?.invalidate()
			ParsecBackgroundManager.shared.onShortcutReconnect = nil
		}
	}

	@ViewBuilder
	private var emptyState: some View {
		if refreshedAt == nil {
			ProgressView().controlSize(.large)
		} else {
			VStack(spacing: 16) {
				Image(systemName: "desktopcomputer.trianglebadge.exclamationmark")
					.font(.system(size: 48))
					.foregroundStyle(.secondary)
					.accessibilityHidden(true)
				VStack(spacing: 6) {
					Text("No computers online").font(.title2.bold())
					Text("Turn on hosting in the Parsec app on your computer, and sign in there with the same account.")
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
				.multilineTextAlignment(.center)
				Button("Refresh", action: refreshHosts).buttonStyle(.bordered)
			}
			.padding(32)
			.frame(maxWidth: 440)
		}
	}

	private func detail(_ host: IdentifiableHostInfo) -> String? {
		var parts: [String] = []
		if host.user.id != 0, let me = userInfo, me.id != host.user.id {
			parts.append(localizedFormat("Shared by %@", host.user.name))
		}
		if host.connections > 0 {
			parts.append(localizedFormat(host.connections == 1 ? "%d person connected" : "%d people connected", host.connections))
		}
		return parts.isEmpty ? nil : parts.joined(separator: ", ")
	}

	private func copyNameButton(_ host: IdentifiableHostInfo) -> some View {
		Button("Copy Name", systemImage: "doc.on.doc") { UIPasteboard.general.string = host.hostname }
	}

	func initView() {
		lastHostShown = ParsecBackgroundManager.shared.lastPeerId != nil ? ParsecBackgroundManager.shared.lastHostname : nil
		if hosts.isEmpty && !MainView.lastHosts.isEmpty {
			hosts = MainView.lastHosts
			refreshedAt = MainView.lastRefresh
		}
		refreshHosts()
		refreshSelf()
		refreshFriends()

		ParsecBackgroundManager.shared.onShouldReconnect = { peerId in
			if let host = hosts.first(where: { $0.id == peerId }) {
				connectTo(host)
			} else {
				refreshHosts()
			}
		}

		NetworkWatcher.shared.onReturn = {
			guard NetworkHandler.clinfo != nil, !ParsecBackgroundManager.shared.hasActiveConnection else { return }
			refreshHosts()
			refreshFriends()
		}
		NetworkWatcher.shared.start()

		ParsecBackgroundManager.shared.onShortcutReconnect = {
			if !isConnecting { reconnectLastHost() }
		}
		let pending = ParsecBackgroundManager.shared.reconnectPending
		ParsecBackgroundManager.shared.reconnectPending = false

		NetworkWatcher.shared.whenKnown {
			if (SettingsHandler.autoConnectOnLaunch && ParsecBackgroundManager.shared.resumeOnLaunch || pending) && !isConnecting && !ParsecBackgroundManager.shared.hasActiveConnection, ParsecBackgroundManager.shared.lastPeerId != nil {
				reconnectLastHost()
			}
		}
	}

	func reconnectLastHost() {
		guard let peerId = ParsecBackgroundManager.shared.lastPeerId else { return }
		let hostname = ParsecBackgroundManager.shared.lastHostname ?? peerId
		let user = UserInfo(id: 0, name: "", warp: false, team_id: "")
		let stub = IdentifiableHostInfo(id: peerId, hostname: hostname, user: user, connections: 0, online: false)
		appNote(hosts.isEmpty ? "[connect] last host from the saved id, host list not loaded yet" : "[connect] last host from the saved id, host list loaded")
		connectTo(stub)
	}

	func clearLastHost() {
		ParsecBackgroundManager.shared.disableAutoReconnect()
		lastHostShown = nil
	}

	func refreshHosts() {
		guard !isRefreshing else { return }
		withAnimation {
			isRefreshing = true

			let clinfo = NetworkHandler.clinfo
			if clinfo == nil {
				isRefreshing = false
				sessionExpired = true
				return
			}

			let apiURL = URL(string: "https://kessel-api.parsec.app/v2/hosts?mode=desktop&public=false")!

			var request = URLRequest(url: apiURL)
			request.httpMethod = "GET"
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
			request.setValue("Bearer \(clinfo!.session_id)", forHTTPHeaderField: "Authorization")
			request.setValue("parsec/150-93b Windows/11 libmatoya/4.0", forHTTPHeaderField: "User-Agent")

			let task = URLSession.shared.dataTask(with: request) { (data, response, _) in
				DispatchQueue.main.async {
					defer { isRefreshing = false }

					if let data = data {
						guard let statusCode = (response as? HTTPURLResponse)?.statusCode else { return }
						if statusCode == 401 {
							refreshError = nil
							sessionExpired = true
							return
						}
						let decoder = JSONDecoder()

						if statusCode == 200 { // 200 OK
							sessionExpired = false
							guard let info: HostInfoList = try? decoder.decode(HostInfoList.self, from: data) else {
								refreshError = localizedString("Couldn't load your computers: bad response")
								return
							}
							refreshError = nil
							hosts.removeAll()
							if let datas = info.data {
								datas.forEach { h in
									hosts.append(IdentifiableHostInfo(id: h.peer_id, hostname: h.name, user: h.user, connections: h.players, online: h.online))
								}
							}
							if let lastId = ParsecBackgroundManager.shared.lastPeerId, let current = hosts.first(where: { $0.id == lastId }), current.hostname != ParsecBackgroundManager.shared.lastHostname {
								ParsecBackgroundManager.shared.lastHostname = current.hostname
								if lastHostShown != nil { lastHostShown = current.hostname }
							}

							refreshedAt = Date()
							MainView.lastHosts = hosts
							MainView.lastRefresh = refreshedAt
						} else if statusCode == 403, let info: ErrorInfo = try? decoder.decode(ErrorInfo.self, from: data) { // 403 Forbidden
							refreshError = localizedFormat("Couldn't load your computers: %@", info.error)
						} else {
							refreshError = localizedFormat("Couldn't load your computers (HTTP %d)", statusCode)
						}
					} else {
						refreshError = localizedString("Can't reach Parsec")
					}
				}
			}
			task.resume()
		}
	}

	func refreshSelf() {
		withAnimation {
			let clinfo = NetworkHandler.clinfo
			if clinfo == nil {
				return
			}

			let apiURL = URL(string: "https://kessel-api.parsec.app/me")!

			var request = URLRequest(url: apiURL)
			request.httpMethod = "GET"
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
			request.setValue("Bearer \(clinfo!.session_id)", forHTTPHeaderField: "Authorization")
			request.setValue("parsec/150-93b Windows/11 libmatoya/4.0", forHTTPHeaderField: "User-Agent")

			let task = URLSession.shared.dataTask(with: request) { (data, response, _) in
				DispatchQueue.main.async {
					if let data = data {
						guard let statusCode = (response as? HTTPURLResponse)?.statusCode else { return }
						if statusCode == 401 {
							sessionExpired = true
							return
						}
						let decoder = JSONDecoder()

						if statusCode == 200 { // 200 OK
							guard let selfInfo = try? decoder.decode(SelfInfo.self, from: data) else { return }
							userInfo = IdentifiableUserInfo(id: selfInfo.data.id, username: selfInfo.data.name)
						} else {
							appNote("[account] user info HTTP %d", statusCode)
						}
					}
				}
			}
			task.resume()
		}
	}

	func refreshFriends() {
		withAnimation {
			let clinfo = NetworkHandler.clinfo
			if clinfo == nil {
				return
			}

			let apiURL = URL(string: "https://kessel-api.parsec.app/friendships")!

			var request = URLRequest(url: apiURL)
			request.httpMethod = "GET"
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
			request.setValue("Bearer \(clinfo!.session_id)", forHTTPHeaderField: "Authorization")
			request.setValue("parsec/150-93b Windows/11 libmatoya/4.0", forHTTPHeaderField: "User-Agent")

			let task = URLSession.shared.dataTask(with: request) { (data, response, _) in
				DispatchQueue.main.async {
					if let data = data {
						guard let statusCode = (response as? HTTPURLResponse)?.statusCode else { return }
						if statusCode == 401 {
							sessionExpired = true
							return
						}
						let decoder = JSONDecoder()

						if statusCode == 200 { // 200 OK
							guard let info: FriendInfoList = try? decoder.decode(FriendInfoList.self, from: data) else { return }
							friends.removeAll()
							if let datas = info.data {
								datas.forEach { f in
									friends.append(IdentifiableUserInfo(id: f.user_id, username: f.user_name))
								}
							}
						} else {
							appNote("[account] friends HTTP %d", statusCode)
						}
					}
				}
			}
			task.resume()
		}
	}

	func connectTo(_ who: IdentifiableHostInfo, retried: Bool = false) {
		showConnectionHelp = false
		if NetworkWatcher.shared.noNetwork {
			appNote("[connect] no network, not trying")
			withAnimation {
				isConnecting = false
				waitingForApproval = false
				retryingConnect = false
			}
			baseAlertText = localizedString("No network connection")
			showBaseAlert = true
			return
		}

		if let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
			let scale = window.screen.nativeScale
			ParsecResolution.updateClientResolution(width: Int(window.bounds.width * scale), height: Int(window.bounds.height * scale))
		} else {
			// no key window yet on a launch reconnect, without this it asks the host for 3840x2160
			let screen = UIScreen.main
			let scale = screen.nativeScale
			ParsecResolution.updateClientResolution(width: Int(screen.bounds.width * scale), height: Int(screen.bounds.height * scale))
		}

		pollTimer?.invalidate()
		pollTimer = nil
		CParsec.initialize()
		DataManager.model.reset()
		ParsecBackgroundManager.shared.reconnectAttempts = 0
		connectingToName = who.hostname
		retryingConnect = retried
		withAnimation { isConnecting = true }

		connectStartedAt = Date()
		let status = CParsec.connect(who.id)
		appNote("[connect] started, status %d, network %@", status.rawValue, NetworkWatcher.shared.interfaceDescription)
		connectPolls = 0
		attemptPolicy = ConnectionAttemptPolicy()
		approvalPolls = 0
		approvalStartedAt = nil

		// Polling status
		pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
			MainActor.assumeIsolated {
				pollConnect(who)
			}
		}
	}

	func pollConnect(_ who: IdentifiableHostInfo) {
		guard isConnecting, attemptPolicy.tick(isActive: UIApplication.shared.applicationState == .active) else { return }
		let status = CParsec.getStatus()
		connectPolls += 1

		if let err = CParsec.setupError, err.at > connectStartedAt, status == PARSEC_CONNECTING || status == CONNECT_WRN_APPROVAL {
			CParsec.setupError = nil
			appNote("[connect] SDK setup failed after %d polls, retried %@: %@", connectPolls, localizedString(retryingConnect ? "yes" : "no"), err.line)
			retryOrGiveUp(who)
			return
		}

		if status == PARSEC_CONNECTING {
			if attemptPolicy.timedOut { retryOrGiveUp(who) }
			return
		}

		if ConnectionAttemptPolicy.shouldRetry(isPeerFailure: status.isPeerConnectionFailure, alreadyRetried: retryingConnect) {
			appNote("[connect] retrying peer setup, code %d", status.rawValue)
			retryOrGiveUp(who)
			return
		}

		if status == CONNECT_WRN_APPROVAL {
			if approvalStartedAt == nil {
				appNote("[connect] status %d after %d polls, retried %@", status.rawValue, connectPolls, localizedString(retryingConnect ? "yes" : "no"))
				if connectPolls >= 20 {
					retryOrGiveUp(who)
					return
				}
			}
			approvalStartedAt = approvalStartedAt ?? Date()
			approvalPolls += 1
			attemptPolicy = ConnectionAttemptPolicy()
			if !waitingForApproval { withAnimation { waitingForApproval = true } }
			if approvalPolls < 60 { return }
		}

		withAnimation {
			isConnecting = false
			waitingForApproval = false
			retryingConnect = false
		}
		appNote("[connect] result %d", status.rawValue)

		if status == PARSEC_OK {
			ParsecBackgroundManager.shared.connectionDidGoLive(peerId: who.id, hostname: hosts.first(where: { $0.id == who.id })?.hostname ?? who.hostname)
			if let c = controller {
				c.setView(.parsec)
			}
		} else {
			CParsec.disconnect()
			baseAlertText = status.connectionMessage(connecting: true)
			showConnectionHelp = status.isLocalNetworkFailure
			showBaseAlert = true
		}

		pollTimer?.invalidate()
	}

	func retryOrGiveUp(_ who: IdentifiableHostInfo) {
		pollTimer?.invalidate()
		CParsec.disconnect()
		if !retryingConnect {
			connectTo(who, retried: true)
			return
		}
		withAnimation {
			isConnecting = false
			retryingConnect = false
			waitingForApproval = false
		}
		baseAlertText = localizedFormat("%@ didn't answer the connection request", who.hostname)
		showBaseAlert = true
	}

	func cancelConnection() {
		appNote("[connect] cancelled")
		withAnimation {
			isConnecting = false
			waitingForApproval = false
			retryingConnect = false
		}

		CParsec.disconnect()

		pollTimer?.invalidate()
	}

	func logout() {
		MainView.lastHosts = []
		MainView.lastRefresh = nil
		removeFromKeychain(key: GLBDataModel.shared.SessionKeyChainKey)
		NetworkHandler.clinfo = nil
		ParsecBackgroundManager.shared.disableAutoReconnect()
		if let c = controller {
			c.setView(.login)
		}
	}

	func removeFromKeychain(key: String) {
		let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
		let status = SecItemDelete(query as CFDictionary)
		if status == errSecSuccess {
			print("Successfully removed data from keychain.")
		}
	}
}

struct MainView_Previews: PreviewProvider {
	static var previews: some View {
		MainView(nil)
	}
}

struct IdentifiableHostInfo: Identifiable {
	var id: String // Peer ID
	var hostname: String // Computer's Display Name
	var user: UserInfo // User Data
	var connections: Int // User's Connected To This Host
	var online: Bool
}

struct IdentifiableUserInfo: Identifiable {
	var id: Int // User ID
	var username: String // User Display Name
}

// MARK: - Rows

private struct OnlineLabel: View {
	let online: Bool

	var body: some View {
		HStack(spacing: 6) {
			Circle()
				.fill(online ? Color.green : Color.secondary)
				.frame(width: 8, height: 8)
			Text(online ? "Online" : "Offline")
		}
		.accessibilityElement(children: .combine)
	}
}

private struct RecentHostCard: View {
	let host: IdentifiableHostInfo
	let detail: String?
	let connect: () -> Void

	@Environment(\.verticalSizeClass) private var height
	@Environment(\.dynamicTypeSize) private var textSize

	var body: some View {
		// On a phone held sideways the full-width button would leave no room for the other computers.
		let sideways = height == .compact && !textSize.isAccessibilitySize
		AdaptiveStack(stacked: !sideways, spacing: 20, stackedSpacing: 20) {
			HStack(alignment: sideways ? .center : .top, spacing: 16) {
				Image(systemName: "desktopcomputer")
					.font(.system(size: 30, weight: .medium))
					.foregroundStyle(.white)
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 4) {
					Text(host.hostname)
						.font(.title2.bold())
						.lineLimit(2)
					OnlineLabel(online: host.online)
						.font(.subheadline)
						.foregroundStyle(.white.opacity(0.8))
					if let detail {
						Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.8))
					}
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			Button(action: connect) {
				Text("Connect").bold().foregroundStyle(Color.iconPurple).frame(maxWidth: sideways ? 140 : .infinity)
			}
			.buttonStyle(.borderedProminent)
			.buttonBorderShape(.capsule)
			.controlSize(.large)
			.tint(.white)
		}
		.padding(20)
		.frame(maxWidth: sideways ? .infinity : 560, alignment: .leading)
		.foregroundStyle(.white)
		.background(LinearGradient(colors: [.iconIndigo, .iconPurple], startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 24, style: .continuous))
		.contentShape(.contextMenuPreview, .rect(cornerRadius: 24, style: .continuous))
	}
}

private struct HostRow: View {
	let host: IdentifiableHostInfo
	let detail: String?
	let connect: () -> Void

	@Environment(\.dynamicTypeSize) private var textSize

	var body: some View {
		let large = textSize.isAccessibilitySize
		// The largest text sizes need the whole width for the name.
		Button(action: connect) {
			AdaptiveStack(stacked: large, spacing: 14, stackedSpacing: 10) {
				Image(systemName: "desktopcomputer")
					.font(.title3)
					.foregroundStyle(Color.accentColor)
					.frame(minWidth: 32)
				VStack(alignment: .leading, spacing: 2) {
					Text(host.hostname).font(.headline)
					Group {
						if let detail { Text(detail) } else { OnlineLabel(online: host.online) }
					}
					.font(.subheadline)
					.foregroundStyle(.secondary)
				}
				.lineLimit(large ? nil : 1)
				if !large { Spacer(minLength: 8) }
				Text("Connect")
					.font(.subheadline.bold())
					.foregroundStyle(Color.accentColor)
					.fixedSize()
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(16)
			.background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16, style: .continuous))
			.contentShape(.contextMenuPreview, .rect(cornerRadius: 16, style: .continuous))
		}
		.buttonStyle(.plain)
	}
}

private struct NoticeRow: View {
	let text: String
	let action: LocalizedStringKey
	let perform: () -> Void

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
			Text(text).font(.subheadline)
			Spacer(minLength: 8)
			Button(action, action: perform)
				.font(.subheadline.bold())
				.frame(minHeight: 44)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 4)
		.background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16, style: .continuous))
	}
}

// MARK: - Account

private struct AccountView: View {
	let user: IdentifiableUserInfo?
	let friends: [IdentifiableUserInfo]
	let logout: () -> Void

	@Environment(\.dismiss) private var dismiss
	@State private var confirmLogout = false

	var body: some View {
		Navigation {
			List {
				if let user {
					Section {
						PersonRow(user: user, size: 52)
					}
				}
				if !friends.isEmpty {
					Section("Friends") {
						ForEach(friends) { PersonRow(user: $0, size: 36) }
					}
				}
				Section {
					Button("Log Out", role: .destructive) { confirmLogout = true }
						.confirmationDialog("Log out of Parsec on this device?", isPresented: $confirmLogout, titleVisibility: .visible) {
							Button("Log Out", role: .destructive) {
								dismiss()
								logout()
							}
						}
				}
			}
			.navigationTitle("Account")
			.navigationBarTitleDisplayMode(.inline)
			.closeButton { dismiss() }
		}
	}
}

private struct PersonRow: View {
	let user: IdentifiableUserInfo
	let size: CGFloat

	var body: some View {
		HStack(spacing: 14) {
			AsyncImage(url: URL(string: "https://parsecusercontent.com/cors-resize-image/w=128,h=128,fit=crop,background=white,q=90,f=jpeg/avatars/\(user.id)/avatar")) { image in
				image.resizable().scaledToFill()
			} placeholder: {
				Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
			}
			.frame(width: size, height: size)
			.clipShape(.circle)
			.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(user.username).font(.headline)
				Text(verbatim: "#\(user.id)")
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}
		}
	}
}

// MARK: - Layout

// Side by side, or stacked.
private struct AdaptiveStack<Content: View>: View {
	let stacked: Bool
	var alignment = VerticalAlignment.center
	let spacing: CGFloat
	let stackedSpacing: CGFloat
	@ViewBuilder let content: Content

	var body: some View {
		if stacked {
			VStack(alignment: .leading, spacing: stackedSpacing) { content }
		} else {
			HStack(alignment: alignment, spacing: spacing) { content }
		}
	}
}

// NavigationStack, back to iOS 15.
private struct Navigation<Content: View>: View {
	@ViewBuilder let content: Content

	var body: some View {
		if #available(iOS 16, *) {
			NavigationStack { content }
		} else {
			NavigationView { content }.navigationViewStyle(.stack)
		}
	}
}

private extension Color {
	// The two ends of the app icon's background.
	static let iconIndigo = Color(red: 0.13, green: 0, blue: 0.52)
	static let iconPurple = Color(red: 0.36, green: 0, blue: 0.54)
}

private extension View {
	// Toolbar content can't contain an `if` before iOS 16, so these choose between whole toolbars.

	// Closes a sheet whose changes apply right away, so there is nothing to confirm.
	@ViewBuilder
	func closeButton(_ close: @escaping () -> Void) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26, *) {
			toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close, action: close) } }
		} else {
			toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
		}
		#else
		toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
		#endif
	}

	// The logo in the leading corner, without the glass that buttons get.
	@ViewBuilder
	func logoToolbar(showsName: Bool) -> some View {
		let logo = HStack(spacing: 10) {
			LogoMark(height: 28)
			if showsName { Wordmark(height: 17) }
		}
		// The bar centers anything narrower than a button, which would miss the title's margin.
		.frame(minWidth: 44, alignment: .leading)
		.padding(.leading, UIDevice.current.userInterfaceIdiom == .pad ? 10 : 0)
		#if compiler(>=6.2)
		if #available(iOS 26, *) {
			toolbar { ToolbarItem(placement: .topBarLeading) { logo }.sharedBackgroundVisibility(.hidden) }
		} else {
			toolbar { ToolbarItem(placement: .topBarLeading) { logo } }
		}
		#else
		toolbar { ToolbarItem(placement: .topBarLeading) { logo } }
		#endif
	}

	// Two sets of buttons at the trailing edge, each on its own glass.
	@ViewBuilder
	func trailingToolbar<First: View, Second: View>(@ViewBuilder first: () -> First, @ViewBuilder second: () -> Second) -> some View {
		let first = ToolbarItemGroup(placement: .topBarTrailing, content: first)
		let second = ToolbarItemGroup(placement: .topBarTrailing, content: second)
		#if compiler(>=6.2)
		if #available(iOS 26, *) {
			toolbar {
				first
				ToolbarSpacer(.fixed, placement: .topBarTrailing)
				second
			}
		} else {
			toolbar { first; second }
		}
		#else
		toolbar { first; second }
		#endif
	}
}
