import SwiftUI
import os

struct LoginView: View {
	var controller: ContentView?

	@State var inputEmail: String = ""
	@State var inputPassword: String = ""
	@State var inputTFA: String = ""
	@State private var presentTFAAlert = false
	@State var isLoading: Bool = false
	@State var showAlert: Bool = false
	@State var alertText: String = ""

	private enum Field { case email, password, code }
	@FocusState private var focus: Field?
	@Environment(\.verticalSizeClass) private var height

	init(_ controller: ContentView?) {
		self.controller = controller
	}

	var body: some View {
		GeometryReader { screen in
			ScrollView {
				// A phone on its side is too short for one column.
				AdaptiveStack(stacked: height != .compact, spacing: 48, stackedSpacing: 28) {
					VStack(spacing: 12) {
						VStack(spacing: height == .compact ? 12 : 18) {
							LogoMark(height: height == .compact ? 64 : 84)
							Wordmark(height: height == .compact ? 20 : 26)
						}
						.padding(.bottom, height == .compact ? 8 : 20)
						Text(presentTFAAlert ? "Enter your code" : "Sign in to Parsec")
							.font(.title.bold())
						Text(presentTFAAlert
							? "Open your authenticator app and type the 6-digit code for Parsec."
							: "Use your Parsec account to see your computers.")
							.foregroundStyle(.secondary)
					}
					.multilineTextAlignment(.center)
					.frame(maxWidth: .infinity)
					if presentTFAAlert { codeForm } else { accountForm }
				}
				.disabled(isLoading)
				.padding(24)
				.frame(maxWidth: height == .compact ? 760 : 440)
				.frame(maxWidth: .infinity)
				.frame(minHeight: screen.size.height)
			}
			.bouncesOnlyWhenScrollable()
			.dismissesKeyboardOnScroll()
		}
		.background(Color(.systemBackground))
		.alert("Login Failed", isPresented: $showAlert) {
			Button("OK", role: .cancel) { }
		} message: {
			Text(alertText)
		}
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in retryRestore() }
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in retryRestore() }
	}

	private var accountForm: some View {
		VStack(spacing: 20) {
			VStack(spacing: 0) {
				TextField("Email", text: $inputEmail)
					.keyboardType(.emailAddress)
					.textContentType(.username)
					.focused($focus, equals: .email)
					.submitLabel(.next)
					.onSubmit { focus = .password }
					.padding(16)
				Divider().padding(.leading, 16)
				SecureField("Password", text: $inputPassword)
					.textContentType(.password)
					.focused($focus, equals: .password)
					.submitLabel(.go)
					.onSubmit { signIn() }
					.padding(16)
			}
			.autocorrectionDisabled()
			.textInputAutocapitalization(.never)
			.background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14, style: .continuous))
			submitButton("Sign In", ready: !inputEmail.isEmpty && !inputPassword.isEmpty, action: signIn)
		}
	}

	private var codeForm: some View {
		VStack(spacing: 20) {
			TextField("Code", text: $inputTFA)
				// On iPad the number pad is a popover that hides the instructions.
				.keyboardType(UIDevice.current.userInterfaceIdiom == .pad ? .numbersAndPunctuation : .numberPad)
				.textContentType(.oneTimeCode)
				.autocorrectionDisabled()
				.font(.title2.monospacedDigit())
				.multilineTextAlignment(.center)
				.focused($focus, equals: .code)
				.onChange(of: inputTFA) { code in
					if code.count == 6, code.allSatisfy(\.isNumber), !isLoading { authenticate(code) }
				}
				.padding(14)
				.background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14, style: .continuous))
				.onAppear { focus = .code }
			submitButton("Continue", ready: !inputTFA.isEmpty) { authenticate(inputTFA) }
			Button("Back") {
				inputTFA = ""
				presentTFAAlert = false
			}
		}
	}

	private func submitButton(_ title: LocalizedStringKey, ready: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Group {
				if isLoading { ProgressView().tint(.white) } else { Text(title).bold() }
			}
			.frame(maxWidth: .infinity)
		}
		.buttonStyle(.borderedProminent)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.disabled(!ready)
	}

	private func signIn() {
		guard !inputEmail.isEmpty, !inputPassword.isEmpty else { return }
		focus = nil
		authenticate()
	}

	func retryRestore() {
		if !isLoading && !presentTFAAlert, let c = controller {
			c.retryRestore()
		}
	}

	func saveToKeychain(data: Data, key: String) {
		SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key] as CFDictionary)
		let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
		let status = SecItemAdd(query as CFDictionary, nil)
		guard status == errSecSuccess else {
			print("Error saving to Keychain: \(status)")
			return
		}
		print("Data saved to Keychain.")
	}

	func authenticate(_ tfa: String? = "") {
		#if DEBUG
		if inputEmail == "test@example.com" { // skip authentication (DEBUG ONLY)
			if let c = controller {
				c.setView(.main)
			}
			return
		}
		#endif

		withAnimation { isLoading = true }

		let apiURL = URL(string: "https://kessel-api.parsec.app/v1/auth")!

		var request = URLRequest(url: apiURL)
		request.httpMethod = "POST"
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.setValue("parsec/150-93b Windows/11 libmatoya/4.0", forHTTPHeaderField: "User-Agent")
		request.httpBody = try? JSONSerialization.data(withJSONObject:
		[
			"email": inputEmail,
			"password": inputPassword,
			"tfa": tfa
		], options: [])

		let task = URLSession.shared.dataTask(with: request) { (data, response, error) in
			DispatchQueue.main.async {
				isLoading = false
				if let data = data {
					guard let statusCode = (response as? HTTPURLResponse)?.statusCode else {
						alertText = localizedString("Bad response from the server")
						showAlert = true
						return
					}
					let decoder = JSONDecoder()

					if statusCode == 201 { // 201 Created
						// store it and recover it from the next app opening, so people won't swear
						guard let info: ClientInfo = try? decoder.decode(ClientInfo.self, from: data) else {
							alertText = localizedString("Bad response from the server")
							showAlert = true
							return
						}
						NetworkHandler.clinfo = info

						saveToKeychain(data: data, key: GLBDataModel.shared.SessionKeyChainKey)

						if let c = controller {
							print("*** Login succeeded! ***")
							c.setView(.main)
						}
					} else if statusCode >= 400 { // 4XX client errors
						guard let info: ErrorInfo = try? decoder.decode(ErrorInfo.self, from: data) else {
							alertText = localizedFormat("Login failed (HTTP %d)", statusCode)
							showAlert = true
							return
						}

						let json = try? JSONSerialization.jsonObject(with: data, options: [])
						if let dict = json as? [String: Any], let isTFARequired = dict["tfa_required"] as? Bool {
							if isTFARequired {
								if presentTFAAlert {
									// Parsec asks for a code again instead of saying that this one was wrong.
									inputTFA = ""
									alertText = localizedString("That code didn't work. Try the next one.")
									showAlert = true
								}
								presentTFAAlert = true
							} else {
								alertText = localizedFormat("Error: %@", info.error)
								showAlert = true
							}
						} else {
							alertText = info.error
							showAlert = true
						}
					} else {
						alertText = localizedFormat("Login failed (HTTP %d)", statusCode)
						showAlert = true
					}
				} else {
					alertText = error?.localizedDescription ?? localizedString("Could not reach the server")
					showAlert = true
				}
			}
		}
		task.resume()
	}
}

struct LoginView_Previews: PreviewProvider {
	static var previews: some View {
		LoginView(nil)
	}
}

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

private extension View {
	@ViewBuilder
	func bouncesOnlyWhenScrollable() -> some View {
		if #available(iOS 16.4, *) { scrollBounceBehavior(.basedOnSize) } else { self }
	}

	@ViewBuilder
	func dismissesKeyboardOnScroll() -> some View {
		if #available(iOS 16, *) { scrollDismissesKeyboard(.interactively) } else { self }
	}
}
