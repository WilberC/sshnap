// Plain test harness: the macOS Command Line Tools ship no working XCTest, so
// the pure logic is compiled with swiftc and run as a binary.
// Run with: ./tests/run.sh
import Foundation

var failures = 0
var passed = 0

func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
    if condition {
        passed += 1
    } else {
        failures += 1
        print("FAIL \(name) (\(file):\(line))")
    }
}

// MARK: - S4: suggested port pool

let pool = PortSuggestion.suggestions
check(pool.count == 5, "five suggested ports")
check(Set(pool).count == 5, "suggested ports are distinct")
check(pool.allSatisfy { SSHPort.isValid($0) }, "suggested ports are valid")
check(!pool.contains(PortSuggestion.defaultPort), "pool excludes the default port")
check(pool.allSatisfy { $0 > 1023 }, "suggested ports need no root bind")
for common in [22, 2222, 22222, 2200, 80, 8080] {
    check(!pool.contains(common), "pool excludes commonly scanned port \(common)")
}
check(pool == pool.sorted(), "pool is shown in ascending order")

// MARK: - S4: port validation and titles

check(SSHPort.isValid(1), "port 1 is valid")
check(SSHPort.isValid(22), "port 22 is valid")
check(SSHPort.isValid(65535), "port 65535 is valid")
check(!SSHPort.isValid(0), "port 0 is invalid")
check(!SSHPort.isValid(-1), "negative ports are invalid")
check(!SSHPort.isValid(65536), "port 65536 is invalid")

check(SSHPort.parse("22953") == 22953, "plain digits parse")
check(SSHPort.parse("  22953  ") == 22953, "surrounding whitespace is trimmed")
check(SSHPort.parse("1") == 1, "port 1 parses")
check(SSHPort.parse("65535") == 65535, "port 65535 parses")
check(SSHPort.parse("00022") == 22, "leading zeros parse as 22")
check(SSHPort.parse("") == nil, "empty input is rejected")
check(SSHPort.parse("   ") == nil, "blank input is rejected")
check(SSHPort.parse("0") == nil, "0 is rejected")
check(SSHPort.parse("65536") == nil, "65536 is rejected")
check(SSHPort.parse("-22") == nil, "signed input is rejected")
check(SSHPort.parse("+22") == nil, "explicit plus is rejected")
check(SSHPort.parse("22a") == nil, "trailing garbage is rejected")
check(SSHPort.parse("22 33") == nil, "two numbers are rejected")
check(SSHPort.parse("22.5") == nil, "fractions are rejected")

check(SSHPort.menuTitle(for: 22) == "Default (22)", "default port title")
check(SSHPort.menuTitle(for: 22953) == "22953", "custom port title")

// MARK: - S4: sshd configuration file

check(SSHDConfig.path == "/etc/ssh/sshd_config.d/050-sshnap-port.conf",
      "managed config lives in the sshd_config.d drop-in directory")
let rendered = SSHDConfig.render(port: 22953)
check(SSHDConfig.port(from: rendered) == 22953, "rendered config round-trips")
check(rendered.contains("Port 22953"), "rendered config sets the port")
check(rendered.hasSuffix("\n"), "rendered config ends with a newline")
check(rendered.hasPrefix("#"), "rendered config starts with a comment")

check(SSHDConfig.port(from: "") == nil, "empty config has no port")
check(SSHDConfig.port(from: "#Port 22\n") == nil, "commented port is ignored")
check(SSHDConfig.port(from: "PermitRootLogin no\n") == nil, "unrelated directives are ignored")
check(SSHDConfig.port(from: "  Port   24077  \n") == 24077, "extra whitespace is tolerated")
check(SSHDConfig.port(from: "port 25164\n") == 25164, "directive name is case-insensitive")
check(SSHDConfig.port(from: "Port 0\n") == nil, "port 0 in config is ignored")
check(SSHDConfig.port(from: "Port 70000\n") == nil, "out-of-range port in config is ignored")
check(SSHDConfig.port(from: "Port 22953\nPort 24077\n") == 22953, "first port wins")
check(SSHDConfig.port(from: "# Managed by SSHNap\r\nPort 26110\r\n") == 26110,
      "CRLF line endings are tolerated")

// MARK: - S4: the privileged script writes the drop-in file through printf

let format = SSHDConfig.printfFormat(SSHDConfig.render(port: 24077))
check(!format.contains("\n"), "printf format has no raw newline")
check(!format.contains("'"), "printf format needs no shell quoting escape")
let scratch = URL(fileURLWithPath: CommandLine.arguments.count > 1
                  ? CommandLine.arguments[1] : NSTemporaryDirectory())
let target = scratch.appendingPathComponent("050-sshnap-port.conf")
let shell = Process()
shell.executableURL = URL(fileURLWithPath: "/bin/sh")
shell.arguments = ["-c", "/usr/bin/printf '\(format)' > \(target.path)"]
do {
    try shell.run()
    shell.waitUntilExit()
    check(shell.terminationStatus == 0, "printf writes the drop-in file")
} catch {
    check(false, "printf runs: \(error)")
}
let written = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
check(SSHDConfig.port(from: written) == 24077, "written file carries the custom port")
check(written == SSHDConfig.render(port: 24077), "written file matches the rendered text")

// MARK: - S1/S5: service state parsing

check(parseRemoteLogin("Remote Login: On\n") == true, "systemsetup reports On")
check(parseRemoteLogin("Remote Login: Off\n") == false, "systemsetup reports Off")
check(parseRemoteLogin("You need administrator access to run this tool... exiting!\n") == nil,
      "systemsetup permission complaint is not a state")
check(parseRemoteLogin("") == nil, "empty systemsetup output is not a state")
check(parseRemoteLogin("Remote Login: Sometimes\n") == nil, "unknown systemsetup wording is not a state")
check(parseRemoteLogin("  Remote Login: On  ") == true, "systemsetup output is trimmed")

let listening = """
COMMAND     PID USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
launchd       1 root   30u  IPv4 0x8fb1d9e2      0t0  TCP *:22 (LISTEN)
sshd        812 root    5u  IPv4 0x8fb1d9e3      0t0  TCP *:22953 (LISTEN)
sshd        812 root    6u  IPv6 0x8fb1d9e4      0t0  TCP *:22953 (LISTEN)
sshd       1042 root    4u  IPv4 0x1f2a8b0c      0t0  TCP 127.0.0.1:22 (LISTEN)
ControlCe  1057 wilber  9u  IPv4 0x2eb79b1f      0t0  TCP *:7000 (LISTEN)
sshd       1042 root    7u  IPv4 0x1f2a8b0d      0t0  TCP 10.0.0.5:22953 (ESTABLISHED)
"""
let sshdPorts = parseSSHDListeningPorts(listening)
check(sshdPorts == [22953, 22], "sshd listening ports are parsed, deduplicated and ordered")
check(parseSSHDListeningPorts("") == [], "empty lsof output has no sshd ports")
check(parseSSHDListeningPorts("COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME\n") == [],
      "lsof header only has no sshd ports")
check(parseSSHDListeningPorts("sshd 812 root 5u IPv4 0x8fb1 0t0 TCP *:bogus (LISTEN)\n") == [],
      "unparsable address yields no port")

check(candidatePorts(configuredPort: 22) == [22], "default config probes only port 22")
check(candidatePorts(configuredPort: 22953) == [22953, 22],
      "custom config probes the custom port and the default")

// MARK: - S5: state display

check(SSHState.off.text == "OFF", "off status text")
check(SSHState.off.text != "ON — port 22", "off status text is distinct")
check(SSHState.on(port: 22).text == "ON — port 22", "default on status text")
check(SSHState.on(port: 22953).text == "ON — port 22953", "custom port status text")
check(SSHState.on(port: nil).text == "ON — port unknown", "unknown port status text")
check(SSHState.on(port: 22) != .off, "on and off states differ")

// MARK: - S5: live state derived from observations

check(deriveState(configuredPort: 22, sshdPorts: [], accepting: [], serviceLoaded: false) == .off,
      "nothing loaded and nothing listening is off")
check(deriveState(configuredPort: 22, sshdPorts: [22], accepting: [22], serviceLoaded: true) == .on(port: 22),
      "loaded default listener is on, port 22")
check(deriveState(configuredPort: 22953, sshdPorts: [22953], accepting: [22953], serviceLoaded: true)
        == .on(port: 22953),
      "loaded custom listener is on, custom port")
check(deriveState(configuredPort: 22, sshdPorts: [], accepting: [22], serviceLoaded: false) == .on(port: 22),
      "a listener found by probing still counts as on")
check(deriveState(configuredPort: 22953, sshdPorts: [], accepting: [22953], serviceLoaded: true)
        == .on(port: 22953),
      "probing covers lsof hiding root processes")
check(deriveState(configuredPort: 22953, sshdPorts: [], accepting: [22], serviceLoaded: true) == .on(port: 22),
      "the reported port is the one actually listening, not the configured one")
check(deriveState(configuredPort: 22953, sshdPorts: [22953], accepting: [], serviceLoaded: true)
        == .on(port: 22953),
      "lsof port wins when probing fails")
check(deriveState(configuredPort: 22, sshdPorts: [], accepting: [], serviceLoaded: true)
        == .on(port: nil),
      "loaded but unobservable listener is on with an unknown port")
check(deriveState(configuredPort: 22, sshdPorts: [22953], accepting: [22953], serviceLoaded: false)
        == .on(port: 22953),
      "a listener on an unexpected port is reported truthfully")

// MARK: - Socket probe used for state polling

let openSocket = socket(AF_INET, SOCK_STREAM, 0)
check(openSocket >= 0, "test listener socket created")
var address = sockaddr_in()
address.sin_family = sa_family_t(AF_INET)
address.sin_addr.s_addr = inet_addr("127.0.0.1")
address.sin_port = 0
var listener = openSocket
let bound = withUnsafePointer(to: &address) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(openSocket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
    }
}
check(bound == 0, "test listener bound to loopback")
check(listen(openSocket, 4) == 0, "test listener started")
var length = socklen_t(MemoryLayout<sockaddr_in>.size)
let named = withUnsafeMutablePointer(to: &address) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        getsockname(openSocket, $0, &length)
    }
}
check(named == 0, "test listener port read")
let livePort = Int(UInt16(bigEndian: address.sin_port))
check(portIsAcceptingConnections(livePort), "probe finds a listening port")
close(listener)
listener = -1

let closedSocket = socket(AF_INET, SOCK_STREAM, 0)
var freeAddress = sockaddr_in()
freeAddress.sin_family = sa_family_t(AF_INET)
freeAddress.sin_addr.s_addr = inet_addr("127.0.0.1")
freeAddress.sin_port = 0
var freeLength = socklen_t(MemoryLayout<sockaddr_in>.size)
_ = withUnsafeMutablePointer(to: &freeAddress) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(closedSocket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
    }
}
_ = withUnsafeMutablePointer(to: &freeAddress) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        getsockname(closedSocket, $0, &freeLength)
    }
}
let freePort = Int(UInt16(bigEndian: freeAddress.sin_port))
close(closedSocket)
check(!portIsAcceptingConnections(freePort), "probe rejects a closed port")

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
