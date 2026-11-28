# SSHNap: menu bar SSH toggle for macOS

Two-line goal: a native macOS menu bar app, modeled on LidNap, that turns
Remote Login (sshd) on and off with one click, can move the SSH port between
the default 22 and suggested uncommon ports, and shows everywhere that SSH
login authenticates with the Mac account password.

## Specs

User request, verbatim:

> y se puede hacer un pequeno programa como lidnap que me deje activar y
> desactivar e incluso poner el puerto y contrasena facilmente? asi activo y
> desactivo de manera sencilla cada que lo necesite?

Clarifications (same turn):
- "pensaba una contrasena especial pero si es solo la del mac esta bien"
  → S2: the app explains SSH uses the Mac account password; no separate
  credential is created or stored.
- "Pedir contraseña al togglear" → S3: every privileged action asks for the
  admin password through the standard macOS dialog (osascript with
  administrator privileges). No privileged helper is installed.
- "osea pensaba que tenga el puerto por defecto, pero por seguridad tambien
  poder poner un puerto libre o que me sugiera de un pull unos puertos poco
  comunes y asi evito un spam a el puerto por seguridad" → S4: port defaults
  to 22; the app suggests a small pool of uncommon ports (not 22, not 2222 or
  other top-scanned alternatives) and accepts a custom one; changing the
  port of the system sshd is reversible and the default is restorable in one
  click.
- L2 (user, verbatim): "genial, no olvides de un start at login option"
  → S7: menu item "Start at Login" (checkbox) registers/unregisters SSHNap
  itself as a login item via SMAppService.mainApp (macOS 13+ API). Not a
  privileged helper, not a LaunchDaemon, no admin dialog: it only schedules
  this app at session start, which is always safe. The checkmark reads the
  real registration state from the system, never a cached one. Uninstall
  notes cover removing the registration.
Feature list:
- S1: one-click enable/disable of Remote Login. The menu shows the current
  state and the menu bar icon reflects it (two glyph states, mirroring
  LidNap's cup outline/filled). Toggling works after a reboot: it flips the
  persistent system service, not just a process.
- S2: a menu item (or footer line) states that SSH login uses the Mac
  account password; no separate password is set, created or stored.
- S3: admin password is requested by macOS itself, per privileged action;
  the app stores nothing sensitive. Superseded when S9 is turned on: Touch ID
  replaces the password dialog (see L6).
- S4: port menu: "Default 22" plus a suggested pool of uncommon ports, plus
  a custom-entry item. The chosen port is applied to the system sshd
  configuration the supported way for this macOS version (verified against
  this machine's /etc/ssh/sshd_config structure before writing), and the
  app can always restore port 22.
- S5: after any action the app re-reads the real state (listening port +
  service state) and shows it; port 22 closed while a custom port listens
  counts as "on, port N".
- S6: install.sh builds with available toolchain (swiftc), puts the app in
  /Applications or ~/Applications, launches it once; uninstall instructions
  included. No LaunchAgent, no daemon, matching LidNap's zero-daemon stance
  (its fail-safe pattern exists because its feature must be revoked; here
  doing nothing is always the safe state).

- S8 (L6): when SSH is on, the status line also shows this Mac's local IPv4
  ("ON — 192.168.1.140, port 22"); en0 first, loopback and 169.254.x.x
  never; without a network it stays "ON — port 22". OFF never shows an IP.
- S9 (L6, user choice "Touch ID para todo"): menu checkbox "Use Touch ID".
  Turning it on (one admin password dialog) installs a root-owned helper
  /Library/PrivilegedHelperTools/com.wilberc.sshnap.ctl with verbs
  enable|disable|port N (port re-validated 1-65535 in the helper) and
  /etc/sudoers.d/sshnap allowing only that helper (visudo-checked). Enable and port actions then ask for Touch ID (LocalAuthentication)
  and runs the helper via sudo -n; disable skips Touch ID (L8). A helper that differs from this build is
  ignored (password dialog fallback, "update needed"). Unchecking removes
  both files.

## Tasks

- T1 S1 S3 — repo scaffold note: sources/build/install structure modeled on
  LidNap's single-sitting codebase; the worker reads
  ~/Projects/Personal/lidnap for the mold (menu bar lifecycle, no Dock icon,
  build.sh, install.sh, Info.plist).
- T2 S1 S3 — toggle implementation and state polling; S4 — port apply via
  the verified mechanism + suggestion pool; S5 — status display; S2 — the
  password note. Unit-testable parts (pool generation, config parse/emit,
  state parsing) get tests runnable with swift test or a small harness.
- T3 S6 — install.sh and manual test pass: on this machine, one enable and
  one disable cycle (the human types the admin dialog), verified by port
  check (nc) and menu state.
- T4 S7 — Start at Login item (see L2): SMAppService.mainApp registration
  behind a checked item; state re-read on menu open; uninstall notes.

## Log

- L1 (user, verbatim): "y se puede hacer un pequeno programa como lidnap que
  me deje activar y desactivar e incluso poner el puerto y contrasena
  facilmente? asi activo y desactivo de manera sencilla cada que lo necesite?"
- L1 clarifications, verbatim: "pensaba una contrasena especial pero si es
  solo la del mac esta bien"; "Pedir contraseña al togglear"; "osea pensaba
  que tenga el puerto por defecto, pero por seguridad tambien poder poner un
  puerto libre o que me sugiera de un pull unos puertos poco comunes y asi
  evito un spam a el puerto por seguridad"
- L1 evidence: this Mac: macOS 27.2.1, Swift 6.4.2; Remote Login currently
  off (port 22 closed); LidNap exists at ~/Projects/Personal/lidnap as the
  requested mold (Swift menu bar app, no daemon, admin dialogs per action).
- L2 (user, verbatim): "genial, no olvides de un start at login option"
  (see S7/T4 above).
- L3 evidence: worker mwwc7fts timed out on a codesign/bash stall AFTER
  committing its delivery (bddb78e: sources, build, tests, install, all
  green on re-run); S7 was completed inline (SMAppService.mainApp checkbox,
  state always read from the system) and re-built green.
- L4 (user, verbatim): "lo probe y esta genial, commit y push a main de
  todo" — the owner ran the live cycle: app launched, toggle and
  interactions work as expected. App verified running (2 matching
  processes); SSH currently OFF (port 22 closed) — state read live by the
  app on its next menu open.
- L5 (user, verbatim): "Crea un icono bueno como el simbolo de ssh de toda la
  vida que sea facil de identificar y estilo osx y aprovechemos para ponerle
  uno al de lidnap tambien para que quede mejor. [...] me aparece este error
  y pues cuando se prende el sshnap tambien debe aparecer el icono relleno"
  — fixed /usr/bin/systemsetup -> /usr/sbin (exit 127) + launchctl
  enable/disable; app icon ">_"; verified by gentle-ai-verify.
- L6 (user, verbatim): "ya probe el prendido y apagado y esta bien, pero
  cuando se prende a parte de decir ON que diga tambien el IP local para que
  sea mas sencillo. Que pasa si esta prendido y se cierra? Sigue prendido? Y
  es obligatorio poner el password para apagarlo? Para comodidad se puede
  validar con la huella digital de la mac?" — choice: "Touch ID para todo
  (recomendado)". -> S8, S9.
- L7 evidence: gentle-ai-verify (mx0xj1j8-2-kdc8): S8 met; S9 blocker —
  root install read helper/sudoers from a user-owned staging dir during the
  password dialog (swap => persistent NOPASSWD root). Fixed: payloads are
  embedded in the root command, written to root-owned .new files, chowned,
  visudo-checked, then moved; tests/run.sh pins no staging path and checks
  the installed bytes/modes rootless. Residual (accepted by design, moderate):
  any process running as the user can call the helper via sudo -n without
  Touch ID; impact limited to SSH on/off/port.
- L8 (user, verbatim): "porque necesitamos poner la huella para desactivar o
  apagar?" — choice: "Apagar sin huella, encender con huella (recomendado)".
  With the helper installed, Disable SSH runs without Touch ID; enable and
  port still require it. Without the helper, macOS still asks the admin
  password for every action (root is needed).
