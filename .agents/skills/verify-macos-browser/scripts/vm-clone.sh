#!/bin/bash
# Example $VERIFY_VM_HOOK: every run gets a fresh copy-on-write clone of one shut-down template VM (VM-SETUP.md).
#   vm-clone.sh up   <vm>   replace <vm> with a fresh clone of $VERIFY_VM_TEMPLATE (vm-default), boot it, find its
#                           IP and write it to ~/.ssh/verify-vms.d/<vm>
#   vm-clone.sh down <vm>   stop <vm>, move its bundle and its ssh HostName to the Trash
#   vm-clone.sh mac  <vm>   print <vm>'s MAC address, derived from its name, so it is the same on every Mac
# No sudo: the DHCP lease file is world-readable, and everything else runs as the user.
set -euo pipefail

LIBRARY="$HOME/Library/Application Support/VirtualBuddy"
VBCTL=/Applications/VirtualBuddy.app/Contents/MacOS/vbctl
TEMPLATE=${VERIFY_VM_TEMPLATE:-vm-default}
SSH_HOSTS="$HOME/.ssh/verify-vms.d"
LEASES=/var/db/dhcpd_leases
TIMEOUT=${VERIFY_VM_TIMEOUT:-240}

mac_for() {
    python3 -I -c 'import hashlib, sys
d = hashlib.sha256(("verify-macos-browser/" + sys.argv[1]).encode()).digest()[:6]
print(":".join(f"{x:02X}" for x in bytes([(d[0] & 0xFC) | 0x02]) + d[1:]))' "$1"
}

# The lease file writes each byte without its leading zero (0a:27 -> a:27).
lease_ip() {
    python3 -I -c 'import sys
want = "1," + ":".join(p.lstrip("0") or "0" for p in sys.argv[1].lower().split(":"))
entry = {}
for line in open(sys.argv[2]):
    line = line.strip()
    if line == "{": entry = {}
    elif "=" in line: k, _, v = line.partition("="); entry[k] = v
    elif line == "}" and entry.get("hw_address") == want and "ip_address" in entry: print(entry["ip_address"])' \
        "$1" "$LEASES" | tail -1
}

# stopped, running, ... or none. vbctl status exits 4 for an unknown VM, which pipefail would turn into an exit.
vm_state() {
    { "$VBCTL" status "$1" --json 2>/dev/null || true; } | python3 -I -c 'import json, sys
try: print(json.load(sys.stdin)["machine"]["state"])
except Exception: print("none")'
}

down() {
    local vm=$1 state
    state=$(vm_state "$vm")
    if [[ "$state" == running || "$state" == paused || "$state" == starting ]]; then
        # A graceful stop never finished in testing, and the clone is thrown away anyway.
        "$VBCTL" stop "$vm" --force --wait --timeout 60 --quiet
    fi
    if [[ -e "$LIBRARY/$vm.vbvm" ]]; then /usr/bin/trash "$LIBRARY/$vm.vbvm"; fi
    if [[ -e "$SSH_HOSTS/$vm" ]]; then /usr/bin/trash "$SSH_HOSTS/$vm"; fi
    echo "down $vm (was $state)"
}

up() {
    local vm=$1 mac ip guest
    [[ -x "$VBCTL" ]] || { echo "no vbctl at $VBCTL"; exit 2; }
    mac=$(mac_for "$vm")
    down "$vm" > /dev/null
    if [[ "$(vm_state "$TEMPLATE")" != stopped ]]; then
        echo "template $TEMPLATE is not stopped (or vbctl is off)"; exit 2
    fi
    cp -c -R "$LIBRARY/$TEMPLATE.vbvm" "$LIBRARY/$vm.vbvm"
    plutil -replace hardware.networkDevices.0.macAddress -string "$mac" "$LIBRARY/$vm.vbvm/.vbdata/Config.plist"
    plutil -replace uuid -string "$(uuidgen)" "$LIBRARY/$vm.vbvm/.vbdata/Metadata.plist"
    SECONDS=0
    # VirtualBuddy picks up a new bundle when it reloads its library, not at once; vbctl start fails until then.
    until [[ "$(vm_state "$vm")" == stopped ]]; do
        (( SECONDS < 60 )) || { echo "$vm never appeared in the VirtualBuddy library"; exit 2; }
        sleep 0.5
    done
    "$VBCTL" start "$vm" --quiet
    # Wait for a lease the guest answers on: an old lease for this MAC may already be in the file.
    while :; do
        ip=$(lease_ip "$mac")
        if [[ -n "$ip" ]] && nc -z -G 2 "$ip" 22 2>/dev/null; then break; fi
        (( SECONDS < TIMEOUT )) || { echo "no ssh for $vm ($mac) after ${TIMEOUT}s"; exit 2; }
        sleep 1
    done
    mkdir -p "$SSH_HOSTS"
    printf 'Host %s\n  HostName %s\n' "$vm" "$ip" > "$SSH_HOSTS/$vm"
    guest=$(ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "$vm" \
        'ifconfig en0 | awk "/ether/{print \$2}"')
    if [[ "$guest" != "$(tr A-F a-f <<< "$mac")" ]]; then
        echo "MAC MISMATCH: $vm answered with $guest, expected $mac"; exit 2
    fi
    echo "up $vm: clone of $TEMPLATE, $mac, $ip, ssh after ${SECONDS}s"
}

case "${1:-}" in
    mac) mac_for "${2:?vm}" ;;
    up) up "${2:?vm}" ;;
    down) down "${2:?vm}" ;;
    *) echo "usage: vm-clone.sh up|down|mac <vm>"; exit 64 ;;
esac
