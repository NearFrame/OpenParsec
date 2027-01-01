import SwiftUI
import ParsecSDK

struct MainView: View {
	var controller: ContentView?

	@State private var page: Page = .hosts

	// Host page vars
	@State var hostCountStr: String = localizedFormat("%d hosts", 0)
	@State var refreshTime: String = ""

	@State var hosts: [IdentifiableHostInfo] = []
	private static var lastHosts: [IdentifiableHostInfo] = []
	private static var lastRefreshTime = ""

	// Friend page vars
	@State var friendCountStr: String = localizedFormat("%d friends", 0)

	@State var userInfo: IdentifiableUserInfo?
	@State var friends: [IdentifiableUserInfo] = []

	// Global vars
	@State var showBaseAlert: Bool = false
	@State var baseAlertText: String = ""

	@State var showLogoutAlert: Bool = false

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
	@State var sessionExpired: Bool = false

	@State private var lastHostShown: String?

	var busy: Bool {
		isConnecting || inSettings
	}

	init(_ controller: ContentView?) {
		self.controller = controller
	}

	private func pageTab(_ target: Page, _ title: LocalizedStringKey, _ icon: String) -> some View {
		Button {
			page = target
		} label: {
			Label(title, systemImage: icon)
				.font(.system(.subheadline, design: .rounded).bold())
				.frame(maxWidth: .infinity, minHeight: 44)
				.foregroundColor(page == target ? .streamInk : .white.opacity(0.75))
				.background(page == target ? Color.streamAccent : .clear, in: Capsule())
		}
		.accessibilityAddTraits(page == target ? .isSelected : [])
	}

	private var navigationBar: some View {
		HStack(spacing: 2) {
			Image("IconTransparent").resizable().scaledToFit().frame(width: 40, height: 40).accessibilityHidden(true)
			Text("OpenParsec")
				.font(.system(.headline, design: .rounded).bold())
				.lineLimit(1).minimumScaleFactor(0.7)
				.padding(.leading, 1)
			Spacer(minLength: 0)
			if page == .hosts {
				Button(action: refreshHosts) {
					ZStack {
						if isRefreshing { ProgressView().tint(.streamAccent) }
						else { Image(systemName: "arrow.clockwise") }
					}.frame(width: 44, height: 44)
				}
				.disabled(isRefreshing)
				.accessibilityLabel("Refresh hosts")
			}
			Button {
				withAnimation(.easeInOut(duration: 0.24)) { inSettings = true }
			} label: {
				Image(systemName: "gearshape").frame(width: 44, height: 44)
			}.accessibilityLabel("Settings")
			Menu {
				Button(role: .destructive) { showLogoutAlert = true } label: {
					Label("Logout", systemImage: "rectangle.portrait.and.arrow.right")
				}
			} label: {
				Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
			}
			.accessibilityLabel("Account")
			.alert(isPresented: $showLogoutAlert) {
				Alert(title: Text("Are you sure you want to logout?"), primaryButton: .destructive(Text("Logout"), action: logout), secondaryButton: .cancel(Text("Cancel")))
			}
		}
		.foregroundColor(.white)
		.padding(.leading, 9).padding(.trailing, 6)
		.frame(maxWidth: 1152)
	}

	private var tabs: some View {
		HStack(spacing: 4) {
			pageTab(.hosts, "Hosts", "desktopcomputer")
			pageTab(.friends, "Friends", "person.2.fill")
		}
		.padding(4)
		.frame(maxWidth: 354)
		.background(Color.streamSurface, in: Capsule())
	}

	private func notice(_ message: String, _ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
		HStack(spacing: 12) {
			Image(systemName: "exclamationmark.triangle").foregroundColor(.orange)
			Text(message).font(.subheadline)
			Spacer(minLength: 0)
			Button(action: action) { Text(title).bold().foregroundColor(.streamAccent).frame(minHeight: 44) }
		}
		.padding(.horizontal, 14).padding(.vertical, 4)
		.background(Color.streamSurface, in: RoundedRectangle(cornerRadius: 14))
	}

	private func owner(_ host: IdentifiableHostInfo) -> some View {
		HStack(spacing: 7) {
			URLImage(url: URL(string: "https://parsecusercontent.com/cors-resize-image/w=64,h=64,fit=crop,background=white,q=90,f=jpeg/avatars/\(host.user.id)/avatar"),
				output: { $0.resizable().scaledToFill() },
				placeholder: { Image(systemName: "person.crop.circle.fill").resizable() })
				.frame(width: 20, height: 20).clipShape(Circle()).id(host.user.id)
			Text("\(host.user.name)#\(String(host.user.id))").lineLimit(1).truncationMode(.middle)
			if host.connections > 0 {
				Label(String(host.connections), systemImage: "person.2.fill").fixedSize()
			}
		}
		.font(.caption.weight(.medium))
		.foregroundColor(.white.opacity(0.8))
	}

	private func featured(_ host: IdentifiableHostInfo?, name: String, recent: Bool, compact: Bool) -> some View {
		VStack(spacing: 0) {
			VStack(alignment: .leading, spacing: compact ? 4 : 8) {
				HStack {
					Label(recent ? "Last connected" : "Host", systemImage: recent ? "clock.arrow.circlepath" : "desktopcomputer")
						.font(.caption.bold()).textCase(.uppercase)
						.foregroundColor(.streamAccent)
					Spacer()
					if recent {
						Button(action: clearLastHost) {
							Image(systemName: "xmark").font(.caption.bold())
								.frame(width: 28, height: 28).background(.black.opacity(0.4), in: Circle())
								.frame(width: 44, height: 44).contentShape(Rectangle())
						}.accessibilityLabel("Forget last connection")
					}
				}
				.frame(minHeight: 44)
				if !compact { Spacer(minLength: 36) }
				Text(name).font(.system(compact ? .title2 : .largeTitle, design: .rounded).bold())
					.lineLimit(2).minimumScaleFactor(0.7).truncationMode(.middle)
				if let host { owner(host) }
				Button {
					if recent { reconnectLastHost() }
					else if let host { connectTo(host) }
				} label: {
					Label(recent ? "Reconnect" : "Connect", systemImage: "play.fill")
						.font(.headline).foregroundColor(.streamInk)
						.frame(maxWidth: .infinity, minHeight: compact ? 44 : 50)
						.background(Color.streamAccent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
				}
				.padding(.top, compact ? 2 : 10)
			}
			.padding(.horizontal, compact ? 16 : 20)
			.padding(.top, 4).padding(.bottom, compact ? 12 : 18)
			.background(HostLandscape())
			if recent {
				Toggle("Reconnect on app launch", isOn: Binding(
					get: { SettingsHandler.autoConnectOnLaunch },
					set: { SettingsHandler.autoConnectOnLaunch = $0 }
				))
				.font(.subheadline).tint(.streamAccent)
				.padding(.horizontal, 18).padding(.vertical, compact ? 6 : 10)
			}
		}
		.foregroundColor(.white)
		.background(Color.streamSurface)
		.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
		.overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.12)))
		.contextMenu { copyName(name) }
	}

	private func copyName(_ name: String) -> some View {
		Button { UIPasteboard.general.string = name } label: {
			Label("Copy Name", systemImage: "doc.on.doc")
		}
	}

	private func hostRow(_ host: IdentifiableHostInfo) -> some View {
		Button { connectTo(host) } label: {
			HStack(spacing: 12) {
				Image(systemName: "desktopcomputer")
					.font(.title3).foregroundColor(.streamAccent)
					.frame(width: 44, height: 44)
					.background(Color.streamAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
				VStack(alignment: .leading, spacing: 6) {
					Text(host.hostname).font(.system(.headline, design: .rounded).bold())
						.lineLimit(2).truncationMode(.middle)
					owner(host)
				}
				Spacer(minLength: 0)
				Image(systemName: "arrow.up.right").font(.headline).foregroundColor(.streamAccent)
			}
			.padding(15).frame(maxWidth: .infinity, alignment: .leading)
			.background(Color.streamSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
		}
		.buttonStyle(.plain)
		.accessibilityHint("Connect")
		.contextMenu { copyName(host.hostname) }
	}

	private func otherHosts(_ list: [IdentifiableHostInfo]) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("Other hosts").font(.system(.headline, design: .rounded).bold()).padding(.leading, 4)
			LazyVStack(spacing: 10) {
				ForEach(list) { hostRow($0) }
			}
		}
	}

	private func hostBrowser(width: CGFloat, compact: Bool) -> some View {
		let recent = lastHostShown != nil
		let current = recent ? hosts.first { $0.id == ParsecBackgroundManager.shared.lastPeerId } : hosts.first
		let others = hosts.filter { $0.id != current?.id }
		let wide = width >= 670 && !others.isEmpty && !typeSize.isAccessibilitySize
		return ScrollView {
			VStack(alignment: .leading, spacing: compact ? 10 : 18) {
				HStack(alignment: .firstTextBaseline) {
					Text(hostCountStr).font(.system(compact ? .headline : .title2, design: .rounded).bold())
					Spacer(minLength: 8)
					Text(isRefreshing ? localizedString("Refreshing hosts...") : refreshTime)
						.font(.caption).foregroundColor(.white.opacity(0.65))
						.multilineTextAlignment(.trailing)
				}
				if sessionExpired { notice(localizedString("Your Parsec session expired"), "Sign In", action: logout) }
				else if let refreshError { notice(refreshError, "Retry", action: refreshHosts) }
				if let name = current?.hostname ?? lastHostShown {
					if wide {
						HStack(alignment: .top, spacing: 22) {
							featured(current, name: name, recent: recent, compact: compact)
								.frame(width: min(480, (width - 64) * 0.48))
							otherHosts(others)
						}
					} else {
						featured(current, name: name, recent: recent, compact: compact)
						if !others.isEmpty { otherHosts(others) }
					}
				} else if !sessionExpired && refreshError == nil {
					VStack(spacing: 14) {
						Image(systemName: "display").font(.system(size: 44)).foregroundColor(.streamAccent)
						if isRefreshing { ProgressView().tint(.streamAccent) }
						else {
							Text("No hosts found").font(.headline)
							Button(action: refreshHosts) { Label("Refresh", systemImage: "arrow.clockwise").frame(minHeight: 44) }
								.foregroundColor(.streamAccent)
						}
					}.frame(maxWidth: .infinity).padding(.vertical, 48)
				}
			}
			.frame(maxWidth: wide ? 1080 : 560)
			.padding(.horizontal, 18).padding(.top, compact ? 4 : 16).padding(.bottom, 22)
			.frame(maxWidth: .infinity)
		}
		.foregroundColor(.white)
	}

	@Environment(\.dynamicTypeSize) private var typeSize

	var body: some View {
		ZStack {
			LinearGradient(colors: [.streamSurface, .streamInk, .streamInk], startPoint: .topLeading, endPoint: .bottomTrailing)
				.ignoresSafeArea()
			GeometryReader { geo in
				let compact = geo.size.height < 480
				let inline = geo.size.width >= 600 && !typeSize.isAccessibilitySize
				VStack(spacing: 0) {
					HStack(spacing: 0) {
						navigationBar
						if inline { tabs.frame(width: min(330, geo.size.width * 0.45)).padding(.trailing, 16) }
					}
					.frame(maxWidth: 1152)
					ZStack {
						hostBrowser(width: geo.size.width, compact: compact)
							.allowsHitTesting(page == .hosts)
							.accessibilityHidden(page != .hosts)
							.opacity(page == .hosts ? 1 : 0)

						// Friends page
						ScrollView(.vertical) {
							VStack {
								Text(friendCountStr).font(.headline)
								if let user = userInfo {
									Text("You")
										.multilineTextAlignment(.center)
										.opacity(0.5)
									HStack {
										URLImage(url: URL(string: "https://parsecusercontent.com/cors-resize-image/w=48,h=48,fit=crop,background=white,q=90,f=jpeg/avatars/\(String(user.id))/avatar"),
											output:
											{
												$0
													.resizable()
													.aspectRatio(contentMode: .fit)
													.frame(width: 48, height: 48)
													.cornerRadius(6)
											},
											placeholder:
											{
												Image("IconTransparent")
													.resizable()
													.aspectRatio(contentMode: .fit)
													.frame(width: 48, height: 48)
													.background(Rectangle().fill(Color("BackgroundPrompt")))
													.cornerRadius(6)
											})
										Text("\(user.username)#\(String(user.id))")
											.font(.system(size: 16, weight: .medium))
											.multilineTextAlignment(.center)
										Spacer()
									}
									.padding(8)
									.background(Color.streamSurface)
									.cornerRadius(12)
								}
								if friends.count > 0 {
									Text("Friends")
										.multilineTextAlignment(.center)
										.opacity(0.5)
									ForEach(friends) { i in
										HStack {
											URLImage(url: URL(string: "https://parsecusercontent.com/cors-resize-image/w=48,h=48,fit=crop,background=white,q=90,f=jpeg/avatars/\(String(i.id))/avatar"),
												output:
												{
													$0
														.resizable()
														.aspectRatio(contentMode: .fit)
														.frame(width: 48, height: 48)
														.cornerRadius(6)
												},
												placeholder:
												{
													Image("IconTransparent")
														.resizable()
														.aspectRatio(contentMode: .fit)
														.frame(width: 48, height: 48)
														.background(Rectangle().fill(Color("BackgroundPrompt")))
														.cornerRadius(6)
												})
											Text("\(i.username)#\(String(i.id))")
												.font(.system(size: 16, weight: .medium))
												.multilineTextAlignment(.center)
											Spacer()
										}
										.padding(8)
										.background(Color.streamSurface)
										.cornerRadius(12)
									}
								}
							}
							.padding()
						}
						.zIndex(page == .friends ? 0 : -1)
						.allowsHitTesting(page == .friends)
						.accessibilityHidden(page != .friends)
						.opacity(page == .friends ? 1 : 0)
					}
					.frame(maxWidth: .infinity)
					.alert(isPresented: $showBaseAlert) {
						if showConnectionHelp {
							return Alert(title: Text("Connection failed"), message: Text(baseAlertText),
								primaryButton: .default(Text("Open App Settings"), action: {
									if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
								}), secondaryButton: .cancel(Text("OK")))
						}
						return Alert(title: Text(baseAlertText))
					}

					if !inline { tabs.padding(.horizontal).padding(.vertical, 6) }
				}
				.frame(width: geo.size.width)
			}
			.onAppear(perform: initView)
			.onDisappear {
				pollTimer?.invalidate()
				ParsecBackgroundManager.shared.onShortcutReconnect = nil
			}
			.disabled(busy) // disable view if busy

			// Settings screen
			SettingsView(visible: $inSettings)

			// Loading elements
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
		.foregroundColor(Color("Foreground"))
	}

	func initView() {
		lastHostShown = ParsecBackgroundManager.shared.lastPeerId != nil ? ParsecBackgroundManager.shared.lastHostname : nil
		if hosts.isEmpty && !MainView.lastHosts.isEmpty {
			hosts = MainView.lastHosts
			hostCountStr = hostCountText(hosts.count)
			refreshTime = MainView.lastRefreshTime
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
		let stub = IdentifiableHostInfo(id: peerId, hostname: hostname, user: user, connections: 0)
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
								refreshError = localizedString("Couldn't refresh hosts: bad response")
								return
							}
							refreshError = nil
							hosts.removeAll()
							if let datas = info.data {
								datas.forEach { h in
									hosts.append(IdentifiableHostInfo(id: h.peer_id, hostname: h.name, user: h.user, connections: h.players))
								}
							}
							if let lastId = ParsecBackgroundManager.shared.lastPeerId, let current = hosts.first(where: { $0.id == lastId }), current.hostname != ParsecBackgroundManager.shared.lastHostname {
								ParsecBackgroundManager.shared.lastHostname = current.hostname
								if lastHostShown != nil { lastHostShown = current.hostname }
							}

							hostCountStr = hostCountText(hosts.count)

							let formatter = DateFormatter()
							formatter.dateStyle = .short
							formatter.timeStyle = .short
							refreshTime = localizedFormat("Last refreshed at %@", formatter.string(from: Date()))
							MainView.lastHosts = hosts
							MainView.lastRefreshTime = refreshTime
						} else if statusCode == 403, let info: ErrorInfo = try? decoder.decode(ErrorInfo.self, from: data) { // 403 Forbidden
							refreshError = localizedFormat("Couldn't refresh hosts: %@", info.error)
						} else {
							refreshError = localizedFormat("Couldn't refresh hosts (HTTP %d)", statusCode)
						}
					} else {
						refreshError = localizedString("Can't reach Parsec")
					}
				}
			}
			task.resume()
		}
	}

	func hostCountText(_ count: Int) -> String {
		return localizedFormat(count == 1 ? "%d host" : "%d hosts", count)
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
							guard let info: ErrorInfo = try? decoder.decode(ErrorInfo.self, from: data) else { return }

							baseAlertText = localizedFormat("Error gathering user info: %@", info.error)
							showConnectionHelp = false
							showBaseAlert = true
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

							friendCountStr = localizedFormat(friends.count == 1 ? "%d friend" : "%d friends", friends.count)
						} else {
							guard let info: ErrorInfo = try? decoder.decode(ErrorInfo.self, from: data) else { return }

							baseAlertText = localizedFormat("Error gathering friends: %@", info.error)
							showConnectionHelp = false
							showBaseAlert = true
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
		MainView.lastRefreshTime = ""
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
}

struct IdentifiableUserInfo: Identifiable {
	var id: Int // User ID
	var username: String // User Display Name
}

private enum Page {
	case hosts
	case friends
}

// Scales with the card, without loading artwork from the network.
private struct HostLandscape: View {
	var body: some View {
		Canvas { context, size in
			let w = size.width, h = size.height
			let sky = Path(CGRect(origin: .zero, size: size))
			let sun = CGPoint(x: w * 0.76, y: h * 0.32)
			context.fill(sky, with: .radialGradient(
				Gradient(colors: [Color.streamPink, .streamViolet, Color(red: 0.17, green: 0.10, blue: 0.49)]),
				center: sun, startRadius: 5, endRadius: w * 0.6))
			for i in 0..<45 {
				let x = CGFloat(i * 137 % 97) / 97 * w
				let y = CGFloat(i * 47 % 83) / 83 * h * 0.44
				context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)), with: .color(.white.opacity(0.55)))
			}
			let r = min(w * 0.1, h * 0.16)
			context.fill(Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: r * 2, height: r * 2)), with: .color(Color(red: 1, green: 0.83, blue: 1)))
			let ridges: [[CGFloat]] = [
				[0.48,0.39,0.46,0.35,0.5,0.43,0.31,0.39,0.47,0.37,0.3,0.43,0.33],
				[0.37,0.45,0.52,0.48,0.6,0.53,0.44,0.54,0.45,0.52,0.4,0.35,0.45],
				[0.52,0.55,0.49,0.52,0.56,0.64,0.67,0.58,0.62,0.57,0.55,0.46,0.4]
			]
			let colors = [Color(red: 0.36, green: 0.19, blue: 0.81), Color(red: 0.22, green: 0.11, blue: 0.49), Color.streamInk]
			for (i, heights) in ridges.enumerated() {
				var path = Path()
				path.move(to: CGPoint(x: 0, y: h))
				for (j, y) in heights.enumerated() {
					path.addLine(to: CGPoint(x: CGFloat(j) * w / CGFloat(heights.count - 1), y: y * h))
				}
				path.addLine(to: CGPoint(x: w, y: h))
				path.closeSubpath()
				context.fill(path, with: .color(colors[i]))
			}
		}
		.overlay(LinearGradient(colors: [.streamInk.opacity(0.75), .clear], startPoint: .leading, endPoint: .trailing))
		.overlay(LinearGradient(colors: [.clear, .streamInk], startPoint: .center, endPoint: .bottom))
		.accessibilityHidden(true)
	}
}

private extension Color {
	static let streamViolet = Color(red: 0.55, green: 0.22, blue: 1)
	static let streamPink = Color(red: 0.90, green: 0.23, blue: 0.98)
	static let streamAccent = Color(red: 0.82, green: 0.63, blue: 1)
	static let streamInk = Color(red: 0.052, green: 0.038, blue: 0.10)
	static let streamSurface = Color(red: 0.122, green: 0.094, blue: 0.20)
}
