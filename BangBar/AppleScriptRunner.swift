import Foundation
import OSLog

enum AppleScriptResult {
    case success(String)
    case failure(String)
}

nonisolated enum AppleScriptRunner {
    private static let logger = Logger(subsystem: "BangBar", category: "AppleScript")

    /// Runs through `/usr/bin/osascript` because `NSAppleScript` breaks under Hardened Runtime. Blocks; call off the main thread.
    static func run(_ source: String) -> AppleScriptResult {
        let pool = AppleScriptSessionPool.shared
        // A second attempt only replaces a session that died while idle.
        for _ in 0..<2 {
            guard let session = pool.take() else { break }
            guard case .result(let result) = session.run(source) else { continue }
            switch result {
            case .success:
                pool.giveBack(session)
            case .failure(let message):
                // Not reused: an error can leave it holding a connection to an application that has quit.
                logger.error("AppleScript failed: \(message, privacy: .public)")
                if message.isEmpty { return .failure("Unknown AppleScript error") }
            }
            return result
        }
        logger.error("osascript failed to launch")
        return .failure("osascript failed to launch")
    }

    static func output(of source: String) -> String? {
        guard case .success(let output) = run(source), !output.isEmpty else { return nil }
        return output
    }
}
