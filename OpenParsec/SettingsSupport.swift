import SwiftUI

extension Color {
	// The raised pair of grays iOS uses in dark sheets, for settings shown over the stream. The
	// normal black background would run into the black bars around the picture.
	static let raisedBackground = raised(.systemGroupedBackground)
	static let raisedRow = raised(.secondarySystemGroupedBackground)

	private static func raised(_ color: UIColor) -> Color {
		Color(uiColor: color.resolvedColor(with: UITraitCollection { traits in
			traits.userInterfaceStyle = .dark
			traits.userInterfaceLevel = .elevated
		}))
	}
}

// Slides or fades out without catching taps meant for what is underneath.
private struct PassthroughRemoval: ViewModifier {
	let shown: Bool
	var offset: CGFloat = 0

	func body(content: Content) -> some View {
		content
			.opacity(shown ? 1 : 0)
			.offset(x: shown || UIAccessibility.isReduceMotionEnabled ? 0 : offset)
			.allowsHitTesting(shown)
	}
}

extension AnyTransition {
	static func passthroughRemoval(offset: CGFloat = 0) -> AnyTransition {
		.modifier(active: PassthroughRemoval(shown: false, offset: offset), identity: PassthroughRemoval(shown: true))
	}
}

// NavigationStack, back to iOS 15.
struct Navigation<Content: View>: View {
	@ViewBuilder let content: Content

	var body: some View {
		if #available(iOS 16, *) {
			NavigationStack { content }
		} else {
			NavigationView { content }.navigationViewStyle(.stack)
		}
	}
}

extension View {
	// Closes a sheet whose changes apply right away, so there is nothing to confirm. Toolbar content
	// can't contain an `if` before iOS 16, so this chooses between whole toolbars.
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
}

extension View {
	// An iPad window has its close and resize controls over the top left corner. Toolbars make room for them, other
	// views have to ask. This changes nothing in full screen or on an iPhone.
	@ViewBuilder
	func clearOfWindowControls(_ edge: Edge.Set) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26, *) { containerCornerOffset(edge, sizeToFit: true) } else { self }
		#else
		self
		#endif
	}

	// Follows the rounding of the display where the system can tell.
	@ViewBuilder
	func clipConcentric(minimum: CGFloat) -> some View {
		#if compiler(>=6.2)
		if #available(iOS 26, *) {
			clipShape(.rect(corners: .concentric(minimum: .fixed(minimum)), isUniform: true))
		} else {
			clipShape(.rect(cornerRadius: minimum, style: .continuous))
		}
		#else
		clipShape(.rect(cornerRadius: minimum, style: .continuous))
		#endif
	}
}
