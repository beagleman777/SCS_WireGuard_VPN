#!/usr/bin/env bash
set -e

# --- ETAP 1: SPRZĄTANIE ---
./teardown.sh

# --- ETAP 2: TWORZENIE PRZESTRZENI NAZW ---
ip netns add ns-client
ip netns add ns-router
ip netns add ns-server

# --- ETAP 3: TWORZENIE WIRTUALNYCH PRZEWODÓW (VETH) ---
ip link add veth-c type veth peer name veth-cr
ip link add veth-s type veth peer name veth-sr

# --- ETAP 4: WPINANIE PRZEWODÓW DO PRZESTRZENI ---
ip link set veth-c netns ns-client
ip link set veth-cr netns ns-router
ip link set veth-s netns ns-server
ip link set veth-sr netns ns-router

# --- ETAP 5: WYŁĄCZENIE CHECKSUM OFFLOADING DLA WIRESHARKA ---
ip netns exec ns-client ethtool -K veth-c tx off rx off 2>/dev/null || true
ip netns exec ns-router ethtool -K veth-cr tx off rx off 2>/dev/null || true
ip netns exec ns-router ethtool -K veth-sr tx off rx off 2>/dev/null || true
ip netns exec ns-server ethtool -K veth-s tx off rx off 2>/dev/null || true

# --- ETAP 6: ADRESACJA I ROUTING WEWNĄTRZ SYMULOWANEGO INTERNETU ---
ip -n ns-router addr add 10.0.1.1/24 dev veth-cr
ip -n ns-router addr add 10.0.2.1/24 dev veth-sr
ip -n ns-router link set veth-cr up
ip -n ns-router link set veth-sr up
ip -n ns-router link set lo up
ip netns exec ns-router sysctl -w net.ipv4.ip_forward=1

ip -n ns-client addr add 10.0.1.2/24 dev veth-c
ip -n ns-client link set veth-c up
ip -n ns-client link set lo up
ip -n ns-client route add default via 10.0.1.1

ip -n ns-server addr add 10.0.2.2/24 dev veth-s
ip -n ns-server link set veth-s up
ip -n ns-server link set lo up
ip -n ns-server route add default via 10.0.2.1

# --- ETAP 7: GENEROWANIE KLUCZY ASYMETRYCZNYCH WIREGUARD ---
C_PRIV=$(wg genkey)
C_PUB=$(echo "$C_PRIV" | wg pubkey)

S_PRIV=$(wg genkey)
S_PUB=$(echo "$S_PRIV" | wg pubkey)

# --- ETAP 8: KONFIGURACJA INTERFEJSU SERWERA WG ---
ip -n ns-server link add dev wg0 type wireguard
ip -n ns-server addr add 192.168.4.1/24 dev wg0
ip netns exec ns-server wg set wg0 listen-port 51820 private-key <(echo "$S_PRIV") peer "$C_PUB" allowed-ips 192.168.4.2/32
ip -n ns-server link set wg0 up

# --- ETAP 9: KONFIGURACJA INTERFEJSU KLIENTA WG ---
ip -n ns-client link add dev wg0 type wireguard
ip -n ns-client addr add 192.168.4.2/24 dev wg0
ip netns exec ns-client wg set wg0 private-key <(echo "$C_PRIV") peer "$S_PUB" allowed-ips 192.168.4.1/32 endpoint 10.0.2.2:51820
ip -n ns-client link set wg0 up

# --- ETAP 10: SERWER HTTP DO TESTÓW POUFNOŚCI ---
ip netns exec ns-server python3 -m http.server 8080 >/dev/null 2>&1 &
echo "[+] WireGuard testbed gotowy! Tunel: 192.168.4.2 <-> 192.168.4.1 (HTTP :8080)"
