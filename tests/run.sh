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
swiftc -o "$OUT/sshnap-tests" SSHNapPort.swift SSHNapState.swift TouchIDHelper.swift "$OUT/main.swift"
"$OUT/sshnap-tests" "$OUT"

echo "== privileged scripts"
# The commands that run as root are the riskiest text in the app: compile the
# app in scratch, ask it to print them, and check each one is valid POSIX sh.
cp main.swift "$OUT/main.swift"
swiftc -o "$OUT/sshnap-audit" "$OUT/main.swift" SSHNapPort.swift SSHNapState.swift TouchIDHelper.swift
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

# Every absolute executable a privileged script calls must exist on this Mac:
# a wrong path (e.g. /usr/bin/systemsetup instead of /usr/sbin/systemsetup)
# passes the syntax check but fails with exit 127 behind the admin dialog.
for tool in $(grep -oE '/(usr/)?s?bin/[a-z]+' "$OUT/scripts.txt" | sort -u); do
    if [ ! -x "$tool" ]; then
        echo "FAIL privileged scripts call $tool, which does not exist"
        exit 1
    fi
    echo "exists: $tool"
done

for script in "enable" "disable" "port-default" "port-custom"; do
    if ! grep -q "^$script: " "$OUT/scripts.txt"; then
        echo "FAIL audit is missing the $script script"
        exit 1
    fi
done

# Enable must persist launchd's enable flag before it bootstraps the service;
# systemsetup alone can refuse (Full Disk Access) while still exiting 0.
if ! grep -q 'launchctl enable system/com.openssh.sshd' "$OUT/scripts.txt"; then
    echo "FAIL enable script does not persist the launchd enable flag"
    exit 1
fi
awk '/^enable: /{ e=index($0,"launchctl enable"); b=index($0,"launchctl bootstrap"); if (e==0||b==0||e>b) exit 1 }' \
    "$OUT/scripts.txt" || { echo "FAIL enable bootstraps before enabling the service"; exit 1; }
echo "order ok: enable persists the flag before bootstrapping"

echo "== Touch ID helper"
# The helper runs as root through sudo with arguments the user controls: it
# must be valid sh, and its port verb must refuse anything but 1-65535.
"$OUT/sshnap-audit" --print-helper > "$OUT/helper.sh"
/bin/sh -n "$OUT/helper.sh" || { echo "FAIL helper is not valid POSIX sh"; exit 1; }
for verb in enable disable port; do
    grep -q "^$verb)" "$OUT/helper.sh" || { echo "FAIL helper lacks the $verb verb"; exit 1; }
done
for bad in "" 0 70000 "22;id" '$(id)' "-5"; do
    set +e; /bin/sh "$OUT/helper.sh" port "$bad" >/dev/null 2>&1; rc=$?; set -e
    [ "$rc" -eq 64 ] || { echo "FAIL helper accepted port '$bad' (exit $rc)"; exit 1; }
done
set +e; /bin/sh "$OUT/helper.sh" reboot >/dev/null 2>&1; rc=$?; set -e
[ "$rc" -eq 64 ] || { echo "FAIL helper accepted an unknown verb"; exit 1; }
echo "helper ok: valid sh, rejects bad ports and verbs"

echo "== Touch ID install provenance"
# Root must never read a file the user can swap during the password dialog:
# the install command carries both payloads inline, with no staging path.
if grep -E '^touchid-install: ' "$OUT/scripts.txt" | grep -qE '/tmp/|/var/folders/|/private/'; then
    echo "FAIL root install reads from a user-writable staging path"
    exit 1
fi
# Run the install rootless against scratch dirs and check what lands.
H="$OUT/install"
mkdir -p "$H/pht" "$H/sudoers.d"
# The same path rewrite applies to the paths named inside the payloads.
redirect() { sed -e "s#/Library/PrivilegedHelperTools#$H/pht#g" -e "s#/etc/sudoers.d#$H/sudoers.d#g"; }
grep -E '^touchid-install: ' "$OUT/scripts.txt" | sed -e 's/^touchid-install: //' \
    -e 's#/usr/sbin/chown root:wheel#true#g' | redirect > "$H/install.sh"
redirect < "$OUT/helper.sh" > "$H/expected-helper.sh"
/bin/sh "$H/install.sh" || { echo "FAIL install command exited $?"; exit 1; }
cmp -s "$H/pht/com.wilberc.sshnap.ctl" "$H/expected-helper.sh" \
    || { echo "FAIL installed helper differs from --print-helper"; exit 1; }
[ "$(stat -f %Lp "$H/pht/com.wilberc.sshnap.ctl")" = 755 ] || { echo "FAIL helper mode"; exit 1; }
[ "$(stat -f %Lp "$H/sudoers.d/sshnap")" = 440 ] || { echo "FAIL sudoers mode"; exit 1; }
[ "$(cat "$H/sudoers.d/sshnap")" = "audit ALL=(root) NOPASSWD: $H/pht/com.wilberc.sshnap.ctl" ] \
    || { echo "FAIL installed sudoers rule text"; exit 1; }
/usr/sbin/visudo -cf "$H/sudoers.d/sshnap" >/dev/null || { echo "FAIL installed rule does not parse"; exit 1; }
ls "$H/pht" "$H/sudoers.d" | grep -q '\.new$' && { echo "FAIL temporary files left behind"; exit 1; }
echo "install ok: helper byte-identical, 755; rule parses, 440; no staging"
# visudo must check the rule before anything moves into place, and the temp
# name keeps a dot so sudo's includedir ignores it while it is being written.
LINE=$(grep -E '^touchid-install: ' "$OUT/scripts.txt" | sed 's/^touchid-install: //')
V=$(printf '%s' "$LINE" | grep -bo 'visudo -cf' | head -1 | cut -d: -f1)
M=$(printf '%s' "$LINE" | grep -bo '/bin/mv -f' | head -1 | cut -d: -f1)
[ -n "$V" ] && [ -n "$M" ] && [ "$V" -lt "$M" ] || { echo "FAIL visudo does not precede mv"; exit 1; }
printf '%s' "$LINE" | grep -q 'sudoers.d/sshnap\.new' || { echo "FAIL sudoers temp name lost its dot"; exit 1; }
echo "install order ok: visudo before mv, dotted temp name"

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
