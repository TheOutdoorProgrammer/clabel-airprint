#!/bin/bash
set -euo pipefail

readonly queue=clabel-ct221b
readonly cups_socket=/run/cups/cups.sock
readonly ready_file=/run/cups/printer-ready
readonly config=/etc/cups/cupsd.conf
export CUPS_SERVER="$cups_socket"

log() {
    printf '{"event":"%s"}\n' "$1"
}

die() {
    log "$1"
    exit 1
}

relay_cups_logs() {
    # Emit fixed event names because CUPS diagnostics may contain job details.
    mawk -W interactive '
        function event(name) {
            printf "{\"event\":\"%s\",\"service\":\"cups\"}\n", name
            fflush()
        }
        /^[A-Z] \[[^]]+\] \[Job [0-9]+\] / {
            sub(/^[A-Z] \[[^]]+\] \[Job [0-9]+\] /, "")
            if ($0 ~ /^Started filter .*\/ClabelPrinter\/Filter\/rastertolabel \(PID [0-9]+\)$/) event("print_job_processing")
            else if ($0 == "Job completed.") event("print_job_completed")
            else if ($0 ~ /^Job stopped due to filter errors/) event("print_filter_failed")
            else if ($0 ~ /^Job (aborted|stopped|canceled)/) event("print_job_ended")
            else if ($0 ~ /^Backend returned status -?[0-9]+ /) event("print_backend_failed")
        }
    '
}

write_cups_config() {
    local cidr
    local -a clients=()
    IFS=' ' read -r -a clients <<< "${CLABEL_IPP_ALLOW:-}"
    ((${#clients[@]})) || die ipp_allowlist_required
    [[ $CLABEL_IPP_ALLOW != *$'\n'* ]] || die ipp_allowlist_invalid

    cat /usr/local/share/clabel/cupsd.conf
    printf 'ServerAlias %s.local\n' "$(hostname)"
    printf '<Location />\n  Order deny,allow\n  Deny from all\n  Allow from localhost\n'
    for cidr in "${clients[@]}"; do
        if [[ $cidr =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/([1-9]|[12][0-9]|3[0-2])$ ]]; then
            local octet
            local -a octets
            IFS=. read -r -a octets <<< "${cidr%/*}"
            for octet in "${octets[@]}"; do
                ((10#$octet <= 255)) || die ipp_allowlist_invalid
            done
            printf '  Allow from %s\n' "$cidr"
        elif [[ $cidr =~ ^[[:xdigit:]:]+:[[:xdigit:]:]+/([1-9]|[1-9][0-9]|1[01][0-9]|12[0-8])$ ]]; then
            printf '  Allow from [%s]/%s\n' "${cidr%/*}" "${cidr#*/}"
        else
            die ipp_allowlist_invalid
        fi
    done
    printf '</Location>\n'
}

write_avahi_config() {
    printf '[server]\n'
    if [[ $CLABEL_IPP_ALLOW != *:* ]]; then
        printf 'use-ipv6=no\n'
    fi
    if [[ -n ${CLABEL_MDNS_INTERFACE:-} ]]; then
        [[ $CLABEL_MDNS_INTERFACE =~ ^[[:alnum:]_.:-]{1,15}$ ]] || die mdns_interface_invalid
        printf 'allow-interfaces=%s\n' "$CLABEL_MDNS_INTERFACE"
    fi
    printf '\n[publish]\npublish-workstation=no\npublish-hinfo=no\n'
}

find_usb_device() {
    local device vendor product bus_id device_id node
    local -a matches=()
    for device in /sys/bus/usb/devices/*; do
        [[ -r $device/idVendor && -r $device/idProduct ]] || continue
        read -r vendor < "$device/idVendor" || continue
        read -r product < "$device/idProduct" || continue
        if [[ $vendor == 28e9 && $product == 0290 ]]; then
            read -r bus_id < "$device/busnum" || return 1
            read -r device_id < "$device/devnum" || return 1
            matches+=("$(printf '/dev/bus/usb/%03d/%03d' "$bus_id" "$device_id")")
        fi
    done
    ((${#matches[@]} == 1)) || return 1
    node=${matches[0]}
    [[ -e $node ]] || return 2
    [[ -c $node && -r $node && -w $node ]] || return 1
    printf '%s\n' "$node"
}

find_printer_uri() {
    local output
    # Let CUPS encode the URI so serial and port qualifiers survive.
    output=$(timeout 10 /usr/lib/cups/backend/usb 2>/dev/null) || return 1
    local type uri rest
    local -a matches=()
    while read -r type uri rest; do
        if [[ $type == direct && ${uri,,} =~ ^usb://[^/?]+/(clabel%20)?ct221b([?]|$) ]]; then
            matches+=("$uri")
        fi
    done <<< "$output"
    ((${#matches[@]} == 1)) || return 1
    printf '%s\n' "${matches[0]}"
}

reconcile_queue() {
    local device uri previous=""
    local -a options=()
    if [[ -n ${CLABEL_MEDIA:-} ]]; then
        options+=(-o "PageSize=$CLABEL_MEDIA")
    fi
    while true; do
        device=$(find_usb_device) || device=""
        if [[ -n $previous && $device != "$previous" ]]; then
            rm -f "$ready_file"
            lpadmin -p "$queue" -o printer-is-shared=false >/dev/null 2>&1 || die queue_unshare_failed
            cupsdisable "$queue" >/dev/null 2>&1 || die queue_disable_failed
            previous=""
            log printer_offline
        fi
        if [[ -n $device && -z $previous ]] && uri=$(find_printer_uri); then
            lpadmin -p "$queue" -E -v "$uri" -D "Clabel CT221B" \
                -P /usr/share/ppd/ClabelCT221B.ppd \
                -o printer-is-shared=true -o printer-error-policy=retry-job \
                "${options[@]}" >/dev/null 2>&1 || die queue_create_failed
            touch "$ready_file"
            previous=$device
            log printer_online
        fi
        sleep 5
    done
}

children=()
declare -A child_services=()
track_child() {
    children+=("$2")
    child_services[$2]=$1
}

# shellcheck disable=SC2329
cleanup() {
    trap - EXIT TERM INT
    if ((${#children[@]})); then
        kill -TERM "${children[@]}" 2>/dev/null || :
        wait "${children[@]}" 2>/dev/null || :
    fi
}
trap cleanup EXIT
trap 'exit 0' TERM INT

if [[ ${1:-} == check-device ]]; then
    find_usb_device >/dev/null
    exit
fi

if [[ ${1:-} == check-config ]]; then
    smoke_config=$(mktemp)
    trap 'rm -f "$smoke_config"' EXIT
    write_cups_config > "$smoke_config"
    cupsd -t -c "$smoke_config" -s /etc/cups/cups-files.conf || die cups_config_invalid
    exit
fi

mkdir -p /run/dbus /run/cups
rm -f "$ready_file"
write_cups_config > "$config"
write_avahi_config > /run/avahi-daemon.conf
cupsd -t >/dev/null 2>&1 || die cups_config_invalid

/usr/lib/cups/filter/ClabelPrinter/Filter/rastertolabel --relay-logs 2>/dev/null &
track_child print_log_relay "$!"
for ((attempt=0; attempt<100; attempt++)); do
    [[ ! -S /run/clabel-telemetry/console.sock ]] || break
    sleep 0.1
done
[[ -S /run/clabel-telemetry/console.sock ]] || die print_log_relay_start_failed

dbus-daemon --system --nofork --nopidfile >/dev/null 2>&1 &
track_child dbus "$!"
for ((attempt=0; attempt<100; attempt++)); do
    [[ ! -S /run/dbus/system_bus_socket ]] || break
    sleep 0.1
done
[[ -S /run/dbus/system_bus_socket ]] || die dbus_start_failed

avahi-daemon --no-chroot -f /run/avahi-daemon.conf >/dev/null 2>&1 &
track_child avahi "$!"
cupsd -f 2> >(relay_cups_logs) >/dev/null &
track_child cups "$!"
for ((attempt=0; attempt<100; attempt++)); do
    if lpstat -r >/dev/null 2>&1; then
        break
    fi
    sleep 0.1
done
lpstat -r >/dev/null 2>&1 || die cups_start_failed

if lpstat -p "$queue" >/dev/null 2>&1; then
    lpadmin -x "$queue" >/dev/null 2>&1 || die stale_queue_remove_failed
fi
log waiting_for_printer
reconcile_queue &
track_child queue "$!"

child_status=0
wait -n -p exited_child || child_status=$?
child_service=${child_services[${exited_child:-0}]:-unknown}
printf '{"event":"child_exited","service":"%s","status":%d}\n' "$child_service" "$child_status"
exit 1
