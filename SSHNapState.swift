import Darwin
import Foundation

/// What the menu bar shows: the real Remote Login state, not an assumption.
enum SSHState: Equatable {
    case off
    /// Listening, with the observed port when it could be determined.
    case on(port: Int?)

    var text: String {
        switch self {
        case .off:
            return "OFF"
        case .on(let port):
            guard let port else { return "ON — port unknown" }
            return "ON — port \(port)"
        }
    }

    var isOn: Bool {
        if case .on = self { return true }
        return false
    }
}

/// Parses `systemsetup -getremotelogin`. Without administrator rights that
/// tool answers with a complaint instead of a state, so nil means "unknown".
func parseRemoteLogin(_ output: String) -> Bool? {
    let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
    guard line.lowercased().hasPrefix("remote login:") else { return nil }
    let value = line.dropFirst("remote login:".count)
        .trimmingCharacters(in: .whitespaces)
        .lowercased()
    switch value {
    case "on": return true
    case "off": return false
    default: return nil
    }
}

/// Ports that `lsof -nP -iTCP -sTCP:LISTEN` reports for sshd, in output order
/// and without duplicates (IPv4 and IPv6 listeners repeat the same port).
func parseSSHDListeningPorts(_ lsofOutput: String) -> [Int] {
    var ports: [Int] = []
    for line in lsofOutput.split(whereSeparator: \.isNewline) {
        let fields = line.split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count >= 3, fields[0] == "sshd" else { continue }
        guard let listenIndex = fields.firstIndex(of: "(LISTEN)"), listenIndex > 0 else { continue }
        let address = fields[listenIndex - 1]
        guard let colon = address.lastIndex(of: ":") else { continue }
        guard let port = Int(address[address.index(after: colon)...]), SSHPort.isValid(port) else { continue }
        if !ports.contains(port) {
            ports.append(port)
        }
    }
    return ports
}

/// Ports worth checking for a listener: the configured one and the default.
func candidatePorts(configuredPort: Int) -> [Int] {
    configuredPort == PortSuggestion.defaultPort
        ? [PortSuggestion.defaultPort]
        : [configuredPort, PortSuggestion.defaultPort]
}

/// Combines the three observations into the state shown to the user. A port
/// reported by lsof wins, then a port that accepted a connection, and a loaded
/// service without a visible listener still counts as on.
func deriveState(
    configuredPort: Int,
    sshdPorts: [Int],
    accepting: [Int],
    serviceLoaded: Bool
) -> SSHState {
    if let port = sshdPorts.first { return .on(port: port) }
    if let port = accepting.first { return .on(port: port) }
    if serviceLoaded { return .on(port: nil) }
    return .off
}

/// Whether something accepts TCP connections on `port` on loopback. This is
/// the check that keeps working when lsof cannot see root-owned sockets.
func portIsAcceptingConnections(_ port: Int, host: String = "127.0.0.1",
                                timeout: TimeInterval = 0.25) -> Bool {
    guard SSHPort.isValid(port) else { return false }
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }

    let flags = fcntl(descriptor, F_GETFL, 0)
    guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else { return false }

    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(UInt16(port)).bigEndian
    address.sin_addr.s_addr = inet_addr(host)

    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    if result == 0 { return true }
    guard errno == EINPROGRESS else { return false }

    var pending = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
    guard poll(&pending, 1, Int32(timeout * 1000)) > 0 else { return false }

    var socketError: Int32 = 0
    var size = socklen_t(MemoryLayout<Int32>.size)
    guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &socketError, &size) == 0 else { return false }
    return socketError == 0
}

/// The menu status line: when SSH is on it also names this Mac's local IPv4,
/// so the `ssh user@<ip>` target is right there. Off never shows an address.
func statusLine(for state: SSHState, localIP: String?) -> String {
    guard case .on(let port) = state, let localIP else { return state.text }
    let portText = port.map { "port \($0)" } ?? "port unknown"
    return "ON — \(localIP), \(portText)"
}

/// Picks the address other machines on the LAN would use: en0 first, then any
/// other en* interface, then anything else; loopback and self-assigned
/// link-local (169.254.x.x) addresses never qualify.
func preferredLocalIPv4(_ candidates: [(interface: String, address: String)]) -> String? {
    let usable = candidates.filter {
        $0.interface != "lo0"
            && !$0.address.hasPrefix("127.")
            && !$0.address.hasPrefix("169.254.")
    }
    func rank(_ name: String) -> Int {
        if name == "en0" { return 0 }
        if name.hasPrefix("en") { return 1 }
        return 2
    }
    return usable.enumerated()
        .min { (rank($0.element.interface), $0.offset) < (rank($1.element.interface), $1.offset) }?
        .element.address
}

/// The IPv4 addresses of the interfaces that are up, via getifaddrs.
func localIPv4Candidates() -> [(interface: String, address: String)] {
    var result: [(interface: String, address: String)] = []
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0, let first = head else { return result }
    defer { freeifaddrs(head) }
    var cursor: UnsafeMutablePointer<ifaddrs>? = first
    while let entry = cursor {
        defer { cursor = entry.pointee.ifa_next }
        let flags = Int32(entry.pointee.ifa_flags)
        guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0,
              let addr = entry.pointee.ifa_addr,
              addr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                          nil, 0, NI_NUMERICHOST) == 0 else { continue }
        result.append((String(cString: entry.pointee.ifa_name), String(cString: host)))
    }
    return result
}
