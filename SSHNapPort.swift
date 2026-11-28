import Foundation

/// The port pool offered in the "Port…" submenu. The default is 22 (what
/// Remote Login uses out of the box); the suggestions are calm, high ports
/// chosen to stay away from the numbers internet scanners try first (22, 2222,
/// 22222, 2200, 80, 443, 8080).
enum PortSuggestion {
    static let defaultPort = 22
    static let suggestions: [Int] = [22953, 24077, 25164, 26110, 27381]
}

/// Port validation and menu titles.
enum SSHPort {
    static func isValid(_ port: Int) -> Bool {
        (1...65535).contains(port)
    }

    /// Parses typed input for the "Custom…" item: digits only, 1-65535.
    static func parse(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
              let port = Int(trimmed),
              isValid(port)
        else { return nil }
        return port
    }

    static func menuTitle(for port: Int) -> String {
        port == PortSuggestion.defaultPort ? "Default (\(port))" : "\(port)"
    }
}

/// The drop-in file that tells sshd which port to serve. macOS includes
/// `/etc/ssh/sshd_config.d/*` from `/etc/ssh/sshd_config`, so a single file
/// here is enough and restoring the default is just removing it.
enum SSHDConfig {
    static let path = "/etc/ssh/sshd_config.d/050-sshnap-port.conf"

    static func render(port: Int) -> String {
        render(portText: "\(port)")
    }

    private static func render(portText: String) -> String {
        """
        # Managed by SSHNap: custom SSH port.
        # Delete this file (or use SSHNap > Port… > Default (22)) to restore 22.
        Port \(portText)
        """
        + "\n"
    }

    /// The drop-in as a printf format with one `%s` for the port, used by the
    /// Touch ID helper, which receives the (validated) port as an argument.
    static var printfTemplate: String {
        printfFormat(render(portText: "\u{0}")).replacingOccurrences(of: "\u{0}", with: "%s")
    }

    /// The same text as a POSIX `printf` format string, so the privileged
    /// script can write the file with a single-quoted argument.
    static func printfFormat(_ text: String) -> String {
        var format = ""
        for character in text {
            switch character {
            case "\\": format += "\\\\"
            case "%": format += "%%"
            case "\n": format += "\\n"
            case "\r": format += "\\r"
            default: format.append(character)
            }
        }
        return format
    }

    /// The port the managed configuration asks for, if any.
    static func port(from text: String) -> Int? {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init) ?? ""
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 2, fields[0].lowercased() == "port" else { continue }
            guard let port = Int(fields[1]), SSHPort.isValid(port) else { continue }
            return port
        }
        return nil
    }
}
