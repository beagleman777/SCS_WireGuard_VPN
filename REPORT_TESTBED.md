# 3. Testbed Setup

This section is a draft for the final report. The team should review it
against the final experiments, add references and insert the architecture
diagram from the repository README.

## 3.1. Environment and topology

The testbed runs inside a single Linux virtual machine. Linux network
namespaces provide separate network stacks for a VPN client, an intermediate
router and a VPN server without running nested virtual machines. The
implementation was tested on Ubuntu 26.04.1 LTS, with WireGuard tools
1.0.20250521, OpenVPN 2.7.0 and strongSwan 6.0.4. The host kernel and
resources are shared, so the environment is suitable for controlled
protocol analysis but is not a substitute for measurements on separate
physical hosts.

Two veth pairs connect the three namespaces. The client interface `veth-c`
uses `10.0.1.2/24` and connects to the router's `veth-cr` at `10.0.1.1/24`.
The router's `veth-sr`, `10.0.2.1/24`, connects to server interface `veth-s`,
`10.0.2.2/24`. IPv4 forwarding is enabled in the router namespace, and the
client and server use it as their default gateway. Thus the router represents
the untrusted transit network and provides a packet capture point on
`veth-cr`. The repository README contains the corresponding topology diagram.

## 3.2. Tunnel configurations

Each setup script first removes the previous lab and recreates the same
underlay. The scripts are mutually exclusive: they reuse the same namespace
names and only one VPN is active at a time.

| Protocol | Client tunnel address | Server tunnel address | Outer transport |
|---|---|---|---|
| WireGuard | `192.168.4.2/24` | `192.168.4.1/24` | UDP 51820 |
| OpenVPN | `192.168.5.2` | `192.168.5.1` | UDP 1194 |
| IPsec/IKEv2 | `192.168.6.2/32` | `192.168.6.1/32` | UDP 500/4500 and ESP |

WireGuard uses a `wg0` interface on each endpoint. Its static key pairs are
generated at setup time, and each peer's `AllowedIPs` identifies the other
tunnel address. OpenVPN uses `tun0`, UDP transport, AES-256-GCM and temporary
ECDSA certificates. The certificate authority and endpoint certificates
are generated for one day. The IPsec variant assigns the tunnel addresses to
loopback interfaces and uses Linux XFRM policies, two isolated strongSwan
daemon instances, IKEv2 with a freshly generated test pre-shared key, and
AES-256-GCM for ESP. Separate mount namespaces provide independent strongSwan
configuration directories and runtime sockets.

For application-level tests, each setup starts a Python HTTP server on the
server namespace at port 8080. OpenVPN serves a dedicated test directory;
the WireGuard and IPsec scripts serve their working directory and must
therefore be run only with non-confidential lab data. The testbed uses
ephemeral credentials and is not intended for production.

## 3.3. Automation and packet capture

The setup scripts create the namespaces, interfaces, addresses and routes,
then configure the selected VPN. They attempt to disable transmit and
receive checksum offloading on the veth interfaces using `ethtool`.
Offloading can make locally captured checksums appear invalid before
hardware or kernel processing; because a device may not support a requested
setting, the configuration should be checked when interpreting captures.
The teardown script stops processes in the three named namespaces, removes
the namespaces and deletes the lab's temporary VPN directories. Because
these names and paths are fixed, the scripts must run on a dedicated VM or
on a host where those resources are not used by other work.

The router capture shows encrypted outer packets, while a capture on the
WireGuard client interface can show the inner packets before encryption or
after decryption. Capture commands, dependencies, setup instructions and
cleanup steps are provided in the README. Keys, packet timestamps, dynamic
ports and performance results vary between runs; reproducibility means
recreating the topology and experiments, not obtaining identical bytes or
timings.

## 3.4. Setup validation and limitations

On the test VM, three ICMP echo requests succeeded for each tunnel without
packet loss. The OpenVPN HTTP endpoint also returned the test response.
For IPsec, strongSwan reported an established IKE_SA and installed CHILD_SA;
after the three-packet ping, the client XFRM state reported three inbound
and three outbound ESP packets. The IPsec run emitted warnings concerning
unavailable plugins and absent credential directories despite
successful SA establishment. These checks establish basic connectivity and
IPsec SA usage; they do not establish confidentiality, integrity, replay
protection or comparative performance. Those properties require the
separate experiments and evidence in the next report section.
