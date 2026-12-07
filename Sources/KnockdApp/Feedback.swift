import AppKit

/// Opens a new email to the maker, with the details that make a report useful.
enum Feedback {
    static let address = "sadhubhanu07@gmail.com"

    static var details: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "Knockd \(version) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · \(macModel)"
    }

    static var url: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [
            URLQueryItem(name: "subject", value: "Knockd feedback"),
            URLQueryItem(name: "body", value: "\n\n—\n\(details)"),
        ]
        return components.url
    }

    static func compose() {
        if let url { NSWorkspace.shared.open(url) }
    }

    private static var macModel: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
    }
}
