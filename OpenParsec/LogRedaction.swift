import Foundation

// The SDK is closed source and its log lines are passed on verbatim, both to the system log and
// to the connection log people share in bug reports. Strip whatever could identify a session,
// a computer or a network before a line leaves the SDK callback.
enum LogRedaction {
	private static let rules: [(NSRegularExpression, String)] = [
		(#"(?i)\b(session_?id|secret|token|password)(["']?\s*[=:]\s*["']?)[^\s"'&,}]+"#, "$1$2<redacted>"),
		(#"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, "<ip>"),
		(#"(?<![\w:])(?:(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}|(?=[0-9A-Fa-f:]*::)[0-9A-Fa-f:]{3,39})(?![\w:])"#, "<ip>"),
		// session and peer ids are long runs of letters and digits
		(#"(?<![\w-])(?=[A-Za-z_-]*\d)[\w-]{24,}(?![\w-])"#, "<id>")
	].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

	static func apply(_ line: String) -> String {
		rules.reduce(line) { text, rule in
			rule.0.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.1)
		}
	}
}
