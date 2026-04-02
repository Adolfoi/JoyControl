#!/usr/bin/env python3
import argparse
import base64
import json
import socket
import time
from pathlib import Path


def send_request(
    host: str,
    port: int,
    payload: dict,
    retry_seconds: float = 0.0,
    response_timeout_seconds: float = 25.0,
) -> dict:
    deadline = time.time() + max(0.0, retry_seconds)
    while True:
        try:
            with socket.create_connection((host, port), timeout=10) as sock:
                sock.settimeout(max(1.0, response_timeout_seconds))
                sock.sendall(json.dumps(payload, ensure_ascii=False).encode("utf-8"))
                sock.shutdown(socket.SHUT_WR)
                response = sock.recv(1024 * 1024)
            if not response:
                raise RuntimeError("Bridge server returned no response.")
            return json.loads(response.decode("utf-8"))
        except (ConnectionRefusedError, TimeoutError, OSError):
            if time.time() >= deadline:
                raise
            time.sleep(0.25)


def main() -> None:
    parser = argparse.ArgumentParser(description="Send a JSON macro to the headless joycontrol bridge.")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=18864)
    parser.add_argument("--file", type=Path)
    parser.add_argument("--payload-base64")
    parser.add_argument("--ping", action="store_true")
    parser.add_argument("--retry-seconds", type=float, default=0.0)
    parser.add_argument("--response-timeout-seconds", type=float, default=25.0)
    args = parser.parse_args()

    if args.ping:
        response = send_request(
            args.host,
            args.port,
            {"command": "ping"},
            retry_seconds=args.retry_seconds,
            response_timeout_seconds=args.response_timeout_seconds,
        )
    else:
        if args.payload_base64:
            payload = json.loads(base64.b64decode(args.payload_base64).decode("utf-8"))
        else:
            if args.file is None:
                raise SystemExit("--file is required unless --ping or --payload-base64 is used.")
            payload = json.loads(args.file.read_text(encoding="utf-8"))
        payload["command"] = "run_macro"
        response = send_request(
            args.host,
            args.port,
            payload,
            retry_seconds=args.retry_seconds,
            response_timeout_seconds=args.response_timeout_seconds,
        )

    print(json.dumps(response, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
