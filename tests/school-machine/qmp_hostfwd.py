#!/usr/bin/env python3
"""QMP helper for the Dockless school-machine tests.

Usage:
  qmp_hostfwd.py -Host 127.0.0.1 -Port 4445 -Add -Proto tcp -HostPort 18081 -GuestPort 18081
  qmp_hostfwd.py -Host 127.0.0.1 -Port 4445 -Remove -Proto tcp -HostPort 18081
  qmp_hostfwd.py -Host 127.0.0.1 -Port 4445 -Powerdown
"""
import argparse
import json
import socket
import sys


class Qmp:
    def __init__(self, host, port):
        self.sock = socket.create_connection((host, port), timeout=5)
        self._read()
        self._send({"execute": "qmp_capabilities"})

    def _read(self):
        line = self.sock.makefile().readline()
        if not line:
            raise RuntimeError("QMP closed")
        return json.loads(line)

    def _send(self, payload):
        self.sock.sendall((json.dumps(payload) + "\n").encode())
        return self._read()

    def hmp(self, command):
        resp = self._send({"execute": "human-monitor-command",
                           "arguments": {"command-line": command}})
        if "error" in resp:
            raise RuntimeError(f"QMP error: {resp['error']}")
        return resp.get("return", "")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-Host", default="127.0.0.1")
    ap.add_argument("-Port", type=int, default=4445)
    ap.add_argument("-Add", action="store_true")
    ap.add_argument("-Remove", action="store_true")
    ap.add_argument("-Powerdown", action="store_true")
    ap.add_argument("-Proto", default="tcp")
    ap.add_argument("-HostPort", type=int)
    ap.add_argument("-GuestPort", type=int)
    args = ap.parse_args()

    qmp = Qmp(args.Host, args.Port)

    if args.Powerdown:
        qmp._send({"execute": "system_powerdown"})
        print("system_powerdown sent")
        return 0

    if not args.HostPort:
        print("need -HostPort", file=sys.stderr)
        return 2

    if args.Add:
        if not args.GuestPort:
            print("need -GuestPort", file=sys.stderr)
            return 2
        out = qmp.hmp(f"hostfwd_add net0 {args.Proto}:127.0.0.1:{args.HostPort}-:{args.GuestPort}")
    else:
        out = qmp.hmp(f"hostfwd_remove net0 {args.Proto}:127.0.0.1:{args.HostPort}")
    print(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
