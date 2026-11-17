import base64
import hashlib
import multiprocessing as mp
import os
import socket
import struct
import subprocess
import time

public_key = subprocess.check_output(
    ["ip", "netns", "exec", "ns-server", "wg", "show", "wg0", "public-key"],
    text=True
).strip()

mac_key = hashlib.blake2s(
    b"mac1----" + base64.b64decode(public_key),
    digest_size=32
).digest()

def worker(number, start):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("10.0.2.1", 41000 + number))
    sock.setblocking(False)

    packets = []
    for i in range(256):
        sender = 0x10000000 + number * 256 + i
        prefix = struct.pack("<II", 1, sender) + os.urandom(108)
        mac1 = hashlib.blake2s(
            prefix, key=mac_key, digest_size=16
        ).digest()
        packets.append(prefix + mac1 + bytes(16))

    start.wait()
    deadline = time.monotonic() + 5
    sent = 0
    while sent < 50000 and time.monotonic() < deadline:
        try:
            sock.sendto(packets[sent % 256], ("10.0.2.2", 51820))
            sent += 1
        except BlockingIOError:
            time.sleep(0.001)

    print(f"Process {number}: sent {sent}", flush=True)
    time.sleep(1)
    sock.close()

ctx = mp.get_context("fork")
start = ctx.Event()
workers = [ctx.Process(target=worker, args=(i, start)) for i in range(4)]

for process in workers:
    process.start()
start.set()
for process in workers:
    process.join()

print("Tests finished.")
