import SwiftUI

// The logo from the app icon. The artwork has wide empty margins, so this sizes the visible part.
struct LogoMark: View {
	let height: CGFloat

	var body: some View {
		Image("IconTransparent")
			.resizable()
			.frame(width: height * 1.5, height: height * 1.5)
			.frame(width: height * 0.66, height: height)
			.accessibilityHidden(true)
	}
}

// The app's name in the lettering of the launch screen.
struct Wordmark: View {
	let height: CGFloat

	var body: some View {
		Image("LogoShadow")
			.resizable()
			.frame(width: height * 1588 / 238, height: height)
			.accessibilityLabel(Text(verbatim: "OpenParsec"))
	}
}
