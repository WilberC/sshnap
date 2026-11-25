#!/bin/bash
# Runs the SSHNap test suites. Requires only the Xcode Command Line Tools.
set -e
cd "$(dirname "$0")/.."

OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

echo "== Logic"
# swiftc only accepts top-level statements in a file named main.swift, so the
# harness is compiled from a copy under that name in the scratch directory.
cp SSHNapTests.swift "$OUT/main.swift"
swiftc -o "$OUT/sshnap-tests" SSHNapPort.swift SSHNapState.swift "$OUT/main.swift"
"$OUT/sshnap-tests" "$OUT"

echo "== privileged scripts"
# The commands that run as root are the riskiest text in the app: compile the
# app in scratch, ask it to print them, and check each one is valid POSIX sh.
cp main.swift "$OUT/main.swift"
swiftc -o "$OUT/sshnap-audit" "$OUT/main.swift" SSHNapPort.swift SSHNapState.swift
"$OUT/sshnap-audit" --print-scripts > "$OUT/scripts.txt"
while IFS= read -r line; do
    [ -n "$line" ] || continue
    name=${line%%:*}
    body=${line#*: }
    if ! printf '%s' "$body" | /bin/sh -n; then
        echo "FAIL $name script is not valid POSIX sh"
        exit 1
    fi
    echo "syntax ok: $name"
done < "$OUT/scripts.txt"

for script in "enable" "disable" "port-default" "port-custom"; do
    if ! grep -q "^$script: " "$OUT/scripts.txt"; then
        echo "FAIL audit is missing the $script script"
        exit 1
    fi
done

echo "== launchd listener override rewrite"
# The app moves the Remote Login listener by writing an admin copy of Apple's
# sshd LaunchDaemon with a numeric SockServiceName. Verify that rewrite on a
# throwaway copy, without touching the real service.
SYSTEM_PLIST=/System/Library/LaunchDaemons/ssh.plist
if [ -f "$SYSTEM_PLIST" ]; then
    SCRATCH="$OUT/plist"
    mkdir -p "$SCRATCH"
    cp "$SYSTEM_PLIST" "$SCRATCH/com.openssh.sshd.plist"
    plutil -replace Sockets.Listeners.SockServiceName -integer 22953 "$SCRATCH/com.openssh.sshd.plist"
    plutil -replace Disabled -bool NO "$SCRATCH/com.openssh.sshd.plist"
    plutil -lint "$SCRATCH/com.openssh.sshd.plist" >/dev/null
    PORT=$(plutil -extract Sockets.Listeners.SockServiceName raw -o - "$SCRATCH/com.openssh.sshd.plist")
    if [ "$PORT" != "22953" ]; then
        echo "FAIL rewritten SockServiceName is $PORT, expected 22953"
        exit 1
    fi
    LABEL=$(plutil -extract Label raw -o - "$SCRATCH/com.openssh.sshd.plist")
    if [ "$LABEL" != "com.openssh.sshd" ]; then
        echo "FAIL rewritten label is $LABEL"
        exit 1
    fi
    if ! plutil -extract Sockets.Listeners.Bonjour json -o - "$SCRATCH/com.openssh.sshd.plist" >/dev/null; then
        echo "FAIL Bonjour advertisement was lost"
        exit 1
    fi
    echo "rewrite ok: $LABEL listens on $PORT"
else
    echo "skipped: $SYSTEM_PLIST not found"
fi

echo "All suites passed."
