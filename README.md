# Secure Tunnels: WireGuard VPN

Linux network-namespace testbed for studying WireGuard and comparing it with
OpenVPN and IPsec/IKEv2. This is an experimental lab, **not a production VPN**.
The [testbed report draft](REPORT_TESTBED.md) describes the setup and the
validation performed so far.

## Architecture

```mermaid
flowchart LR
    subgraph C["ns-client"]
        C1["veth-c<br/>10.0.1.2/24"]
        CT["VPN client<br/>tunnel .2"]
    end
    subgraph R["ns-router — simulated Internet / capture point"]
        R1["veth-cr<br/>10.0.1.1/24"]
        R2["veth-sr<br/>10.0.2.1/24"]
        R1 --- R2
    end
    subgraph S["ns-server"]
        S1["veth-s<br/>10.0.2.2/24"]
        ST["VPN server<br/>tunnel .1<br/>HTTP :8080"]
    end
    C1 ---|"veth pair"| R1
    R2 ---|"veth pair"| S1
    CT -. "encrypted traffic via ns-router" .-> ST
```

The router forwards IPv4 packets; packet captures on `veth-cr` show traffic
between the endpoints as seen by an intermediate observer. The tunnel
addresses and protocols depend on the selected script:

| Setup | Client | Server | Outer protocol |
|---|---|---|---|
| WireGuard | `192.168.4.2` | `192.168.4.1` | UDP 51820 |
| OpenVPN | `192.168.5.2` | `192.168.5.1` | UDP 1194 |
| IPsec/IKEv2 | `192.168.6.2` | `192.168.6.1` | UDP 500/4500, ESP |

## Requirements

Tested on Ubuntu 26.04.1 LTS with OpenVPN 2.7.0 and strongSwan 6.0.4.
Other versions may require adjustments. Use a dedicated Linux machine or VM
with root access, network namespaces, veth, TUN, WireGuard and XFRM support.
Containers or restricted environments may lack the necessary kernel
capabilities. Wireshark requires a GUI or the PCAP files can be copied to
another computer.

On Ubuntu, install the tools as needed:

```bash
sudo apt update
sudo apt install git iproute2 iputils-ping wireguard-tools ethtool python3 \
  openssl openvpn charon-systemd strongswan-swanctl tcpdump curl nmap iperf3
# Optional graphical packet analysis:
sudo apt install wireshark
```

## Start and verify

Clone this repository and run the commands from its root:

```bash
git clone https://github.com/beagleman777/SCS_WireGuard_VPN.git
cd SCS_WireGuard_VPN
```

**Important:** each setup calls `teardown.sh` first. It sends `SIGTERM` to
processes in the named `ns-client`, `ns-router` and `ns-server` namespaces,
deletes those namespaces, and removes `/tmp/vpn_ovpn` and `/tmp/vpn_ipsec`.
Do not use it on a machine where these names or paths belong to other work.
Only one protocol can run in this testbed at a time.

Choose one:

```bash
sudo ./infra.sh
sudo ip netns exec ns-client ping -c 3 -W 2 192.168.4.1
sudo ip netns exec ns-client curl --max-time 5 http://192.168.4.1:8080/
```

```bash
sudo ./setup_openvpn.sh
sudo ip netns exec ns-client ping -c 3 -W 2 192.168.5.1
sudo ip netns exec ns-client curl --max-time 5 http://192.168.5.1:8080/
```

```bash
sudo ./setup_ipsec.sh
sudo ip netns exec ns-client ping -c 3 -W 2 192.168.6.1
sudo ip -n ns-client -s xfrm state list nokeys
```

The IPsec script explicitly initiates the CHILD_SA and prints its status.
After a ping, the XFRM output should show increasing inbound and outbound
packet counters. Always include `nokeys` when sharing this output. OpenVPN
prints its log tails if the tunnel does not become ready. Some strongSwan
packages print warnings about unavailable plugins or empty
credential directories; check for an installed CHILD_SA rather than assuming
that warnings or a ping alone prove a successful IPsec tunnel.

Clean up when finished:

```bash
sudo ./teardown.sh
```

## Packet capture: WireGuard handshake and HTTP

Start a fresh WireGuard setup, but **do not ping or connect yet**. In separate
terminals start the captures:

```bash
# Terminal 1: outer traffic at the router
sudo ip netns exec ns-router tcpdump -ni veth-cr -s 0 -U \
  -w /tmp/wg-outer.pcap 'udp port 51820'
```

```bash
# Terminal 2: inner traffic at the client
sudo ip netns exec ns-client tcpdump -ni wg0 -s 0 -U \
  -w /tmp/wg-inner.pcap 'tcp port 8080'
```

After both captures are listening, generate traffic in a third terminal:

```bash
sudo ip netns exec ns-client curl --max-time 5 http://192.168.4.1:8080/
```

Stop both captures with Ctrl+C. Open the two files in Wireshark; copy them
to a machine with a GUI if necessary. The outer capture should show
WireGuard initiation, response and transport packets; the inner capture
should show the HTTP request and response. Use Wireshark display filters
`wg` and `http`, respectively. Compare captures and record screenshots;
this experiment does not by itself prove integrity, replay resistance, or
cookie behavior. Captures may contain sensitive application data; inspect
them before sharing.

## Comparison commands

With one chosen testbed running, scan from the router:

```bash
sudo ip netns exec ns-router nmap -sU -p 51820,1194,500,4500 --reason 10.0.2.2
```

Capture the scan simultaneously on `veth-cr` if analyzing responses. A UDP
result of `open|filtered` is ambiguous and does not by itself prove that a
service is invisible. Tests of each protocol require starting that protocol's
setup separately.

For throughput, start the server in one terminal and the client in another.
Replace `192.168.4.1` in **both** commands with `192.168.5.1` or
`192.168.6.1` for the other setups:

```bash
sudo ip netns exec ns-server iperf3 -s -B 192.168.4.1
```

```bash
sudo ip netns exec ns-client iperf3 -c 192.168.4.1 -t 10 --json > /tmp/iperf-result.json
```

Stop the server with Ctrl+C. Repeat measurements and record versions, VM
resources, parameters and results; do not treat a single run as a reliable
benchmark. Setup currently completes the OpenVPN and IKE handshakes before
returning, so capturing their initial handshakes requires additional capture
orchestration.

## Limitations

The scripts create ephemeral test keys and one-day OpenVPN certificates.
The server's simple HTTP service is intended for lab data only. On
WireGuard and IPsec it serves the script's current working directory: do
not place confidential files there. Checksum offloading is disabled on a
best-effort basis; check `ethtool -k` inside each namespace if checksum
accuracy matters. The router and endpoints share one host and kernel, so
performance results are not representative of a real network.
