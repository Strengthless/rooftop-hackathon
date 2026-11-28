#!/usr/bin/env python3
"""A bounded fake usbmuxd endpoint for the native bridge integration check."""
import os
import plistlib
import select
import socket
import struct
import subprocess
import sys
import tempfile
import threading


def read_exact(peer, count):
    result = b""
    while len(result) < count:
        chunk = peer.recv(count - len(result))
        if not chunk:
            raise ConnectionError("USB test peer closed early")
        result += chunk
    return result


def serve(peer):
    try:
        with peer:
            peer.settimeout(8)
            length, version, kind, tag = struct.unpack("<IIII", read_exact(peer, 16))
            assert 16 <= length <= 262144 and (version, kind, tag) == (1, 8, 1)
            request = plistlib.loads(read_exact(peer, length - 16))
            if request["MessageType"] == "ListDevices":
                response = {"DeviceList": [
                    {"DeviceID": 99, "Properties": {"ConnectionType": "Network"}},
                    {"DeviceID": 42, "Properties": {"ConnectionType": "USB"}},
                ]}
            else:
                assert request["MessageType"] == "Connect"
                assert request["DeviceID"] == 42, "Network-paired device selected for USB mode"
                assert request["PortNumber"] == socket.htons(49175)
                response = {"MessageType": "Result", "Number": 0}
            body = plistlib.dumps(response)
            packet = struct.pack("<IIII", len(body) + 16, 1, 8, tag) + body
            # Fragment both the plist header and body, independent of TCP frames.
            for offset in range(0, len(packet), 3):
                peer.sendall(packet[offset:offset + 3])
            if request["MessageType"] == "ListDevices":
                return
            with socket.create_connection(("127.0.0.1", 49175), timeout=8) as phone:
                phone.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                while True:
                    ready, _, _ = select.select([peer, phone], [], [], 10)
                    if not ready:
                        raise TimeoutError("USB test relay stalled")
                    for source in ready:
                        data = source.recv(211)
                        if not data:
                            return
                        (phone if source is peer else peer).sendall(data)
    except Exception as error:
        print(f"FAIL: fake USB service: {error}", file=sys.stderr)


with tempfile.TemporaryDirectory(prefix="pivot-usb-", dir="/tmp") as directory:
    path = os.path.join(directory, "service.sock")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as server:
        server.bind(path)
        server.listen(4)

        def accept():
            try:
                while True:
                    peer, _ = server.accept()
                    threading.Thread(target=serve, args=(peer,), daemon=True).start()
            except OSError:
                pass

        threading.Thread(target=accept, daemon=True).start()
        result = subprocess.run([sys.argv[1], path], timeout=20)
        sys.exit(result.returncode)
