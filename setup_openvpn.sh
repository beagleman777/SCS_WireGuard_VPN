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

# 2. Generowanie certyfikatów X.509v3 (ECDSA prime256v1)
mkdir -p /tmp/vpn_ovpn
cd /tmp/vpn_ovpn
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout ca.key -out ca.crt -days 1 -subj "/CN=VPN-CA" 2>/dev/null
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout server.key -out server.crt -days 1 -subj "/CN=server" -CA ca.crt -CAkey ca.key -addext "basicConstraints=critical,CA:FALSE" -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=serverAuth"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout client.key -out client.crt -days 1 -subj "/CN=client" -CA ca.crt -CAkey ca.key -addext "basicConstraints=critical,CA:FALSE" -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=clientAuth"

# 3. Konfiguracja OpenVPN 2.7
cat << 'EOC' > /tmp/vpn_ovpn/server.conf
port 1194
proto udp
dev tun
topology subnet
server 192.168.5.0 255.255.255.0
ca /tmp/vpn_ovpn/ca.crt
cert /tmp/vpn_ovpn/server.crt
key /tmp/vpn_ovpn/server.key
dh none
data-ciphers AES-256-GCM
auth SHA256
keepalive 10 120
log /tmp/vpn_ovpn/server.log
daemon ovpn-server
EOC

cat << 'EOC' > /tmp/vpn_ovpn/client.conf
client
dev tun
proto udp
remote 10.0.2.2 1194
nobind
ca /tmp/vpn_ovpn/ca.crt
cert /tmp/vpn_ovpn/client.crt
key /tmp/vpn_ovpn/client.key
remote-cert-tls server
data-ciphers AES-256-GCM
auth SHA256
log /tmp/vpn_ovpn/client.log
daemon ovpn-client
EOC

openvpn_failure() {
    echo "[!] OpenVPN tunnel did not become ready. Server and client logs:" >&2
    for log in /tmp/vpn_ovpn/server.log /tmp/vpn_ovpn/client.log; do
        echo "--- $log ---" >&2
        if [[ -r "$log" ]]; then
            tail -n 40 "$log" >&2
        else
            echo "Log unavailable." >&2
        fi
    done
    exit 1
}

ip netns exec ns-server openvpn --config /tmp/vpn_ovpn/server.conf || openvpn_failure
sleep 1
ip netns exec ns-client openvpn --config /tmp/vpn_ovpn/client.conf || openvpn_failure

ready=false
for i in {1..30}; do
    if ip -n ns-client addr show tun0 2>/dev/null | grep -q "192.168.5." &&
       ip netns exec ns-client ping -c 1 -W 1 192.168.5.1 >/dev/null 2>&1; then
        ready=true
        break
    fi
    sleep 0.5
done

if [[ "$ready" != true ]]; then
    openvpn_failure
fi

mkdir -p /tmp/vpn_ovpn/www
printf 'OpenVPN testbed HTTP response\n' > /tmp/vpn_ovpn/www/index.html
ip netns exec ns-server python3 -m http.server 8080 --bind 192.168.5.1 --directory /tmp/vpn_ovpn/www >/dev/null 2>&1 &
echo "[+] OpenVPN testbed gotowy! Tunel: 192.168.5.2 <-> 192.168.5.1 (UDP :1194)"
