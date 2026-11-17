import os
import socket
import struct
import time

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.bind(("10.0.2.1", 40000))
sock.settimeout(0.5)

replies = 0
for i in range(10):
    packet = struct.pack("<I", 1) + os.urandom(144)
    sock.sendto(packet, ("10.0.2.2", 51820))
    try:
        data, address = sock.recvfrom(2048)
        replies += 1
        print("Reply:", address, len(data), "B")
    except socket.timeout:
        pass
    time.sleep(0.1)

print(f"Sent: 10 probes; received UDP replies: {replies}")
sock.close()
