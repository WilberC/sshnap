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

// MARK: - S9: parameterised sshd drop-in for the Touch ID helper

let template = SSHDConfig.printfTemplate
let templated = Process()
templated.executableURL = URL(fileURLWithPath: "/usr/bin/printf")
templated.arguments = [template, "24077"]
let templatePipe = Pipe()
templated.standardOutput = templatePipe
try? templated.run()
templated.waitUntilExit()
let templateOut = String(data: templatePipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
check(templateOut == SSHDConfig.render(port: 24077), "printf template with a port renders the same drop-in")
check(template.components(separatedBy: "%s").count == 2, "template has exactly one %s slot")

check(sudoersRule(user: "wilber", helper: "/Library/PrivilegedHelperTools/com.wilberc.sshnap.ctl")
      == "wilber ALL=(root) NOPASSWD: /Library/PrivilegedHelperTools/com.wilberc.sshnap.ctl\n",
      "sudoers rule allows only the helper, as root, for this user")
check(sudoersRule(user: "bad user", helper: "/x") == nil, "a user name with spaces is refused")
check(sudoersRule(user: "a,ALL", helper: "/x") == nil, "a user name with sudoers syntax is refused")
check(sudoersRule(user: "", helper: "/x") == nil, "an empty user name is refused")
for bad in ["wilber!", "wilber ALL=(ALL) NOPASSWD: ALL", "-wilber", "w~", "wil\nber"] {
    check(sudoersRule(user: bad, helper: "/x") == nil, "user name \(bad.debugDescription) is refused")
}

let script = helperScript(enable: "echo E", disable: "echo D", portDefault: "echo P22", portCustom: "echo \"P$port\"")
let scriptURL = scratch.appendingPathComponent("helper.sh")
try? script.write(to: scriptURL, atomically: true, encoding: .utf8)
func runHelper(_ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = [scriptURL.path] + args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = Pipe()
    try? p.run()
    p.waitUntilExit()
    let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    return (p.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
}
check(runHelper(["enable"]) == (0, "E"), "helper enable runs the enable command")
check(runHelper(["disable"]) == (0, "D"), "helper disable runs the disable command")
check(runHelper(["port", "22"]) == (0, "P22"), "helper port 22 restores the default")
check(runHelper(["port", "22953"]) == (0, "P22953"), "helper port N applies the custom port")
for bad in ["", "0", "022", "65536", "99999999999", "22;id", "$(id)", "-1", "2 2",
            " 22", "22 ", "+22", "22\n", "000022", "65535\n"] {
    check(runHelper(["port", bad]).0 == 64, "helper refuses port \"\(bad)\"")
}
check(runHelper(["port", "1"]) == (0, "P1"), "helper accepts the lowest port")
check(runHelper(["port", "65535"]) == (0, "P65535"), "helper accepts the highest port")
check(runHelper(["rm"]).0 == 64, "helper refuses unknown verbs")
check(runHelper([]).0 == 64, "helper refuses no verb")

check(!requiresTouchID(verb: "disable"), "disabling SSH needs no fingerprint")
check(requiresTouchID(verb: "enable"), "enabling SSH needs the fingerprint")
check(requiresTouchID(verb: "port"), "changing the port needs the fingerprint")
check(requiresTouchID(verb: "anything-else"), "unknown actions default to the fingerprint")
for variant in ["DISABLE", "Disable", " disable", "disable ", "disable\n", "disablex",
                "disabled", "xdisable", "disable;enable", "", "port 22"] {
    check(requiresTouchID(verb: variant), "verb \(variant.debugDescription) must not skip Touch ID")
}

// MARK: - S8: local IP next to ON

check(statusLine(for: .on(port: 22), localIP: "192.168.1.140") == "ON — 192.168.1.140, port 22",
      "on status shows the local IP and the port")
check(statusLine(for: .on(port: 22953), localIP: "10.0.0.5") == "ON — 10.0.0.5, port 22953",
      "on status shows the local IP with a custom port")
check(statusLine(for: .on(port: 22), localIP: nil) == "ON — port 22",
      "on status without a network keeps the plain port text")
check(statusLine(for: .on(port: nil), localIP: "192.168.1.140") == "ON — 192.168.1.140, port unknown",
      "on status with an unknown port still shows the IP")
check(statusLine(for: .off, localIP: "192.168.1.140") == "OFF", "off status never shows the IP")

check(preferredLocalIPv4([("lo0", "127.0.0.1"), ("en0", "192.168.1.140")]) == "192.168.1.140",
      "loopback is never the local IP")
check(preferredLocalIPv4([("utun3", "100.64.0.2"), ("en1", "10.0.0.7"), ("en0", "192.168.1.140")]) == "192.168.1.140",
      "en0 wins over other interfaces")
check(preferredLocalIPv4([("utun3", "100.64.0.2"), ("en5", "10.0.0.7")]) == "10.0.0.7",
      "an en* interface wins over a VPN tunnel")
check(preferredLocalIPv4([("en0", "169.254.10.3"), ("en1", "10.0.0.7")]) == "10.0.0.7",
      "self-assigned link-local addresses are skipped")
check(preferredLocalIPv4([("en5", "10.0.0.9"), ("en7", "10.0.0.7")]) == "10.0.0.9",
      "equal-rank interfaces keep discovery order")
check(preferredLocalIPv4([("en1", "127.0.0.2")]) == nil, "any 127.x address is loopback")
check(preferredLocalIPv4([("lo0", "127.0.0.1")]) == nil, "no network yields no IP")
check(preferredLocalIPv4([]) == nil, "no interfaces yields no IP")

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
