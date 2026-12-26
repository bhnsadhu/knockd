import Foundation
import KnockCore

/// Knock history in ~/Library/Logs/Knockd.log: each knock, each pattern,
/// and why nothing fired when nothing did. Records knocks only, never keys or
/// clicks. Trimmed to the newest half once it passes 512 KB. `tips` is what the
/// side is read from (`Tap.sideFeatures`), to see why one was misread.
///
///     ── Monday, December 7 ──
///
///     00:22:23.80   knock   left   99%   0.045 g   tips -0.91 -0.85 -0.93
///     00:22:24.05   knock   left   98%   0.030 g   tips -0.77 -0.90 -0.88
///     00:22:24.66   ✓ Knock left → Safari: File › New Tab   (left 99%)
///
///     00:22:27.96   ✗ 5 knocks in a row: knock 2 to 4 times
enum KnockLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Knockd.log")

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SS"
        return f
    }()

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMMM d"
        return f
    }()

    private static var lastDay: String?
    /// Only the real app writes the log, so test runs never pollute it.
    static var isEnabled = Bundle.main.bundleIdentifier == "com.knockd.app"

    /// One knock, and why it was skipped if it was.
    static func knock(_ tap: Tap, guess: (side: Side, confidence: Double)?, skipped: String? = nil) {
        let side = guess.map { $0.side.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0)
            + String(format: "%3d%%", Int(($0.confidence * 100).rounded())) } ?? "side ?    "
        var line = String(format: "  knock   %@   %.3f g", side, tap.magnitude)
        line += "   tips " + tap.sideFeatures.map { String(format: "%+.2f", $0) }.joined(separator: " ")
        if let skipped { line += "   · skipped: \(skipped)" }
        write(line)
    }

    /// A trigger ran. Closes the burst with a blank line.
    static func fired(_ text: String) { write("✓ " + text, endsBurst: true) }

    /// A burst that did nothing, and why. Closes the burst with a blank line.
    static func ignored(_ text: String) { write("✗ " + text, endsBurst: true) }

    /// Extra detail under the line above.
    static func detail(_ text: String) { write("    " + text) }

    /// Anything else worth recording: service, calibration.
    static func event(_ text: String) { write("• " + text, endsBurst: true) }

    private static func write(_ message: String, endsBurst: Bool = false) {
        guard isEnabled else { return }
        let now = Date()
        var text = ""
        let day = dayFormat.string(from: now)
        if day != lastDay {
            lastDay = day
            text += "\n── \(day) ──\n\n"
        }
        text += "\(timeFormat.string(from: now))   \(message)\n" + (endsBurst ? "\n" : "")
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            if size > 512 * 1024, let old = try? Data(contentsOf: url) {
                try? Data(old.suffix(256 * 1024)).write(to: url)
                _ = try? handle.seekToEnd()
            }
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
