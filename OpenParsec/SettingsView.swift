import SwiftUI

struct SettingsView: View {
	// Over the stream this is a panel, not a system sheet, so it draws its own background.
	var overStream = false
	let close: () -> Void
	@ObservedObject private var settings = SettingsStore.shared

	var body: some View {
		Navigation {
			Form {
				Group {
					Section {
						ChoiceRow("Resolution", selection: $settings.resolution, options: ParsecResolution.resolutions.map { ($0.desc, $0) })
						ChoiceRow("Bitrate", selection: $settings.bitrate, options: [("Host Default", 0)] + ParsecResolution.bitrates.map { (localizedFormat("%d Mbps", $0), $0) })
						ChoiceRow("Frame Rate", selection: $settings.preferredFramesPerSecond, options: [("Auto (Device Max)", 0)] + [120, 60, 30].map { (localizedFormat("%d FPS", $0), $0) })
						ChoiceRow("Scaling", selection: $settings.videoScaling, options: [
							("Fit", .fit), ("Fill", .fill), ("Stretch", .stretch)
						])
						page("Video Decoding", "cpu") { VideoSettings() }
					} header: {
						Text("Picture")
					} footer: {
						Text("Your computer's display has to support the resolution and frame rate you pick.")
					}
					Section("Controls") {
						page("Touch & Pointer", "hand.point.up.left", value: settings.cursorMode == .direct ? "Direct" : "Touchpad") { PointerSettings() }
						page("Keyboard", "keyboard") { KeyboardSettings() }
						page("Controller", "gamecontroller") { ControllerSettings() }
						page("On-Screen Buttons", "square.on.square") { OverlaySettings() }
					}
					Section("App") {
						page("Sound & Background", "speaker.wave.2") { PlaybackSettings() }
						page("Privacy", "lock") { PrivacySettings() }
						page("Connection", "network") { ConnectionSettings() }
					}
					Section {
					} footer: {
						VStack(spacing: 12) {
							LogoMark(height: 44)
							Wordmark(height: 16)
							Text(Self.versionInfo).textSelection(.enabled)
						}
						.frame(maxWidth: .infinity)
					}
				}
				.listRowBackground(rowBackground)
			}
			.raisedForm(overStream)
			.navigationTitle("Settings")
			.navigationBarTitleDisplayMode(.inline)
			.closeButton(close)
		}
		.toggleStyle(SwitchToggleStyle(tint: Color("AccentColor")))
	}

	private var rowBackground: Color? { overStream ? .raisedRow : nil }

	private func page<Content: View>(_ title: LocalizedStringKey, _ icon: String, value: LocalizedStringKey? = nil, @ViewBuilder content: @escaping () -> Content) -> some View {
		NavigationLink {
			Form {
				Group(content: content).listRowBackground(rowBackground)
			}
			.raisedForm(overStream)
			.navigationTitle(title)
			.navigationBarTitleDisplayMode(.inline)
		} label: {
			HStack {
				Label(title, systemImage: icon)
				Spacer(minLength: 8)
				if let value { Text(value).foregroundStyle(.secondary) }
			}
		}
	}

	static var versionInfo: String {
		let info = Bundle.main.infoDictionary
		let version = info?["CFBundleShortVersionString"] as? String ?? "Unknown version"
		let commit = info?["GitCommitInfo"] as? String ?? "Unknown commit"
		return localizedFormat("Version %@-%@", version, commit)
	}
}

private extension View {
	@ViewBuilder
	func raisedForm(_ raised: Bool) -> some View {
		if #available(iOS 16, *), raised { scrollContentBackground(.hidden).background(Color.raisedBackground) } else { self }
	}
}

// MARK: - Rows

private struct ChoiceRow<Value: Hashable>: View {
	let title: LocalizedStringKey
	@Binding var selection: Value
	let options: [(label: String, value: Value)]

	init(_ title: LocalizedStringKey, selection: Binding<Value>, options: [(String, Value)]) {
		self.title = title
		_selection = selection
		self.options = options.map { (label: $0.0, value: $0.1) }
	}

	var body: some View {
		Picker(title, selection: $selection) {
			ForEach(options, id: \.value) { option in
				Text(localizedString(option.label)).tag(option.value)
			}
		}
		.pickerStyle(.menu)
		.tint(.secondary)
	}
}

private struct SliderRow: View {
	let title: LocalizedStringKey
	@Binding var value: Double
	let range: ClosedRange<Double>
	let step: Double

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack {
				Text(title)
				Spacer(minLength: 8)
				Text("\(value, specifier: "%.1f")×").monospacedDigit().foregroundStyle(.secondary)
			}
			Slider(value: $value, in: range, step: step) { Text(title) }
		}
		.padding(.vertical, 4)
	}
}

// MARK: - Pages

private struct VideoSettings: View {
	@ObservedObject private var settings = SettingsStore.shared

	var body: some View {
		Section {
			ChoiceRow("Codec", selection: $settings.decoder, options: [("H.264", .h264), ("Prefer H.265", .h265)])
		} footer: {
			Text("H.265 looks better at the same bitrate if your computer supports it. Changing this during a stream reconnects.")
		}
		Section {
			Toggle("Constant Frame Rate", isOn: $settings.constantFps)
		} footer: {
			Text("Your computer keeps sending frames when nothing on screen changes. Uses more data.")
		}
		Section {
			ChoiceRow("Renderer", selection: $settings.renderer, options: [("Metal", .metal), ("OpenGL", .opengl)])
		} footer: {
			Text("Use OpenGL only if the picture has problems with Metal. Applies to the next stream.")
		}
	}
}

private struct PointerSettings: View {
	@ObservedObject private var settings = SettingsStore.shared

	var body: some View {
		Section {
			Picker("Touch Mode", selection: $settings.cursorMode) {
				Text("Touchpad").tag(CursorMode.touchpad)
				Text("Direct").tag(CursorMode.direct)
			}
			.pickerStyle(.segmented)
			.listRowBackground(Color.clear)
			.listRowInsets(EdgeInsets())
		} footer: {
			Text(settings.cursorMode == .direct
				? "Tap anywhere to click there."
				: "Drag to move the pointer like a laptop touchpad, and tap to click.")
		}
		Section("Speed & Size") {
			SliderRow(title: "Pointer Speed", value: $settings.mouseSensitivity, range: 0.1...4, step: 0.1)
			SliderRow(title: "Scroll Speed", value: $settings.scrollSensitivity, range: 0.5...5, step: 0.5)
			SliderRow(title: "Cursor Size", value: $settings.cursorScale, range: 0.1...4, step: 0.1)
		}
		Section("Gestures") {
			Toggle("Pinch to Zoom", isOn: $settings.zoomEnabled)
			Toggle("Reverse Scrolling", isOn: $settings.reverseScrollDirection)
			if settings.cursorMode == .touchpad {
				Toggle("Keep Gliding After a Flick", isOn: $settings.cursorMomentum)
				Toggle("Double-Tap and Drag", isOn: $settings.tapToDrag)
			}
		}
		Section {
			ChoiceRow("Right Click Lands At", selection: $settings.rightClickPosition, options: [
				("First Finger", .firstFinger), ("Middle", .middle), ("Second Finger", .secondFinger)
			])
		} footer: {
			Text("Tap with two fingers to right click.")
		}
	}
}

private struct KeyboardSettings: View {
	@ObservedObject private var settings = SettingsStore.shared

	var body: some View {
		Section {
			Toggle("Option Key as Command", isOn: $settings.optionAsCommand)
		} footer: {
			Text("Option on a hardware keyboard acts as Command, or as the Windows key.")
		}
		Section {
			Toggle("Caps Lock as Esc and Fn", isOn: $settings.capsEscapeFn)
		} footer: {
			Text(settings.capsEscapeFn
				? "Tap Caps Lock for Esc. Hold Caps Lock with 1–9, 0, − or = for F1–F12. Other modifiers still work, e.g. Shift+Caps Lock+5 for Shift+F5. Replaces normal Caps Lock and overrides Option Key as Command during a stream. Turn off iPad's Caps Lock language switching if it intercepts the key."
				: "Experimental. For hardware keyboards without Esc or function keys.")
		}
		Section {
			Toggle("Windows Korean Keyboard", isOn: $settings.koreanKeyboard)
			if settings.koreanKeyboard {
				Toggle("Backtick (~) as 한/영", isOn: $settings.koreanBacktick)
			}
		} footer: {
			if settings.koreanKeyboard {
				Text("Right Alt, 한/영, Shift+Space and Ctrl+Space toggle the host IME. Use Korean 101-key Type 1 on Windows. Overrides Option Key as Command during a stream.")
			}
		}
	}
}

private struct ControllerSettings: View {
	@ObservedObject private var settings = SettingsStore.shared

	var body: some View {
		Section {
			Toggle("Legacy Gamepad Input", isOn: $settings.legacyGamepadInput)
		} footer: {
			Text("Leave this off unless your controller's buttons don't work. Analog sticks may stop working when it's on.")
		}
	}
}

private struct OverlaySettings: View {
	@ObservedObject private var settings = SettingsStore.shared

	var body: some View {
		Section {
			Toggle("Show Menu Button", isOn: Binding(get: { !settings.noOverlay }, set: { settings.noOverlay = !$0 }))
			Toggle("Show Keyboard Button", isOn: $settings.showKeyboardButton)
		} footer: {
			switch settings.menuSwipeEdge {
			case .left: Text("Without the buttons, swipe in from the left edge for the menu and tap with three fingers for the keyboard.")
			case .right: Text("Without the buttons, swipe in from the right edge for the menu and tap with three fingers for the keyboard.")
			case .off: Text("Without the buttons, tap with three fingers for the keyboard. Turn on Menu Edge Swipe to reach the menu.")
			}
		}
		Section {
			ChoiceRow("Menu Edge Swipe", selection: $settings.menuSwipeEdge, options: [
				("Off", .off), ("Left Edge", .left), ("Right Edge", .right)
			])
			Toggle("Hide Status Bar", isOn: $settings.hideStatusBar)
		} footer: {
			Text("The status bar only hides while you're connected.")
		}
		Section {
			Toggle("Show Stream Stats", isOn: $settings.alwaysShowStatus)
			Toggle("Show Render Stats", isOn: $settings.showRenderStats)
		} footer: {
			Text("Stream stats show delay, frame rate and bitrate along the top of the screen. Render stats add drawing details for troubleshooting.")
		}
	}
}

private struct PlaybackSettings: View {
	@ObservedObject private var settings = SettingsStore.shared

	var body: some View {
		Section {
			Toggle("Start Muted", isOn: $settings.startMuted)
			Toggle("Background Audio", isOn: $settings.backgroundAudio)
		} footer: {
			Text("Background audio keeps playing your computer's sound when you switch apps.")
		}
		Section {
			Toggle("Picture in Picture", isOn: $settings.enablePiP)
		} footer: {
			Text("Shows the stream in a small window when you leave the app. Changing this during a stream reconnects.")
		}
	}
}

private struct PrivacySettings: View {
	@ObservedObject private var settings = SettingsStore.shared

	var body: some View {
		Section {
			Toggle("Sync Clipboard", isOn: $settings.clipboardSync)
		} footer: {
			Text("Text you copy on this device can be pasted on your computer, and the other way round. Your computer sees everything you copy while a stream is open.")
		}
	}
}

private struct ConnectionSettings: View {
	@ObservedObject private var settings = SettingsStore.shared

	var body: some View {
		Section {
			Toggle("Connect When the App Opens", isOn: $settings.autoConnectOnLaunch)
		} footer: {
			Text("Goes back to your last computer if you left without disconnecting.")
		}
		Section {
			Toggle("Auto Reconnect", isOn: $settings.autoReconnect)
			if settings.autoReconnect {
				Toggle("Show Reconnect Errors", isOn: $settings.errorPrompts)
			}
		} footer: {
			Text("Tries again when the connection drops.")
		}
		Section {
			Toggle("Show Details While Connecting", isOn: $settings.showConnectionLog)
			Button("Share Connection Log", action: shareConnectionLog)
		} footer: {
			Text("The log helps to find out why a connection failed.")
		}
	}

	private func shareConnectionLog() {
		let stamp = DateFormatter()
		stamp.locale = Locale(identifier: "en_US_POSIX")
		stamp.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"
		let name = DateFormatter()
		name.locale = Locale(identifier: "en_US_POSIX")
		name.dateFormat = "yyyy-MM-dd-HHmmss"
		let device = UIDevice.current
		let reports = DiagnosticReports.shared.files
		let header = localizedFormat("OpenParsec %@, %@ on %@ %@, %@", SettingsView.versionInfo, device.model, device.systemName, device.systemVersion, stamp.string(from: Date())) + (reports.isEmpty ? "" : localizedFormat(", %d crash or hang reports attached", reports.count))
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("OpenParsec-\(name.string(from: Date())).log")
		guard (try? ConnectionLog.shared.export(header: header).write(to: url, atomically: true, encoding: .utf8)) != nil,
			  var top = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController else { return }
		while let presented = top.presentedViewController { top = presented }
		let sheet = UIActivityViewController(activityItems: [url] + reports, applicationActivities: nil)
		sheet.popoverPresentationController?.sourceView = top.view
		sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
		sheet.popoverPresentationController?.permittedArrowDirections = []
		top.present(sheet, animated: true)
	}
}

#Preview {
	SettingsView(close: {})
		.preferredColorScheme(.dark)
}
