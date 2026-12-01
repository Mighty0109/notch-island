import Foundation

enum LidAwakeScripts {
    static let legacyPidFile = "/var/run/com.mighty.notch-island.lid-awake.pid"
    static let legacyLockDirectory = "/var/run/com.mighty.notch-island.lid-awake.lock"

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptQuote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    static func authorized(_ shell: String) -> String {
        "do shell script " + appleScriptQuote(shell) + " with administrator privileges"
    }

    private static let cleanup = "PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; "
        + "/bin/rm -f \(shellQuote(legacyPidFile)); /bin/rmdir \(shellQuote(legacyLockDirectory)) 2>/dev/null; "

    static let enable = cleanup + "/usr/bin/pmset -a disablesleep 1"
    static let disable = cleanup + "/usr/bin/pmset -a disablesleep 0"
}
