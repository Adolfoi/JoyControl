#!/usr/bin/env python3
import argparse
import json
import socket
from pathlib import Path


def send_request(host: str, port: int, payload: dict) -> dict:
    with socket.create_connection((host, port), timeout=10) as sock:
        sock.sendall(json.dumps(payload, ensure_ascii=False).encode("utf-8"))
        sock.shutdown(socket.SHUT_WR)
        response = sock.recv(1024 * 1024)
    if not response:
        raise RuntimeError("The Pi macro bridge returned no response.")
    return json.loads(response.decode("utf-8"))


def main() -> None:
    parser = argparse.ArgumentParser(description="Send a JSON Switch macro from this Mac to the Raspberry Pi bridge.")
    parser.add_argument("--host", default="raspberrypi.local")
    parser.add_argument("--port", type=int, default=18864)
    parser.add_argument("--file", type=Path, help="Path to a macro JSON file.")
    parser.add_argument("--ping", action="store_true", help="Check whether the Pi bridge is reachable.")
    args = parser.parse_args()

    if args.ping:
        payload = {"command": "ping"}
    else:
        if args.file is None:
            raise SystemExit("--file is required unless --ping is used.")
        payload = json.loads(args.file.read_text(encoding="utf-8"))
        payload["command"] = "run_macro"

    response = send_request(args.host, args.port, payload)
    print(json.dumps(response, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
