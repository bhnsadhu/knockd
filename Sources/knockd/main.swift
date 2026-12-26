import Foundation
import KnockCore

setvbuf(stdout, nil, _IOLBF, 0)
// Sockets use SO_NOSIGPIPE, so SIGPIPE stays default: `knockd --probe | head` exits cleanly.

let usage = """
knockd — knock detection service for Knockd (needs root)

usage: knockd [mode] [options]

modes:
  (none)            run as the background service the app connects to
  --check           say whether this Mac has the motion sensor (no root needed)
  --probe           print raw sensor values once a second
  --taps            print every detected knock
  --detect          print knocks, and each pattern of 2 to 4 knocks

options:
  --threshold G     minimum knock strength in g (default 0.05)
  --move DPS        rotation (deg/s) treated as "Mac is moving" (default 8)
  --interval US     sensor report interval in microseconds (default 1000)
  --socket PATH     socket path (default \(KnockSocket.path))
"""

var options = Options()
var arguments = Array(CommandLine.arguments.dropFirst())

func value(for flag: String) -> String {
    guard !arguments.isEmpty else {
        fputs("knockd: \(flag) needs a value\n", stderr)
        exit(2)
    }
    return arguments.removeFirst()
}

while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--check":
        let present = SPUSensor.isPresent
        print(present ? "This Mac has the motion sensor." : "This Mac doesn't have the motion sensor Knockd listens to.")
        exit(present ? 0 : 1)
    case "--probe": options.mode = .probe
    case "--taps": options.mode = .taps
    case "--detect": options.mode = .detect
    case "--threshold": options.threshold = Double(value(for: argument))
    case "--move": options.moveThreshold = Double(value(for: argument))
    case "--interval": options.interval = Int(value(for: argument)) ?? options.interval
    case "--socket": options.socketPath = value(for: argument)
    case "-h", "--help":
        print(usage)
        exit(0)
    default:
        fputs("knockd: unknown argument \(argument)\n\n\(usage)\n", stderr)
        exit(2)
    }
}

let daemon = Daemon(options: options)
daemon.run()
RunLoop.main.run()
