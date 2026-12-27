import SwiftUI

/**
 * Category Title
 *
 * Displays a title before the start of a list.
 */
struct CatTitle: View {
	var text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		HStack {
			Text(LocalizedStringKey(text))
			Spacer()
		}
		.padding(.horizontal)
		.padding(.vertical, 4)
	}
}

/**
 * Category List
 *
 * Displays a list of items. Acts as a container.
 * Use of `CatItem`s is recommended.
 */
struct CatList<Content: View>: View {
	var content: () -> Content

	init(@ViewBuilder content: @escaping () -> Content) {
		self.content = content
	}

	var body: some View {
		VStack(content: content)
			.padding(.vertical, 10)
			.background(Rectangle().fill(Color("BackgroundTab")).cornerRadius(10))
			.padding(.horizontal)
	}
}

/**
 * Category Item
 *
 * Displays a new item with a label in a list.
 * Should be used within `CatList`s.
 */
struct CatItem<Content: View>: View {
	var title: String
	var content: () -> Content

	init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
		self.title = title
		self.content = content
	}

	var body: some View {
		HStack {
			Text(LocalizedStringKey(title))
				.lineLimit(1)
			Spacer()
			content()
		}
		.padding(.horizontal)
	}
}

struct CatSlider: View {
	var title: String
	var value: Binding<Double>
	var range: ClosedRange<Double>
	var step: Double

	init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double) {
		self.title = title
		self.value = value
		self.range = range
		self.step = step
	}

	var body: some View {
		VStack(spacing: 4) {
			HStack {
				Text(LocalizedStringKey(title))
					.lineLimit(1)
				Spacer()
				Text(String(format: "%.1f", value.wrappedValue))
			}
			Slider(value: value, in: range, step: step)
		}
		.padding(.horizontal)
	}
}

struct ConnectionLogPanel: View {
	@ObservedObject var log = ConnectionLog.shared

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			ForEach(Array(log.lines.suffix(14).enumerated()), id: \.offset) { _, line in
				Text(line)
					.font(.system(size: 10, design: .monospaced))
					.foregroundColor(.white.opacity(0.85))
					.lineLimit(2)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
		.padding(10)
		.frame(maxWidth: 640)
		.background(Color.black.opacity(0.55))
		.cornerRadius(8)
		.padding(.horizontal, 16)
		.padding(.top, 8)
	}
}

/**
 * Choice
 *
 * Used to depict a single choice with a given label and value.
 */
struct Choice<T: Hashable> {
	var label: String
	var value: T

	init(_ label: String, _ value: T) {
		self.label = label
		self.value = value
	}
}

/**
 * Segmented Picker
 *
 * Displays a segmented picker with a given list of choices.
 */
struct SegmentPicker<SelectionValue: Hashable>: View {
	var selection: Binding<SelectionValue>
	var options: [Choice<SelectionValue>]

	init(selection: Binding<SelectionValue>, options: [Choice<SelectionValue>]) {
		self.selection = selection
		self.options = options
	}

	var body: some View {
		Picker("", selection: selection) {
			ForEach(options.indices, id: \.self) { i in
				Text(LocalizedStringKey(options[i].label)).tag(options[i].value)
			}
		}
		.pickerStyle(.segmented)
	}
}

/**
 * Multiple Choice Picker
 *
 * Displays a button that opens a menu to pick from a given list of choices.
 */
struct MultiPicker<SelectionValue: Hashable>: View {
	var selection: Binding<SelectionValue>
	var options: [Choice<SelectionValue>]

	@State var showChoices: Bool = false
	@State var valueText: String = "Choose..."

	init(selection: Binding<SelectionValue>, options: [Choice<SelectionValue>]) {
		self.selection = selection
		self.options = options
	}

	var body: some View {
		#if compiler(>=6.4)
		Picker("", selection: selection) {
			ForEach(options.indices, id: \.self) { i in
				Text(options[i].label).tag(options[i].value)
			}
		}
		.pickerStyle(.menu)
		#else
		if #available(iOS 15, *) {
			Picker("", selection: selection) {
				ForEach(options.indices, id: \.self) { i in
					Text(LocalizedStringKey(options[i].label)).tag(options[i].value)
				}
			}
			.pickerStyle(.menu)
		} else {
			// Dumb workaround for older iOS versions. -Angel
			Button(action: {showChoices.toggle()}) {
				HStack {
					Text(LocalizedStringKey(valueText))
						.multilineTextAlignment(.center)
						.padding(.trailing, -4)
					Image(systemName: "chevron.up.chevron.down")
						.font(.system(size: 12))
				}
				.foregroundColor(Color("AccentColor"))
			}
			.actionSheet(isPresented: $showChoices) {
				genActionSheet()
			}
			.onAppear {
				for option in options {
					if option.value == selection.wrappedValue {
						valueText = option.label
						break
					}
				}
			}
		}
		#endif
	}

	func genActionSheet() -> ActionSheet {
		let buttons = options.map { option in
			Alert.Button.default(Text(LocalizedStringKey(option.value == selection.wrappedValue ? "    \(option.label)  ✓" : option.label)), action: {select(option)})
		}
		return ActionSheet(title: Text("Pick your preference:"), buttons: buttons + [Alert.Button.cancel()])
	}

	func select(_ option: Choice<SelectionValue>) {
		valueText = option.label
		selection.wrappedValue = option.value
	}
}

struct ExUI_Previews: PreviewProvider {
	@State static var value1 = false
	@State static var value2 = true

	static var previews: some View {
		VStack {
			CatTitle("Category Title")
			CatList {
				CatItem("Category Item") {
					Toggle("", isOn: .constant(true))
						.frame(width: 80)
				}
			}
			CatTitle("Other Controls")
			CatList {
				CatItem("Segmented Picker") {
					SegmentPicker(selection: $value1, options:
					[
						Choice("False", false),
						Choice("True", true)
					])
					.frame(width: 180)
				}
				CatItem("Multiple Choice Picker") {
					MultiPicker(selection: $value2, options:
					[
						Choice("False", false),
						Choice("True", true)
					])
				}
			}
			Spacer()
		}
		.background(Rectangle().fill(Color("BackgroundGray")).edgesIgnoringSafeArea(.all))
		.foregroundColor(Color("Foreground"))
		.colorScheme(appScheme)
	}
}

struct ConnectionOverlay: View {
	enum Phase: String {
		case connecting = "Connecting"
		case approval = "Waiting for approval"
		case retry = "Trying again"
		case offline = "No network connection"
		case lost = "Connection lost"
		case starting = "Starting stream"
		case reconnecting = "Reconnecting"

		var detail: String {
			switch self {
			case .connecting: return "Requesting a connection to the host."
			case .approval: return "Someone on the host needs to accept your request."
			case .retry: return "The first attempt failed. Retrying once."
			case .offline: return "OpenParsec will reconnect when you’re back online."
			case .lost: return "Checking the connection to the host."
			case .starting: return "Connected. Waiting for the first frame."
			case .reconnecting: return "Restoring your session."
			}
		}

		var initial: Bool { self == .connecting || self == .approval || self == .retry }
	}

	let host: String
	let phase: Phase
	let showLog: Bool
	let cancel: () -> Void
	@State private var expanded = false
	@State private var started = Date()
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.dynamicTypeSize) private var typeSize

	private func emblem(_ diameter: CGFloat) -> some View {
		ZStack {
			Circle().fill(Color.streamViolet.opacity(0.24)).blur(radius: 24)
			Circle().stroke(Color.streamAccent.opacity(0.16), lineWidth: 2)
			TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || phase == .offline)) { time in
				let elapsed = time.date.timeIntervalSince(started)
				Circle().trim(from: 0, to: 0.72)
					.stroke(AngularGradient(colors: [.clear, .streamBlue, .streamViolet, .streamPink, .streamAccent], center: .center, startAngle: .zero, endAngle: .degrees(260)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
					.rotationEffect(.degrees(reduceMotion || phase == .offline ? -90 : elapsed * 165))
			}
			if phase == .offline {
				Image(systemName: "wifi.slash").font(.largeTitle).foregroundColor(.streamAccent)
			} else {
				Image("IconTransparent").resizable().scaledToFit().padding(3)
			}
		}
		.frame(width: diameter, height: diameter)
		.accessibilityHidden(true)
	}

	private var status: some View {
		VStack(spacing: 10) {
			if !host.isEmpty {
				Label(host, systemImage: "desktopcomputer")
					.font(.subheadline.weight(.semibold)).foregroundColor(.streamAccent)
					.lineLimit(2).truncationMode(.middle)
			}
			Text(localizedString(phase.rawValue))
				.font(.system(.title, design: .rounded).bold())
				.fixedSize(horizontal: false, vertical: true)
			Text(localizedString(phase.detail))
				.font(.subheadline).foregroundColor(.white.opacity(0.75))
				.fixedSize(horizontal: false, vertical: true)
			TimelineView(.periodic(from: started, by: 1)) { time in
				let seconds = max(0, Int(time.date.timeIntervalSince(started)))
				Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
					.font(.system(.footnote, design: .monospaced)).foregroundColor(.streamAccent)
					.accessibilityLabel("Elapsed time")
					.accessibilityValue("\(seconds) seconds")
			}
		}
		.multilineTextAlignment(.center)
	}

	var body: some View {
		GeometryReader { geo in
			let wide = geo.size.width >= 550 && geo.size.width > geo.size.height && !typeSize.isAccessibilitySize
			let short = geo.size.height < 450
			ZStack {
				Color.streamInk.opacity(0.97).ignoresSafeArea()
				RadialGradient(colors: [.streamViolet.opacity(0.20), .clear], center: .center, startRadius: 0, endRadius: 410)
					.ignoresSafeArea()
				ScrollView(showsIndicators: false) {
					VStack(spacing: short ? 14 : 24) {
						if wide {
							HStack(spacing: 32) {
								emblem(short ? 94 : 126)
								status.frame(maxWidth: 330)
							}
						} else {
							emblem(short ? 72 : 116)
							status.frame(maxWidth: 340)
						}
						Button(action: cancel) {
							Text(phase.initial ? "Cancel" : "Close")
								.font(.headline)
								.frame(maxWidth: 240, minHeight: 48)
								.background(Color.white.opacity(0.08), in: Capsule())
								.overlay(Capsule().stroke(Color.streamAccent.opacity(0.4)))
						}
						if showLog {
							Button { expanded.toggle() } label: {
								Label("Connection log", systemImage: expanded ? "chevron.up" : "chevron.down")
									.font(.footnote.weight(.medium)).foregroundColor(.streamAccent)
									.frame(minHeight: 44)
							}
							if expanded { ConnectionLogPanel() }
						}
					}
					.padding(.horizontal, 20).padding(.vertical, short ? 10 : 24)
					.frame(maxWidth: .infinity, minHeight: geo.size.height)
				}
			}
		}
		.foregroundColor(.white)
		.accessibilityAddTraits(.isModal)
	}
}

private extension Color {
	static let streamViolet = Color(red: 0.55, green: 0.22, blue: 1)
	static let streamPink = Color(red: 0.90, green: 0.23, blue: 0.98)
	static let streamBlue = Color(red: 0.20, green: 0.24, blue: 1)
	static let streamAccent = Color(red: 0.82, green: 0.63, blue: 1)
	static let streamInk = Color(red: 0.052, green: 0.038, blue: 0.10)
}
