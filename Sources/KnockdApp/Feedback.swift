import AppKit

/// Opens a new, blank email for feedback.
enum Feedback {
    static let address = "sadhubhanu07@gmail.com"

    static var url: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [URLQueryItem(name: "subject", value: "Knockd feedback")]
        return components.url
    }

    static func compose() {
        if let url { NSWorkspace.shared.open(url) }
    }
}
