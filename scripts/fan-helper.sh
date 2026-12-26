#!/bin/bash
# Installs or removes the background helper that changes fan speeds. Needs root.
#   fan-helper.sh install <helper program> <user id>
#   fan-helper.sh remove
set -euo pipefail

name=local.macthingz.fanhelper
program="/Library/PrivilegedHelperTools/$name"
plist="/Library/LaunchDaemons/$name.plist"

case "${1:-}" in
install)
    helper="$2"
    user="$3"
    [[ "$user" =~ ^[0-9]+$ ]] || { echo "Not a user id: $user" >&2; exit 64; }

    # Stopping an older helper also hands the fans back to macOS.
    launchctl bootout "system/$name" 2>/dev/null || true

    install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
    install -o root -g wheel -m 755 "$helper" "$program"
    cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$name</string>
    <key>ProgramArguments</key><array><string>$program</string><string>$user</string></array>
    <key>MachServices</key><dict><key>$name</key><true/></dict>
    <!-- Restart after a crash, so the fans are always handed back. -->
    <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
</dict>
</plist>
PLIST
    chown root:wheel "$plist"
    chmod 644 "$plist"

    # The old helper can take a moment to go away.
    for _ in 1 2 3 4 5 6; do
        launchctl bootstrap system "$plist" 2>/dev/null && exit 0
        sleep 0.5
    done
    launchctl bootstrap system "$plist"
    ;;
remove)
    launchctl bootout "system/$name" 2>/dev/null || true
    rm -f "$plist" "$program"
    ;;
*)
    echo "usage: $0 install <helper program> <user id> | remove" >&2
    exit 64
    ;;
esac
