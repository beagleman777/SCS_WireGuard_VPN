#!/usr/bin/env bash
set -euo pipefail

namespaces=(ns-client ns-router ns-server)

namespace_exists() {
    ip netns list | awk -v ns="$1" '$1 == ns { found = 1 } END { exit !found }'
}

for ns in "${namespaces[@]}"; do
    if namespace_exists "$ns"; then
        pids=$(ip netns pids "$ns") || {
            echo "[!] Cannot inspect processes in namespace $ns" >&2
            exit 1
        }
        while IFS= read -r pid; do
            [[ -n "$pid" ]] || continue
            if ! kill -TERM "$pid" 2>/dev/null && kill -0 "$pid" 2>/dev/null; then
                echo "[!] Cannot stop PID $pid in namespace $ns" >&2
                exit 1
            fi
        done <<< "$pids"
    fi
done

for attempt in {1..5}; do
    remaining=0
    for ns in "${namespaces[@]}"; do
        if namespace_exists "$ns"; then
            pids=$(ip netns pids "$ns") || {
                echo "[!] Cannot inspect processes in namespace $ns" >&2
                exit 1
            }
            if [[ -n "$pids" ]]; then
                remaining=1
            fi
        fi
    done
    (( remaining == 0 )) && break
    sleep 1
done

if (( remaining != 0 )); then
    echo "[!] Processes remain in the lab namespaces; leaving namespaces and temporary files intact." >&2
    exit 1
fi

echo "[*] Removing lab namespaces..."
for ns in "${namespaces[@]}"; do
    if namespace_exists "$ns"; then
        ip netns del "$ns"
    fi
done

rm -rf /tmp/vpn_ovpn /tmp/vpn_ipsec
echo "[+] Testbed cleaned."
