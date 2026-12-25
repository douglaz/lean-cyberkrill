#!/usr/bin/env bash
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# The VM suite: the static `cyberkrill` binary inside four distributions that have no Nix
# (Alpine, Debian, Ubuntu, Fedora), each booted from its official cloud image under KVM.
#
#   nix build .#cyberkrill-static
#   nix run .#vm-suite -- --cache "$CACHE_DIR" result/bin/cyberkrill
#
# Options (each also read from the environment variable in brackets):
#   --cache DIR      where the verified base images are kept between runs [CYBERKRILL_VM_CACHE];
#                    required
#   --tmp DIR        parent of the per-run directory [TMPDIR], default /tmp
#   --distro NAME    run only this guest; repeatable; default every guest in images.txt
#   --jobs N         guests running at once, default 4
#   --timeout SECS   per guest, from start to verdict, default 900
#   --memory MIB     per guest, default 2048
#   --binary FILE   static binary (also accepted as a positional argument)
#
# For each guest in images.txt the runner downloads the image once, keeps it only if it matches
# the committed checksum, and boots a copy-on-write overlay of it with user-mode networking, a
# cloud-init NoCloud seed (cloud-localds) and a read-only ISO 9660 payload disk holding the
# binary, its SHA-256 and guest-check.sh. cloud-init runs guest-check.sh as root; the script
# writes its results to the guest's second serial port, which the runner reads from a file.
# Every guest must pass every check in `checks` below. The runner prints each guest's results,
# the console log of a guest that failed, and a summary, then tears down: it stops every QEMU
# child of the run still active, deletes any partial download and the
# per-run directory (overlays, seeds, payload, logs), checks that neither is left, and fails the
# run if one is. Only the cache persists.
#
# Needs /dev/kvm, qemu-system-x86_64, qemu-img, cloud-localds, genisoimage, curl, flock and
# pgrep and Python 3; `nix run .#vm-suite` supplies them from the flake's nixpkgs.
# Exit 0 when every guest passes, 1 when one fails, 2 on a usage or setup error, 3 when the
# teardown leaves something behind.
set -euo pipefail
export LC_ALL=C

usage_error() { echo "usage error: $*" >&2; exit 2; }
setup_error() { echo "setup error: $*" >&2; exit 2; }

# The checks guest-check.sh reports, in order. A guest passes only with every one of them.
checks=(guest-environment os-release no-nix binary-sha256
    offline-network version convert-amount ln-decode-invoice ln-decode-offer decode-uri ln-encode-invoice ln-encode-invoice-round-trip
    fm-encode-invite fm-decode-invite fm-decode-ecash onchain-decode-psbt generate-mnemonic
    key-file key-stdin key-conflict stdin-conflict key-read-failure
    private-file-umask-022 private-file-umask-000 private-file-refuses-existing private-file-refuses-link
    ca-probe https-native-ca https-ca-path-used ca-fallback-probe https-ca-fallback)

main() {
    suite_dir=${CYBERKRILL_VM_SUITE_DIR:-$(cd "$(dirname "$0")" && pwd -P)}
    cache=${CYBERKRILL_VM_CACHE:-}
    tmp_root=${TMPDIR:-/tmp}
    jobs=4
    timeout=900
    memory=2048
    binary=
    declare -a only=()
    declare -A selected=()
    while (($#)); do
        case $1 in
            --cache|--tmp|--distro|--jobs|--timeout|--memory|--binary) (($# >= 2)) || usage_error "$1 needs a value" ;;&
            --cache) cache=$2; shift 2 ;;
            --tmp) tmp_root=$2; shift 2 ;;
            --distro)
                [[ $2 =~ ^[a-z][a-z0-9-]*$ ]] || usage_error "invalid distro $2"
                [[ ! ${selected[$2]+set} ]] || usage_error "duplicate --distro $2"
                selected[$2]=1; only+=("$2"); shift 2 ;;
            --binary)
                [[ -z $binary && -n $2 ]] || usage_error "specify one binary"
                binary=$2; shift 2 ;;
            --jobs) jobs=$2; shift 2 ;;
            --timeout) timeout=$2; shift 2 ;;
            --memory) memory=$2; shift 2 ;;
            --) shift; break ;;
            -*) usage_error "unknown option $1" ;;
            *) break ;;
        esac
    done
    if (($# == 1)) && [[ -z $binary ]]; then
        binary=$1
    elif (($# != 0)) || [[ -z $binary ]]; then
        usage_error "run.sh [--cache DIR] [--tmp DIR] [--distro NAME]... [--jobs N] [--timeout SECS] [--memory MIB] [--binary] BINARY"
    fi
    [[ -f $binary ]] || usage_error "missing file: $binary"
    [[ -n $cache ]] || usage_error "no image cache: pass --cache DIR or set CYBERKRILL_VM_CACHE"
    for n in "$jobs" "$timeout" "$memory"; do [[ $n =~ ^[1-9][0-9]*$ ]] || usage_error "not a positive number: $n"; done
    [[ -f $suite_dir/images.txt && -f $suite_dir/guest-check.sh ]] || setup_error "images.txt or guest-check.sh missing in $suite_dir"

    declare -A ca fallback algo digest url
    names=()
    while read -r name ca_path fallback_path algorithm sum address; do
        [[ -z $name || $name == \#* ]] && continue
        [[ $name =~ ^[a-z][a-z0-9-]*$ && ! ${url[$name]+set} && -n $address ]] ||
            setup_error "images.txt: invalid or repeated guest $name"
        [[ $algorithm == sha256 || $algorithm == sha512 ]] || setup_error "images.txt: unknown algorithm $algorithm"
        names+=("$name"); ca[$name]=$ca_path; fallback[$name]=$fallback_path; algo[$name]=$algorithm; digest[$name]=$sum; url[$name]=$address
    done <"$suite_dir/images.txt"
    guests=("${names[@]}")
    if ((${#only[@]})); then
        guests=()
        for name in "${only[@]}"; do
            [[ -n ${url[$name]:-} ]] || usage_error "no guest $name in images.txt (${names[*]})"
            guests+=("$name")
        done
    fi
    ((${#guests[@]})) || setup_error "images.txt: no guests selected"

    [[ -r /dev/kvm && -w /dev/kvm ]] || setup_error "/dev/kvm is not readable and writable"
    for tool in qemu-system-x86_64 qemu-img cloud-localds genisoimage curl flock pgrep python3 sha256sum sha512sum; do
        command -v "$tool" >/dev/null || setup_error "required tool missing: $tool (run it with nix run .#vm-suite)"
    done

    mkdir -p -- "$cache" "$tmp_root"
    cache=$(cd "$cache" && pwd -P)
    tmp_root=$(cd "$tmp_root" && pwd -P)
    [[ $tmp_root != *,* && $cache != *,* ]] || setup_error "cache and temporary paths cannot contain commas"
    run='' run_id='' part=''
    declare -gA pids=() starts=()
    signal_status=0
    registering=1
    trap teardown EXIT
    trap 'interrupted 130' INT
    trap 'interrupted 143' TERM
    suffix=$(od -An -tx1 -N8 /dev/urandom | tr -d ' \n')
    [[ ${#suffix} == 16 ]] || setup_error "could not generate run id"
    local candidate="$tmp_root/cyberkrill-vm-suite.$suffix"
    run_id="ckvm-$suffix"
    run=$candidate
    if ! mkdir -m 0700 -- "$candidate"; then
        run=''
        setup_error "could not create run directory: $candidate"
    fi
    registered

    echo "run: $run_id"
    echo "binary: $binary"
    binary_sum=$(sha256sum -- "$binary" | cut -d' ' -f1)
    echo "binary sha256: $binary_sum"
    qemu-system-x86_64 --version | head -n 1
    echo "guests: ${guests[*]}"

    # One run uses the cache at a time.
    exec 9>"$cache/.lock"
    flock -n 9 || setup_error "another VM suite run holds $cache/.lock"

    verify() { echo "${digest[$1]}  $2" | "${algo[$1]}sum" -c --status -; }
    base_of() { echo "$cache/$1-${url[$1]##*/}"; }

    for name in "${guests[@]}"; do
        base=$(base_of "$name")
        if [[ -f $base ]]; then
            if verify "$name" "$base"; then
                echo "image $name: cached, ${algo[$name]} verified"
                continue
            fi
            echo "image $name: the cached file does not match its checksum; downloading a replacement"
            rm -f -- "$base"
        fi
        part=$base.part-$run_id
        echo "image $name: downloading ${url[$name]}"
        registering=1
        curl -fsSL --retry 3 --retry-delay 5 --retry-max-time 60 --max-time 600 --connect-timeout 30 \
            -o "$part" "${url[$name]}" 9>&- &
        remember_child download "$!"
        registered
        reap_child download
        if ((child_exit)); then
            setup_error "download of the $name image failed"
        fi
        if ! verify "$name" "$part"; then
            setup_error "the $name download does not match its ${algo[$name]} checksum"
        fi
        chmod 444 "$part"
        mv -f -- "$part" "$base"
        part=
        echo "image $name: downloaded, ${algo[$name]} verified"
    done

    # The payload disk, shared read-only by every guest.
    mkdir "$run/payload"
    cp -- "$binary" "$run/payload/cyberkrill"
    cp -- "$suite_dir/guest-check.sh" "$run/payload/guest-check.sh"
    echo "$binary_sum" >"$run/payload/cyberkrill.sha256"
    echo "$run_id" >"$run/payload/run-id"
    genisoimage -quiet -input-charset utf-8 -V CKPAYLOAD -r -J -o "$run/payload.iso" "$run/payload"
    rm -rf -- "$run/payload"

    run_guests
}

# Defer a signal only until a new resource is recorded for cleanup.
interrupted() {
    signal_status=$1
    ((registering)) || exit "$signal_status"
}

registered() {
    registering=0
    ((signal_status == 0)) || exit "$signal_status"
}

child_start() {
    local stat fields
    { read -r stat <"/proc/$1/stat"; } 2>/dev/null || return 1
    # After the parenthesized command, fields start with state, PPID, and so on.
    read -ra fields <<<"${stat##*) }"
    [[ ${fields[1]} == "$$" && ${fields[0]} != Z && ${fields[0]} != X ]] || return 1
    printf '%s\n' "${fields[19]}"
}

remember_child() {
    pids[$1]=$2
    starts[$1]=$(child_start "$2") || true
}

child_alive() {
    [[ -n ${starts[$1]:-} && $(child_start "${pids[$1]}") == "${starts[$1]}" ]]
}

reap_child() {
    child_exit=0
    wait "${pids[$1]}" || child_exit=$?
    unset 'pids[$1]' 'starts[$1]'
}

# A pidfd keeps the signal tied to the process even if it exits between the
# identity check and delivery.
signal_child() {
    python3 - "$1" "${pids[$2]}" "$$" "${starts[$2]}" <<'PY'
import os
import signal
import sys
from pathlib import Path

kind, pid, parent, start = sys.argv[1:]
try:
    fd = os.pidfd_open(int(pid))
    try:
        fields = Path(f"/proc/{pid}/stat").read_text().rsplit(") ", 1)[1].split()
        if fields[1] == parent and fields[19] == start:
            signal.pidfd_send_signal(fd, getattr(signal, "SIG" + kind))
    finally:
        os.close(fd)
except (FileNotFoundError, ProcessLookupError):
    pass
PY
}

# Each child stays in pids until wait has collected its status. Check ownership
# before signaling and only wait once the child has exited.
stop_children() {
    local signal name i remaining
    for signal in TERM KILL; do
        for name; do
            if child_alive "$name"; then
                signal_child "$signal" "$name" || true
            fi
        done
        for ((i = 0; i < 20; i++)); do
            remaining=0
            for name; do
                [[ ${pids[$name]+set} ]] || continue
                if child_alive "$name"; then
                    remaining=1
                else
                    reap_child "$name"
                fi
            done
            ((remaining)) || return 0
            sleep 0.1
        done
    done
    return 1
}

# shellcheck disable=SC2329 # run by the EXIT trap
teardown() {
    local status=$? left=0 lookup
    trap '' INT TERM
    set +e
    if ((${#pids[@]})) && ! stop_children "${!pids[@]}"; then
        echo "teardown: FAIL, child processes remain: ${pids[*]}" >&2
        left=1
    fi
    if [[ -n $run_id ]]; then
        lookup=0
        pgrep -u "$(id -u)" -af -- " -name $run_id-" || lookup=$?
        case $lookup in
            0) echo "teardown: FAIL, QEMU processes of run $run_id remain" >&2; left=1 ;;
            1) ;;
            *) echo "teardown: FAIL, could not check for QEMU processes of run $run_id" >&2; left=1 ;;
        esac
    fi
    [[ -z $part ]] || rm -f -- "$part"
    [[ -z $run ]] || rm -rf -- "$run"
    if [[ -e $run || -e $part ]]; then
        echo "teardown: FAIL, the per-run directory or partial download remains" >&2
        left=1
    fi
    ((left == 0)) || exit 3
    echo "teardown: no child processes, per-run directory or partial download left; cache kept: $cache"
    exit "$status"
}

# start NAME: boot the guest in the background.
start() {
    local name=$1 dir=$run/$1 base format monitor
    base=$(base_of "$name")
    format=$(qemu-img info -U "$base" | sed -n 's/^file format: //p')
    mkdir "$dir"
    # 10 GiB, more than any base image here, so cloud-init can grow the root filesystem.
    qemu-img create -q -f qcow2 -F "$format" -b "$base" "$dir/overlay.qcow2" 10G
    {
        cat <<'EOF'
#!/bin/sh
# Find the payload disk (ISO 9660 with a run-id file), run the checks, power off.
mnt=/run/cyberkrill-vm-payload
mkdir -p "$mnt"
for dev in /dev/vd[a-z] /dev/sr[0-9]; do
    [ -b "$dev" ] || continue
    mount -t iso9660 -o ro "$dev" "$mnt" 2>/dev/null || continue
    [ -f "$mnt/run-id" ] && break
    umount "$mnt"
done
if [ -f "$mnt/run-id" ]; then
EOF
        # shellcheck disable=SC2016 # $mnt is the guest's variable
        printf '    sh "$mnt/guest-check.sh" "$mnt" %s %s %s\n' "$name" "${ca[$name]}" "${fallback[$name]}"
        cat <<'EOF'
else
    echo "the payload disk was not found" >/dev/ttyS1
fi
poweroff
EOF
    } >"$dir/user-data"
    printf 'instance-id: %s-%s\nlocal-hostname: cyberkrill-vm-%s\n' "$run_id" "$name" "$name" >"$dir/meta-data"
    cloud-localds "$dir/seed.iso" "$dir/user-data" "$dir/meta-data"
    : >"$dir/results.log"
    : >"$dir/console.log"
    # Keep QMP's input open until QEMU exits, so it reports the actual shutdown cause.
    mkfifo "$dir/qmp.in"
    exec {monitor}<>"$dir/qmp.in"
    printf '%s\n' '{"execute":"qmp_capabilities"}' >&"$monitor"
    registering=1
    qemu-system-x86_64 -name "$run_id-$name" -machine q35,accel=kvm -cpu host -smp 2 -m "$memory" \
        -nodefaults -no-user-config -display none -vga std \
        -drive "if=virtio,format=qcow2,file=$dir/overlay.qcow2" \
        -drive "if=virtio,format=raw,readonly=on,file=$dir/seed.iso" \
        -drive "if=virtio,format=raw,readonly=on,file=$run/payload.iso" \
        -netdev user,id=net0 -device virtio-net-pci,netdev=net0 -device virtio-rng-pci \
        -serial "file:$dir/console.log" -serial "file:$dir/results.log" \
        -qmp stdio <&"$monitor" {monitor}>&- >"$dir/qmp.log" 2>"$dir/qemu.log" 9>&- &
    remember_child "$name" "$!"
    exec {monitor}>&-
    registered
    echo "guest $name: started (${format} base $(basename "$base"), ${memory} MiB, timeout ${timeout} s)"
}

# Results lines of a guest, carriage returns removed.
results() { tr -d '\r' <"$run/$1/results.log" | grep -a "^CKVM $run_id " || true; }

run_guests() {
    local -A state began ended verdict_at qemu_exit
    local name running passed line
    local -a pending summary
    pending=("${guests[@]}")
    while :; do
        running=0
        for name in "${guests[@]}"; do [[ ${state[$name]:-} == running ]] && running=$((running + 1)); done
        while ((running < jobs && ${#pending[@]})); do
            name=${pending[0]}
            pending=("${pending[@]:1}")
            start "$name"
            state[$name]=running; began[$name]=$SECONDS
            running=$((running + 1))
        done
        ((running)) || break
        sleep 0.5
        for name in "${guests[@]}"; do
            [[ ${state[$name]:-} == running ]] || continue
            if [[ ! ${verdict_at[$name]+set} ]] && ((SECONDS - began[$name] >= timeout)); then
                state[$name]="timed out after $timeout s"
                stop_children "$name" || exit 1
            elif [[ ${verdict_at[$name]+set} ]] && ((SECONDS - verdict_at[$name] >= 60)); then
                state[$name]="no power-off 60 s after the verdict"
                stop_children "$name" || exit 1
            elif ! child_alive "$name"; then
                reap_child "$name"
                qemu_exit[$name]=$child_exit
                state[$name]="QEMU exit ${qemu_exit[$name]}"
                if ((qemu_exit[$name])) && [[ -s $run/$name/qemu.log ]]; then
                    echo "=== $name: QEMU stderr (exit ${qemu_exit[$name]})" >&2
                    cat "$run/$name/qemu.log" >&2
                fi
            elif has_complete_verdict "$name"; then
                : "${verdict_at[$name]:=$SECONDS}"
            fi
            [[ ${state[$name]} == running ]] || { ended[$name]=$SECONDS; echo "guest $name: ${state[$name]}"; }
        done
    done

    passed=0
    summary=()
    for name in "${guests[@]}"; do
        echo
        echo "=== $name: results"
        tr -d '\r' <"$run/$name/results.log"
        if line=$(judge "$name"); then
            passed=$((passed + 1))
        else
            echo "=== $name: last 80 lines of the console"
            tr -d '\r' <"$run/$name/console.log" | tail -n 80
            echo "=== $name: QMP"
            cat "$run/$name/qmp.log"
            [[ -s $run/$name/qemu.log ]] && { echo "=== $name: QEMU stderr"; cat "$run/$name/qemu.log"; }
        fi
        summary+=("$line")
    done
    echo
    echo "vm suite summary (run $run_id, binary sha256 $binary_sum):"
    printf '%s\n' "${summary[@]}"
    echo "vm suite: $passed of ${#guests[@]} guests passed"
    ((passed == ${#guests[@]}))
}

# has_complete_verdict NAME: return 0 only when a full newline-terminated verdict line has arrived.
has_complete_verdict() {
    local name=$1 line
    while IFS= read -r line; do
        line=${line%$'\r'}
        if [[ $line =~ ^CKVM\ ${run_id}\ VERDICT\ ${name}\ (PASS|FAIL)\ passed=[0-9]+\ failed=[0-9]+$ ]]; then
            return 0
        fi
    done <"$run/$name/results.log"
    return 1
}

# judge NAME: print the guest's verdict line for the summary and return 0 when it passed.
judge() {
    local name=$1 lines check n_pass verdict ok=0 found
    lines=$(results "$name")
    n_pass=0
    for check in "${checks[@]}"; do
        found=$(grep -c -x "CKVM $run_id PASS $check" <<<"$lines" || true)
        [[ $found == 1 ]] && n_pass=$((n_pass + 1))
    done
    verdict=$(grep " VERDICT " <<<"$lines" || true)
    if [[ $n_pass == "${#checks[@]}" ]] && ! grep -q "^CKVM $run_id FAIL " <<<"$lines" &&
        [[ $(grep -c "^CKVM $run_id PASS " <<<"$lines") == "${#checks[@]}" ]] &&
        has_complete_verdict "$name" &&
        [[ $verdict == "CKVM $run_id VERDICT $name PASS passed=${#checks[@]} failed=0" &&
           ${qemu_exit[$name]:-} == 0 ]] &&
        grep -Eq '"event": "SHUTDOWN".*"reason": "guest-shutdown"' "$run/$name/qmp.log"; then
        ok=1
        state[$name]="clean guest power-off, QEMU exit 0"
    fi
    # The paths the guest found first: as it is, then with that one moved aside.
    local probed
    probed=$(sed -n 's/\r$//; s/^first existing probe path: //p' "$run/$name/results.log" | paste -sd ' ')
    printf '  %-7s %s  %2d/%d checks  CA bundle, then fallback: %s  %d s  (%s)\n' "$name" \
        "$( ((ok)) && echo PASS || echo FAIL)" "$n_pass" "${#checks[@]}" "${probed:-unknown}" \
        "$((ended[$name] - began[$name]))" "${state[$name]}"
    ((ok))
}

main "$@"
