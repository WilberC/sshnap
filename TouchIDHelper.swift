import Foundation

/// Touch ID mode: a root-owned helper script with a fixed set of verbs, plus a
/// sudoers rule that lets this user run exactly that helper without a
/// password. The app asks for Touch ID (LocalAuthentication) before enabling or
/// changing the port (disabling needs nothing), replacing the admin password dialog. Without the helper
/// the app falls back to the administrator password dialog.
enum TouchIDHelper {
    static let path = "/Library/PrivilegedHelperTools/com.wilberc.sshnap.ctl"
    static let sudoersPath = "/etc/sudoers.d/sshnap"
}

/// The sudoers line for the helper, or nil when the user name could smuggle
/// sudoers syntax (only portable POSIX user-name characters are accepted).
func sudoersRule(user: String, helper: String) -> String? {
    let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    guard !user.isEmpty, !user.hasPrefix("-"), user.allSatisfy({ allowed.contains($0) }) else { return nil }
    return "\(user) ALL=(root) NOPASSWD: \(helper)\n"
}

/// The helper script body. Every verb is one of the app's own privileged
/// commands; the only argument it accepts is a port, re-validated here because
/// sudo lets the user pass any arguments to the helper.
func helperScript(enable: String, disable: String, portDefault: String, portCustom: String) -> String {
    """
    #!/bin/sh
    # Installed by SSHNap ("Use Touch ID"). Runs as root via sudo; remove with
    # SSHNap > Use Touch ID (uncheck), or delete this file and \(TouchIDHelper.sudoersPath).
    PATH=/usr/bin:/bin:/usr/sbin:/sbin
    export PATH
    case "${1:-}" in
    enable) \(enable) ;;
    disable) \(disable) ;;
    port)
        port="${2:-}"
        case "$port" in ''|0*|*[!0-9]*) echo "invalid port" >&2; exit 64 ;; esac
        [ "${#port}" -le 5 ] && [ "$port" -le 65535 ] || { echo "invalid port" >&2; exit 64; }
        if [ "$port" -eq 22 ]; then \(portDefault)
        else \(portCustom)
        fi ;;
    *) echo "usage: $0 enable|disable|port N" >&2; exit 64 ;;
    esac

    """
}

/// Whether an action needs Touch ID before the helper runs. Disabling SSH is
/// the safe direction (it only closes access), so it runs with one click.
func requiresTouchID(verb: String) -> Bool {
    verb != "disable"
}
