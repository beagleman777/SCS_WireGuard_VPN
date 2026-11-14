#!/usr/bin/env bash
set -e
umask 077

./teardown.sh

# 1. Sieć bazowa
ip netns add ns-client
ip netns add ns-router
ip netns add ns-server

ip link add veth-c type veth peer name veth-cr
ip link add veth-s type veth peer name veth-sr
ip link set veth-c netns ns-client
ip link set veth-cr netns ns-router
ip link set veth-s netns ns-server
ip link set veth-sr netns ns-router

for ns_if in "ns-client veth-c" "ns-router veth-cr" "ns-router veth-sr" "ns-server veth-s"; do
    read -r ns iface <<< "$ns_if"
    if ! ip netns exec "$ns" ethtool -K "$iface" tx off rx off; then
        echo "[!] Could not disable checksum offloading on $ns/$iface." >&2
    fi
done

ip -n ns-router addr add 10.0.1.1/24 dev veth-cr
ip -n ns-router addr add 10.0.2.1/24 dev veth-sr
ip -n ns-router link set veth-cr up
ip -n ns-router link set veth-sr up
ip -n ns-router link set lo up
ip netns exec ns-router sysctl -w net.ipv4.ip_forward=1 >/dev/null

ip -n ns-client addr add 10.0.1.2/24 dev veth-c
ip -n ns-client link set veth-c up
ip -n ns-client link set lo up
ip -n ns-client route add default via 10.0.1.1

ip -n ns-server addr add 10.0.2.2/24 dev veth-s
ip -n ns-server link set veth-s up
ip -n ns-server link set lo up
ip -n ns-server route add default via 10.0.2.1

# 2. Adresy tunelu IPsec (XFRM)
ip -n ns-server addr add 192.168.6.1/32 dev lo
ip -n ns-client addr add 192.168.6.2/32 dev lo
ip -n ns-client route add 192.168.6.1/32 via 10.0.1.1 src 192.168.6.2
ip -n ns-server route add 192.168.6.2/32 via 10.0.2.1 src 192.168.6.1

# 3. Izolowane konfiguracje swanctl (strongSwan 6)
mkdir -p /tmp/vpn_ipsec/swanctl_s /tmp/vpn_ipsec/swanctl_c /tmp/vpn_ipsec/run_s /tmp/vpn_ipsec/run_c
PSK=$(openssl rand -hex 32)

cat << EOC > /tmp/vpn_ipsec/swanctl_s/swanctl.conf
connections {
    tunnel {
        local_addrs = 10.0.2.2
        remote_addrs = 10.0.1.2
        version = 2
        proposals = aes256-sha256-modp2048
        local {
            auth = psk
            id = 10.0.2.2
        }
        remote {
            auth = psk
            id = 10.0.1.2
        }
        children {
            net {
                local_ts = 192.168.6.1/32
                remote_ts = 192.168.6.2/32
                esp_proposals = aes256gcm16
            }
        }
    }
}
secrets {
    ike-1 {
        id-1 = 10.0.2.2
        id-2 = 10.0.1.2
        secret = "$PSK"
    }
}
EOC

cat << EOC > /tmp/vpn_ipsec/swanctl_c/swanctl.conf
connections {
    tunnel {
        local_addrs = 10.0.1.2
        remote_addrs = 10.0.2.2
        version = 2
        proposals = aes256-sha256-modp2048
        local {
            auth = psk
            id = 10.0.1.2
        }
        remote {
            auth = psk
            id = 10.0.2.2
        }
        children {
            net {
                local_ts = 192.168.6.2/32
                remote_ts = 192.168.6.1/32
                esp_proposals = aes256gcm16
            }
        }
    }
}
secrets {
    ike-1 {
        id-1 = 10.0.1.2
        id-2 = 10.0.2.2
        secret = "$PSK"
    }
}
EOC

CHARON=$([ -x /usr/lib/ipsec/charon ] && echo /usr/lib/ipsec/charon || command -v charon-systemd)

ip netns exec ns-server unshare -m bash -ec "
    mount --bind /tmp/vpn_ipsec/swanctl_s /etc/swanctl
    mount --bind /tmp/vpn_ipsec/run_s /run
    $CHARON >/tmp/vpn_ipsec/server.log 2>&1 &
    sleep 1
    swanctl --load-all
"

ip netns exec ns-client unshare -m bash -ec "
    mount --bind /tmp/vpn_ipsec/swanctl_c /etc/swanctl
    mount --bind /tmp/vpn_ipsec/run_c /run
    $CHARON >/tmp/vpn_ipsec/client.log 2>&1 &
    sleep 1
    swanctl --load-all
    swanctl --initiate --child net
    swanctl --list-sas
"

ip netns exec ns-server python3 -m http.server 8080 >/dev/null 2>&1 &
echo "[+] IPsec (IKEv2) testbed gotowy! Tunel: 192.168.6.2 <-> 192.168.6.1 (UDP :500/:4500)"
