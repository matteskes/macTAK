#!/usr/bin/env bash
# The clean-VM launch check (`make clean-vm-launch`; #386 PR g, #152, #388):
# the app bundle on a macOS VM that has never built macTAK, has no JDK and no
# Homebrew, started from a snapshot so every run begins the same way.
#
#   1. preflight: the bundle stages a basemap, the pinned JDK 21 tarball is
#      here and matches its sha256, OpenTAKServer is ready
#      (dev/g3/exit/servers.sh preflight)
#   2. the VM is reverted to its clean snapshot and started; the check fails
#      if a JDK 21 is found there or macTAK is already installed, and makes
#      /opt/homebrew unreadable if the snapshot has one
#   3. the bundle is copied to ~/Applications and its signature verified
#   4. without a JDK (#388): the window shows the "macTAK needs Java 21"
#      panel and the app logs why the map didn't start
#   5. the pinned Temurin JDK 21 is installed in ~/Library/Java (a user
#      install, as the docs describe) and java_home finds it
#   6. with the JDK, under DYLD_PRINT_LIBRARIES: the engine attaches the
#      bundled basemap and elevation, the map area of the screen is imagery
#      (not black, not one colour), and every image dyld loaded came from
#      Contents/Frameworks, the app's binary, the JDK, /usr/lib or /System
#   7. --check-comms-runtime and --check-symbols pass in the VM
#   8. commo: the VM's copy enrols with OpenTAKServer and meets a copy on
#      this Mac through it (G3 exit scripts, mesh off). OpenTAKServer
#      publishes on 127.0.0.1 only, so a relay container
#      (dev/clean-vm/relay-nginx.conf) publishes its three ports on this
#      Mac's address on the VM's network, and nowhere else. If macOS asks
#      whether macTAK may find devices on local networks, the check allows it.
#   9. tidy-up: both copies quit, this Mac's copy removes what it enrolled,
#      the relay is removed, and the VM is reverted to its snapshot (the VM's
#      copy's Keychain items go with it). MACTAK_CLEAN_VM_KEEP=1 leaves the
#      VM running as the run left it.
#
# PASS or FAIL, with the log in dev/clean-vm/build/clean-vm.txt and the
# screenshots, logs and reports in dev/clean-vm/build/run/.
#
# Needs: VMPal, with agent control on for the VM; MACTAK_CLEAN_VM, the VM's
# id or name (MACTAK_CLEAN_VM_SNAPSHOT names its snapshot); the bundle,
# build/MacTAK.app (make app) or MACTAK_CLEAN_VM_APP; OpenTAKServer from
# dev/g3/exit/servers.sh up and the exit password in the login Keychain, as
# for make g3-exit. MACTAK_CLEAN_VM_HOST_IP is this Mac's address on the
# VM's network (VMPal's shared network: 192.168.128.1).

set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"
bundle="${MACTAK_CLEAN_VM_APP:-$repo/build/MacTAK.app}"
app="$bundle/Contents/MacOS/MacTAK"
work="$repo/dev/clean-vm/build/run"
log="$repo/dev/clean-vm/build/clean-vm.txt"
cache="$repo/dev/clean-vm/build/cache"
vmpal="${MACTAK_VMPAL:-/Applications/VMPal.app/Contents/Helpers/VMPalMachine.app/Contents/MacOS/VMPalMachine}"
vm="${MACTAK_CLEAN_VM:-}"
snapshot="${MACTAK_CLEAN_VM_SNAPSHOT:-clean 27.2.1 (before macTAK, no JDK)}"
host_ip="${MACTAK_CLEAN_VM_HOST_IP:-192.168.128.1}"
export DOCKER_HOST="${MACTAK_EXIT_DOCKER_HOST:-unix://$HOME/.vmpal/docker.sock}"

# The JDK the check installs: Temurin 21 for arm64, pinned by its sha256.
readonly jdk_release=jdk-21.0.13.1+2
readonly jdk_file=OpenJDK21U-jdk_aarch64_mac_hotspot_21.0.13.1_2.tar.gz
readonly jdk_sha256=48067f2b7c958ed104a9d8a5749be7d25220b0a356b4d2d1bcfaab3e16ad0b14

readonly suite_vm=mactak-cleanvm-a suite_mac=mactak-cleanvm-b
readonly ots_container=mactak-exit-ots ots_network=mactak-exit-ots_default
readonly relay=mactak-cleanvm-relay
readonly in_vm=mactak-check            # the check's folder in the VM's home
readonly panel_timeout=45000           # ms, for the Java 21 panel
readonly map_timeout=90                # s, for the engine to attach its data
readonly settle=8                      # s after that, for the imagery to load
readonly report_timeout=120            # s, both commo reports
readonly quit_timeout=30               # s

say() { printf '[clean-vm] %s\n' "$*" | tee -a "$log"; }
fail() { printf '[clean-vm] FAIL: %s\n' "$*" | tee -a "$log" >&2; exit 1; }

vm_sh() { "$vmpal" --cli exec "$vm" --timeout 10m -- /bin/sh -c "$1"; }
ui() { "$vmpal" --cli ui "$vm" "$@"; }
# VMPal Tools can reconnect once after the VM's first sign-in from the
# snapshot: ready means three answers in a row, 5 s apart.
vm_ready() {
    local answers=0 tries=0
    while ((answers < 3)); do
        ((tries++ < 60)) || return 1
        if "$vmpal" --cli exec "$vm" --timeout 30s -- /usr/bin/true >/dev/null 2>&1; then
            answers=$((answers + 1))
        else
            answers=0
            "$vmpal" --cli wait "$vm" --timeout 2m >/dev/null 2>&1 || true
        fi
        sleep 5
    done
}
# Copies into or out of the VM, once more if VMPal Tools dropped it.
vm_cp() {
    "$vmpal" --cli cp "$@" >/dev/null && return 0
    vm_ready && "$vmpal" --cli cp "$@" >/dev/null
}

mac_pid=""         # this Mac's copy, while it runs
mac_enrolled=0     # this Mac's copy ran its run script
stop_mac_copy() {
    [[ -n $mac_pid ]] || return 0
    kill -TERM "$mac_pid" 2>/dev/null || true
    local waited=0
    while kill -0 "$mac_pid" 2>/dev/null && ((waited < quit_timeout)); do sleep 1; waited=$((waited + 1)); done
    kill -KILL "$mac_pid" 2>/dev/null || true
    mac_pid=""
}
# This Mac's copy, its script, and (for a run) the password in its
# environment only. Waits for a cleanup to quit.
run_mac_copy() {
    local script=$1 password=${2:-}
    MACTAK_EXIT_PASSWORD="$password" "$app" --settings-suite "$suite_mac" --exit-script "$script" \
        > "$work/mac-$(basename "$script" .json).log" 2>&1 &
    mac_pid=$!
}
cleanup_mac_copy() {
    rm -f "$work/cleanup-report-mac.json"
    run_mac_copy "$work/cleanup-mac.json"
    local waited=0
    while kill -0 "$mac_pid" 2>/dev/null && ((waited < quit_timeout)); do sleep 1; waited=$((waited + 1)); done
    kill -0 "$mac_pid" 2>/dev/null && fail "this Mac's cleanup didn't quit in ${quit_timeout} s"
    mac_pid=""
    [[ -f $work/cleanup-report-mac.json ]] || fail "this Mac's cleanup wrote no report"
}
vm_reverted=0
revert_vm() {
    "$vmpal" --cli stop "$vm" --timeout 2m >/dev/null 2>&1 || "$vmpal" --cli stop "$vm" --force >/dev/null 2>&1 || true
    "$vmpal" --cli revert "$vm" "$snapshot" >/dev/null
}
# However the run ends: this Mac's copy stops (and a failed run removes
# what it enrolled), the relay goes, the VM's logs are kept, and the VM is
# reverted unless MACTAK_CLEAN_VM_KEEP=1.
tidy() {
    local status=$?
    stop_mac_copy
    if ((status != 0 && mac_enrolled)); then (cleanup_mac_copy) >/dev/null 2>&1 || true; fi
    docker rm -f "$relay" >/dev/null 2>&1 || true
    if ((vm_reverted)); then
        vm_cp "$vm:$in_vm/logs" "$work/vm-logs" 2>/dev/null || true
        if [[ ${MACTAK_CLEAN_VM_KEEP:-0} == 1 ]]; then
            say "the VM is left running (MACTAK_CLEAN_VM_KEEP=1)"
        else
            revert_vm || true
        fi
    fi
    if ((status == 0)); then say "PASS"; fi
}
trap tidy EXIT

# Waits up to $2 seconds for the VM's file $1 to hold the text $3.
vm_wait_for() {
    local file=$1 timeout=$2 text=$3 waited=0
    until vm_sh "grep -qF -- '$text' $file 2>/dev/null"; do
        ((waited < timeout)) || return 1
        sleep 1
        waited=$((waited + 1))
    done
}

# If macOS asks whether macTAK may find devices on local networks, allows
# it: the Allow button under that prompt's title, never another prompt's.
allow_local_network() {
    local title
    title=$(ui observe --find 'to find' --json 2>/dev/null | python3 -I -c '
import json, sys
for m in json.load(sys.stdin).get("matches", []):
    if "macTAK" in m["text"]:
        print(m["x"], m["y"])
        break') || return 0
    [[ -n $title ]] || return 0
    local x=${title% *} y=${title#* }
    ui click --text Allow --near "$((x + 10)),$((y + 112))" --observe none >/dev/null
    say "allowed macTAK to find devices on local networks"
}

# 1. preflight
mkdir -p "$(dirname "$log")" "$cache"
: > "$log"
say "clean-VM launch check, $(date -u +%Y-%m-%dT%H:%M:%SZ), at $(git -C "$repo" rev-parse --abbrev-ref HEAD) $(git -C "$repo" rev-parse --short HEAD)"
[[ -n $vm ]] || fail "MACTAK_CLEAN_VM names no VM (its id or name in VMPal)"
[[ -x $vmpal ]] || fail "no VMPal at $vmpal"
[[ -x $app ]] || fail "no app bundle at $bundle: run make app"
python3 -I - "$bundle/Contents/Resources/engine/launch.json" <<'PY' || fail "the bundle stages no basemap (app/bundle.sh --basemap): the map would be black"
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if d.get("basemaps") and d.get("elevations") else 1)
PY
if [[ ! -f $cache/$jdk_file ]]; then
    say "downloading $jdk_file ($jdk_release, adoptium/temurin21-binaries)"
    gh release download "$jdk_release" --repo adoptium/temurin21-binaries --pattern "$jdk_file" --dir "$cache"
fi
echo "$jdk_sha256  $cache/$jdk_file" | shasum -a 256 -c - >/dev/null || fail "$jdk_file doesn't match its pinned sha256"
bash "$repo/dev/g3/exit/servers.sh" preflight | tee -a "$log"
password=$(security find-generic-password -s mactak-exit -a exit -w)
rm -rf "${work:?}"
mkdir -p "$work"

# 2. the VM, from its snapshot
say "reverting $vm to \"$snapshot\""
vm_reverted=1
revert_vm || fail "couldn't revert the VM to \"$snapshot\""
"$vmpal" --cli start "$vm" --wait --timeout 10m >/dev/null || fail "the VM didn't start"
vm_ready || fail "VMPal Tools in the VM don't answer"
# VMPal's network for the VM, and this Mac's address on it, exist while it runs.
addresses=$(ifconfig)
grep -qF "inet $host_ip " <<< "$addresses" || fail "this Mac has no address $host_ip (MACTAK_CLEAN_VM_HOST_IP)"
system=$(vm_sh 'sw_vers -productVersion; uname -m' | paste -sd ' ' -)
vm_sh '/usr/libexec/java_home -F -v 21 -a arm64 >/dev/null 2>&1' && fail "the VM already has a JDK 21"
vm_sh 'test -e ~/Applications/MacTAK.app || test -e /Applications/MacTAK.app' && fail "the VM already has macTAK"
homebrew=$(vm_sh 'if test -d /opt/homebrew; then chmod 000 /opt/homebrew && echo "made unreadable"; else echo "none"; fi')
vm_sh "mkdir -p ~/Applications ~/$in_vm/logs"
say "VM: macOS $system, no JDK 21, no macTAK; /opt/homebrew: $homebrew"

# 3. the bundle
COPYFILE_DISABLE=1 tar -cf "$work/MacTAK.tar" -C "$(dirname "$bundle")" "$(basename "$bundle")"
vm_cp "$work/MacTAK.tar" "$vm:$in_vm/MacTAK.tar"
vm_sh "tar -xf ~/$in_vm/MacTAK.tar -C ~/Applications && test -d ~/Applications/MacTAK.app" \
    || vm_sh "mv ~/Applications/$(basename "$bundle") ~/Applications/MacTAK.app"
vm_sh 'codesign --verify --deep --strict ~/Applications/MacTAK.app' || fail "the bundle's signature doesn't verify in the VM"
say "bundle copied to ~/Applications/MacTAK.app, signature verified"

# 4. without a JDK
vm_sh "open -n --stdout ~/$in_vm/logs/no-jdk.out --stderr ~/$in_vm/logs/no-jdk.err ~/Applications/MacTAK.app"
if ! ui wait --text 'macTAK needs Java 21' --timeout "$panel_timeout" >/dev/null; then
    ui screenshot -o "$work/no-jdk.jpg" >/dev/null || true
    fail "no \"macTAK needs Java 21\" panel on screen without a JDK (see $work/no-jdk.jpg)"
fi
ui screenshot -o "$work/no-jdk.jpg" >/dev/null
vm_sh "grep -F 'no arm64 JDK 21 found' ~/$in_vm/logs/no-jdk.err" | tee -a "$log" \
    || fail "the app didn't log why the map didn't start"
vm_sh 'pkill -x MacTAK; sleep 2'
say "without a JDK: the Java 21 panel is on screen and the reason is logged"

# 5. the JDK
vm_cp "$cache/$jdk_file" "$vm:$in_vm/$jdk_file"
vm_sh "cd ~/$in_vm && echo '$jdk_sha256  $jdk_file' | shasum -a 256 -c - >/dev/null \
    && mkdir -p ~/Library/Java/JavaVirtualMachines && tar -xzf $jdk_file -C ~/Library/Java/JavaVirtualMachines" \
    || fail "couldn't install the JDK in the VM"
jdk_home=$(vm_sh '/usr/libexec/java_home -F -v 21 -a arm64') || fail "java_home doesn't find the installed JDK"
[[ $jdk_home == *"/$jdk_release/"* ]] || fail "java_home found $jdk_home, not $jdk_release"
say "JDK: $jdk_home"

# 6. with the JDK
vm_sh "open -n --env DYLD_PRINT_LIBRARIES=1 --stdout ~/$in_vm/logs/jdk.out --stderr ~/$in_vm/logs/jdk.err ~/Applications/MacTAK.app"
vm_wait_for "\$HOME/$in_vm/logs/jdk.out" "$map_timeout" 'window-app: camera' \
    || fail "the engine didn't start the map in ${map_timeout} s (see $work/vm-logs)"
vm_sh "grep -E 'window-app: (basemap|elevation) ' ~/$in_vm/logs/jdk.out" | tee -a "$log"
[[ $(vm_sh "grep -cE 'window-app: (basemap .* cov |elevation .* attached)' ~/$in_vm/logs/jdk.out") == 2 ]] \
    || fail "the engine didn't attach the bundled basemap and elevation"
sleep "$settle"
allow_local_network
ui screenshot --png -o "$work/map.png" >/dev/null
sips -s format bmp "$work/map.png" --out "$work/map.bmp" >/dev/null
python3 -I - "$work/map.bmp" <<'PY' | tee -a "$log" || fail "the map area isn't imagery (see $work/map.png)"
import struct, sys
# The map's middle (away from the sidebar, the toolbar and the status
# box), sampled every 4 px: imagery has many colours and little black; an
# engine that drew nothing is black, and a window with no map is one or two
# colours.
data = open(sys.argv[1], "rb").read()
offset, = struct.unpack_from("<I", data, 10)
width, height, _, bpp = struct.unpack_from("<iiHH", data, 18)
assert bpp in (24, 32), bpp
step = bpp // 8
stride = (width * step + 3) & ~3
def pixel(x, y):
    row = height - 1 - y if height > 0 else y
    i = offset + row * stride + x * step
    return data[i + 2], data[i + 1], data[i]
sx, sy = width / 1280, abs(height) / 800
samples = [pixel(int(x * sx), int(y * sy)) for y in range(140, 600, 4) for x in range(320, 1100, 4)]
black = sum(1 for p in samples if max(p) < 24) / len(samples)
colours = len({(r >> 3, g >> 3, b >> 3) for r, g, b in samples})
ok = black < 0.2 and colours >= 500
print(f"[clean-vm] map area: {len(samples)} samples, {black:.1%} black, {colours} colours: {'imagery' if ok else 'NOT imagery'}")
sys.exit(0 if ok else 1)
PY
vm_cp "$vm:$in_vm/logs/jdk.err" "$work/dyld.txt"
# shellcheck disable=SC2016 # the VM's $HOME, expanded in the VM
vm_home=$(vm_sh 'echo $HOME')
python3 -I - "$work/dyld.txt" "$vm_home/Applications/MacTAK.app" "$jdk_home" <<'PY' | tee -a "$log" || fail "dyld loaded an image from outside the app, the JDK and the system"
import re, sys
log, app, jdk = sys.argv[1:4]
images = set()
for line in open(log, errors="replace"):
    m = re.match(r"^dyld\[\d+\]: (?:<[0-9A-F-]+> )?(/.*)$", line.rstrip("\n"))
    if m:
        images.add(m.group(1))
frameworks = {p for p in images if p.startswith(f"{app}/Contents/Frameworks/")}
binary = {p for p in images if p == f"{app}/Contents/MacOS/MacTAK"}
from_jdk = {p for p in images if p.startswith(jdk.rstrip("/") + "/")}
system = {p for p in images if p.startswith(("/usr/lib/", "/System/"))}
other = sorted(images - frameworks - binary - from_jdk - system)
print(f"[clean-vm] dyld: {len(images)} images: {len(frameworks)} from Contents/Frameworks, "
      f"{len(binary)} the app's binary, {len(from_jdk)} from the JDK, {len(system)} from /usr/lib or /System, "
      f"{len(other)} from anywhere else")
for p in other:
    print(f"[clean-vm]   outside: {p}")
sys.exit(0 if images and frameworks and binary and not other else 1)
PY
vm_sh 'pkill -x MacTAK; sleep 2'
say "with the JDK: the bundled imagery is on screen, every library is the app's own or the system's"

# 7. the runtime checks
for check in --check-comms-runtime --check-symbols; do
    vm_sh "\$HOME/Applications/MacTAK.app/Contents/MacOS/MacTAK $check > ~/$in_vm/logs/$check.txt 2>&1" \
        || fail "MacTAK $check failed in the VM (see $work/vm-logs/$check.txt)"
done
say "--check-comms-runtime and --check-symbols pass in the VM"

# 8. commo, through OpenTAKServer
docker create --name "$relay" --network "$ots_network" \
    -p "$host_ip:8089:8089" -p "$host_ip:8443:8443" -p "$host_ip:8446:8446" \
    "$(docker inspect -f '{{.Config.Image}}' mactak-exit-ots-nginx)" >/dev/null
docker cp -q "$repo/dev/clean-vm/relay-nginx.conf" "$relay:/etc/nginx/nginx.conf"
docker start "$relay" >/dev/null
docker cp -q "$ots_container:/app/ots/ca/truststore-root.p12" "$work/ca.p12"
ca_password=$(docker exec "$ots_container" sh -c 'sed -n "s/^OTS_CA_PASSWORD: *//p" /app/ots/config.yml')
[[ -n $ca_password ]] || fail "OpenTAKServer's config names no CA password"
mkdir -p "$work/vm"
python3 -I - "$work" "$vm_home/$in_vm" "$host_ip" "$ca_password" <<'PY'
import json, sys
work, vm_dir, host_ip, ca_password = sys.argv[1:5]
# The places and points are inside the bundled basemap (San Francisco).
copies = {
    "vm": dict(dir=vm_dir, host=host_ip, user="exit_a", callsign="EXIT-A", peer="EXIT-B",
               place=(37.77, -122.46), point=(37.772, -122.458), colour="R"),
    "mac": dict(dir=work, host="127.0.0.1", user="exit_b", callsign="EXIT-B", peer="EXIT-A",
                place=(37.775, -122.455), point=(37.774, -122.452), colour="B"),
}
for me, c in copies.items():
    for kind in ("run", "cleanup"):
        script = {
            "server": {"description": "exit", "host": c["host"], "port": 8089, "enrollmentPort": 8446,
                       "truststore": f"{c['dir']}/ca.p12", "truststorePassword": ca_password, "user": c["user"],
                       "passwordVariable": "MACTAK_EXIT_PASSWORD"},
            "callsign": c["callsign"], "place": {"lat": c["place"][0], "lon": c["place"][1]}, "reportEvery": 3,
            "peer": c["peer"], "point": {"lat": c["point"][0], "lon": c["point"][1]}, "pointColor": c["colour"],
            "allChatRooms": f"all from {c['callsign']}", "direct": f"direct from {c['callsign']}",
            "timeout": 90, "report": f"{c['dir']}/{kind}-report-{me}.json", "cleanupOnly": kind == "cleanup"}
        out = f"{work}/vm/{kind}-vm.json" if me == "vm" else f"{work}/{kind}-mac.json"
        json.dump(script, open(out, "w"), indent=1)
PY
cp "$work/ca.p12" "$work/vm/ca.p12"
vm_cp "$work/vm/." "$vm:$in_vm"
# A clean start on this Mac: its copy's earlier exit server and
# certificates, settings, chats and map items are removed.
cleanup_mac_copy
support="$HOME/Library/Application Support/macTAK"
defaults delete "$suite_mac" >/dev/null 2>&1 || true
rm -f "$support/chat-$suite_mac.sqlite"{,-shm,-wal} "$support/statesaver-$suite_mac.sqlite"{,-shm,-wal}
MACTAK_EXIT_PASSWORD="$password" "$vmpal" --cli exec "$vm" --env MACTAK_EXIT_PASSWORD -- /bin/sh -c \
    "open -n --env MACTAK_EXIT_PASSWORD=\"\$MACTAK_EXIT_PASSWORD\" --stdout ~/$in_vm/logs/run-vm.log \
     --stderr ~/$in_vm/logs/run-vm.log ~/Applications/MacTAK.app --args --settings-suite $suite_vm \
     --exit-script ~/$in_vm/run-vm.json"
mac_enrolled=1
run_mac_copy "$work/run-mac.json" "$password"
unset password
waited=0
until [[ -f $work/run-report-mac.json ]] && vm_sh "test -f ~/$in_vm/run-report-vm.json"; do
    ((waited < report_timeout)) || fail "no reports after ${report_timeout} s"
    kill -0 "$mac_pid" 2>/dev/null || fail "this Mac's copy quit (see $work/mac-run-mac.log)"
    ((waited % 3)) || allow_local_network
    sleep 1
    waited=$((waited + 1))
done
say "both copies reported after ~${waited} s"
vm_cp "$vm:$in_vm/run-report-vm.json" "$work/run-report-vm.json"
python3 -I - "$work" <<'PY' | tee -a "$log" || fail "the commo reports"
import json, sys
work = sys.argv[1]
r = {me: json.load(open(f"{work}/run-report-{me}.json")) for me in ("vm", "mac")}
dropped = {"vm": (37.772, -122.458, "R 1"), "mac": (37.774, -122.452, "B 1")}
problems = []
for me, peer in (("vm", "mac"), ("mac", "vm")):
    mine, theirs = r[me], r[peer]
    def need(ok, what):
        if not ok: problems.append(f"{me}'s copy: {what}")
    need(mine["passed"], f"didn't pass: {mine.get('failure')}")
    p = mine.get("peer") or {}
    need(p.get("uid") == theirs["uid"], "the peer isn't the other copy")
    need(p.get("viaServer") is True and p.get("viaMesh") is False, f"heard the peer through {p}")
    m = mine.get("peerMarker") or {}
    lat, lon, label = dropped[peer]
    need(m.get("author") == theirs["uid"], "the point isn't the other copy's")
    need(abs(m.get("lat", 0) - lat) < 1e-6 and abs(m.get("lon", 0) - lon) < 1e-6, f"the point is at {m}")
    need(m.get("label") == label, f"the point is named {m.get('label')}, not {label}")
    texts = sorted(c["text"] for c in mine.get("chats", []))
    need(texts == sorted([f"all from {theirs['callsign']}", f"direct from {theirs['callsign']}"]), f"chats {texts}")
    need(mine.get("receipts") == {"delivered": True, "read": True}, f"receipts {mine.get('receipts')}")
    took = mine["steps"][-1]["at"] if mine["steps"] else -1
    print(f"[clean-vm] {me}'s copy ({mine['callsign']}): enrolled, heard {p.get('callsign')} through the server, "
          f"its point {m.get('label')}, {len(texts)} chats, both receipts; {took:.1f} s")
if problems:
    print("[clean-vm] FAIL: " + "; ".join(problems))
    sys.exit(1)
PY
say "commo: the VM's copy and this Mac's met through OpenTAKServer"

# 9. tidy-up
stop_mac_copy
vm_sh 'pkill -x MacTAK; sleep 2' || true
cleanup_mac_copy
python3 -I - "$work" <<'PY' | tee -a "$log" || fail "this Mac's cleanup left enrolled items"
import json, sys
work = sys.argv[1]
run = json.load(open(f"{work}/run-report-mac.json"))
enrolled = {run.get("identity"), run.get("truststore")} - {None}
left = enrolled - set(json.load(open(f"{work}/cleanup-report-mac.json"))["removed"])
print(f"[clean-vm] this Mac's copy: {len(enrolled)} enrolled items, {len(left)} left after its cleanup")
sys.exit(1 if left else 0)
PY
mac_enrolled=0
defaults delete "$suite_mac" >/dev/null 2>&1 || true
