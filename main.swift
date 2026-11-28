import Cocoa
import ServiceManagement

/// Remote Login is the system ssHD. Enabling and disabling it goes through
/// `systemsetup`, which flips the persistent launchd service (it survives a
/// reboot); every privileged step asks macOS for the administrator password
/// with `do shell script … with administrator privileges`, so nothing is stored.
///
/// On macOS the socket that accepts SSH connections belongs to launchd
/// (`/System/Library/LaunchDaemons/ssh.plist`, `SockServiceName ssh`), not to
/// sshd itself, so sshd_config alone cannot move the port. A custom port is
/// therefore installed twice: `Port N` in `/etc/ssh/sshd_config.d/` (honoured by
/// sshd whenever it runs on its own) and an administrator copy of that
/// LaunchDaemon in `/Library/LaunchDaemons/com.openssh.sshd.plist` whose
/// `SockServiceName` is the numeric port (the drop-in wins over Apple's copy).
/// Restoring the default deletes both files, so port 22 always comes back.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let statusLineItem = NSMenuItem()
    private let toggleItem = NSMenuItem()
    private let portItem = NSMenuItem()
    private let passwordItem = NSMenuItem()

    private let configPath = SSHDConfig.path
    private let overridePath = "/Library/LaunchDaemons/com.openssh.sshd.plist"
    private let systemPlistPath = "/System/Library/LaunchDaemons/ssh.plist"
    private let serviceLabel = "com.openssh.sshd"

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        let menu = NSMenu()
        menu.delegate = self

        // S5: the live state, refreshed on every menu open and after each action.
        statusLineItem.isEnabled = false
        menu.addItem(statusLineItem)
        menu.addItem(.separator())

        // S1: one click turns Remote Login on or off.
        toggleItem.title = "Enable SSH"
        toggleItem.action = #selector(toggleRemoteLogin)
        toggleItem.target = self
        menu.addItem(toggleItem)

        // S4: the port, with a small pool of uncommon suggestions and custom entry.
        portItem.title = "Port…"
        portItem.submenu = buildPortMenu()
        menu.addItem(portItem)

        // S7: the app schedules itself at session start. SMAppService's own
        // registration is the whole mechanism — no helper, no daemon, no
        // admin dialog. The checkmark is read back from the system, never
        // cached.
        loginItem.title = "Start at Login"
        loginItem.action = #selector(toggleLoginItem)
        loginItem.target = self
        menu.addItem(loginItem)

        menu.addItem(.separator())

        // S2: no separate credential is created or stored.
        passwordItem.title = "SSH login uses your Mac account password"
        passwordItem.isEnabled = false
        menu.addItem(passwordItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit SSHNap",
                                  action: #selector(NSApplication.terminate(_:)),
                                  keyEquivalent: "q")
        menu.addItem(quitItem)

        statusItem.menu = menu
        refreshUI()
        logEvent("started (\(readState().text))")
    }

    // MARK: - Menu

    private func buildPortMenu() -> NSMenu {
        let menu = NSMenu()

        let defaultItem = NSMenuItem(title: SSHPort.menuTitle(for: PortSuggestion.defaultPort),
                                     action: #selector(selectPort(_:)), keyEquivalent: "")
        defaultItem.target = self
        defaultItem.tag = PortSuggestion.defaultPort
        menu.addItem(defaultItem)

        menu.addItem(.separator())

        for port in PortSuggestion.suggestions {
            let item = NSMenuItem(title: SSHPort.menuTitle(for: port),
                                  action: #selector(selectPort(_:)), keyEquivalent: "")
            item.target = self
            item.tag = port
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let customItem = NSMenuItem(title: "Custom…",
                                    action: #selector(promptForCustomPort), keyEquivalent: "")
        customItem.target = self
        menu.addItem(customItem)

        return menu
    }

    private func statusImage(on: Bool) -> NSImage? {
        let candidates = on
            ? ["terminal.fill", "lock.shield.fill", "network"]
            : ["terminal", "lock.slash", "network.slash"]
        for name in candidates {
            if let image = NSImage(systemSymbolName: name, accessibilityDescription: "SSHNap") {
                image.isTemplate = true
                return image
            }
        }
        return nil
    }

    private func refreshUI(state: SSHState? = nil) {
        let current = state ?? readState()
        statusItem.button?.image = statusImage(on: current.isOn)
        statusItem.button?.toolTip = "SSHNap: \(current.text)"
        statusLineItem.title = current.text
        toggleItem.title = current.isOn ? "Disable SSH" : "Enable SSH"
        toggleItem.state = current.isOn ? .on : .off

        let activePort = configuredPort()
        for item in portItem.submenu?.items ?? [] where item.action == #selector(selectPort(_:)) {
            item.state = item.tag == activePort ? .on : .off
        }
        syncLoginItemState()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshUI()
    }

    // MARK: - Start at Login (S7)

    private let loginItem = NSMenuItem()

    /// Toggles the app's own login-item registration. The checkmark always
    /// reflects what the system says right now, never a cached flag — a
    /// stale checkbox would promise a boot behavior that is not there.
    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            // Registration failures surface in the status line, not a
            // checkbox that lies.
            statusLineItem.title = "Start at Login: \(error.localizedDescription)"
        }
        refreshUI()
    }

    private func syncLoginItemState() {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    // MARK: - Live state

    /// The port this app asked for: our drop-in file, or 22.
    private func configuredPort() -> Int {
        guard let text = try? String(contentsOfFile: configPath, encoding: .utf8),
              let port = SSHDConfig.port(from: text)
        else { return PortSuggestion.defaultPort }
        return port
    }

    private var serviceLoaded: Bool {
        runProcess("/bin/launchctl", ["print", "system/\(serviceLabel)"]).status == 0
    }

    private func readState() -> SSHState {
        let configured = configuredPort()
        let lsofOutput = runProcess("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN"]).output
        let sshdPorts = parseSSHDListeningPorts(lsofOutput)
        let accepting = candidatePorts(configuredPort: configured)
            .filter { portIsAcceptingConnections($0) }
        return deriveState(configuredPort: configured,
                           sshdPorts: sshdPorts,
                           accepting: accepting,
                           serviceLoaded: serviceLoaded)
    }

    /// After an action the service needs a moment to bind its socket, so poll
    /// briefly until the expected on/off state appears.
    private func pollState(expecting: Bool?) -> SSHState {
        var observed = readState()
        for _ in 0..<11 {
            guard let expecting, observed.isOn != expecting else { break }
            Thread.sleep(forTimeInterval: 0.2)
            observed = readState()
        }
        return observed
    }

    // MARK: - Privileged actions (S3)

    private func runProcess(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    /// Runs a shell command as root after macOS itself collects the password.
    private func runPrivileged(_ command: String) -> (status: Int32, output: String) {
        let script = "do shell script \"\(appleScriptLiteral(command))\" with administrator privileges"
        return runProcess("/usr/bin/osascript", ["-e", script])
    }

    private func appleScriptLiteral(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func singleQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Re-reads the listening socket after the files changed. Only touches the
    /// service when it is loaded, so choosing a port never turns SSH on.
    private var reloadListenerCommand: String {
        "if /bin/launchctl print system/\(serviceLabel) >/dev/null 2>&1; "
            + "then /bin/launchctl bootout system/\(serviceLabel) >/dev/null 2>&1; "
            + "if [ -f \(overridePath) ]; "
            + "then /bin/launchctl bootstrap system \(overridePath) >/dev/null 2>&1; "
            + "else /bin/launchctl bootstrap system \(systemPlistPath) >/dev/null 2>&1; "
            + "fi; fi"
    }

    /// The exact shell commands that will run with administrator rights, for
    /// auditing and for the syntax check in `tests/run.sh`.
    func scriptAudit() -> String {
        let scripts: [(String, String)] = [
            ("enable", enableCommand),
            ("disable", disableCommand),
            ("port-default", portCommand(for: PortSuggestion.defaultPort)),
            ("port-custom", portCommand(for: PortSuggestion.suggestions[0])),
        ]
        return scripts.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
    }

    private var enableCommand: String {
        "/usr/bin/systemsetup -setremotelogin on || exit $?; " + reloadListenerCommand
    }

    private var disableCommand: String {
        "/usr/bin/systemsetup -setremotelogin off; rc=$?; "
            + "/bin/launchctl bootout system/\(serviceLabel) >/dev/null 2>&1; exit $rc"
    }

    private func portCommand(for port: Int) -> String {
        if port == PortSuggestion.defaultPort {
            return "/bin/rm -f \(configPath) \(overridePath); " + reloadListenerCommand
        }
        let format = singleQuoted(SSHDConfig.printfFormat(SSHDConfig.render(port: port)))
        return "/bin/mkdir -p /etc/ssh/sshd_config.d; "
            + "/usr/bin/printf \(format) > \(configPath); "
            + "/bin/chmod 644 \(configPath); "
            + "/bin/cp \(systemPlistPath) \(overridePath); "
            + "/usr/bin/plutil -replace Sockets.Listeners.SockServiceName -integer \(port) \(overridePath); "
            + "/usr/bin/plutil -replace Disabled -bool NO \(overridePath); "
            + "/usr/bin/plutil -lint \(overridePath) >/dev/null "
            + "|| { /bin/rm -f \(overridePath); exit 1; }; "
            + reloadListenerCommand
    }

    private func isCancellation(_ output: String) -> Bool {
        let lowered = output.lowercased()
        return lowered.contains("-128")
            || lowered.contains("canceled")
            || lowered.contains("cancelled")
            || lowered.contains("user canceled")
    }

    // MARK: - Actions

    @objc private func toggleRemoteLogin() {
        let before = pollState(expecting: nil)
        let enable = !before.isOn
        let outcome = runPrivileged(enable ? enableCommand : disableCommand)
        logEvent("\(enable ? "enable" : "disable") exit \(outcome.status): "
                 + outcome.output.trimmingCharacters(in: .whitespacesAndNewlines))
        let after = pollState(expecting: enable)
        refreshUI(state: after)
        if isCancellation(outcome.output) { return }
        if enable, !after.isOn {
            showAlert(title: "Could Not Enable SSH", message: failureMessage(outcome))
        } else if !enable, after.isOn {
            showAlert(title: "Could Not Disable SSH", message: failureMessage(outcome))
        }
    }

    @objc private func selectPort(_ sender: NSMenuItem) {
        applyPort(sender.tag)
    }

    @objc private func promptForCustomPort() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Custom SSH Port"
        alert.informativeText = "Enter a port between 1 and 65535. "
            + "High, uncommon ports get less background scanning traffic."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "22953"
        field.stringValue = configuredPort() == PortSuggestion.defaultPort
            ? "" : "\(configuredPort())"
        alert.accessoryView = field
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let port = SSHPort.parse(field.stringValue) else {
            showAlert(title: "Invalid Port",
                      message: "“\(field.stringValue)” is not a port number. Use a number from 1 to 65535.")
            return
        }
        applyPort(port)
    }

    private func applyPort(_ port: Int) {
        if port == configuredPort() {
            refreshUI()
            return
        }
        let wasOn = pollState(expecting: nil).isOn
        let outcome = runPrivileged(portCommand(for: port))
        logEvent("port \(port) exit \(outcome.status): "
                 + outcome.output.trimmingCharacters(in: .whitespacesAndNewlines))
        let after = pollState(expecting: wasOn ? true : nil)
        refreshUI(state: after)
        if isCancellation(outcome.output) { return }
        if outcome.status != 0 {
            showAlert(title: "Could Not Change the Port", message: failureMessage(outcome))
        } else if wasOn, !after.isOn {
            showAlert(title: "SSH Stopped Listening",
                      message: "The port was written but nothing is listening now. "
                        + "Choose Default (22) to restore port 22.")
        }
    }

    private func failureMessage(_ outcome: (status: Int32, output: String)) -> String {
        let detail = outcome.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty
            ? "The command failed with status \(outcome.status)."
            : detail
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func logEvent(_ message: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/SSHNap.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        guard let data = "\(stamp) \(message)\n".data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}

// Auditing aid: print the exact commands that will ask for the admin password
// and exit, so nobody has to guess what runs as root.
if CommandLine.arguments.contains("--print-scripts") {
    print(AppDelegate().scriptAudit())
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
