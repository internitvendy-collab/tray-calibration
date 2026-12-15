#!/usr/bin/env python3
"""
Local compiler & optional PC-port flash bridge for Vendroid Calibration.

Zero external dependencies (Python 3 stdlib + arduino-cli). Allows the mobile
or desktop app to compile user-edited `.ino` C++ sketches into Intel HEX images
that the app flashes directly over USB OTG, or flash over a PC COM port.

Usage:
  python compile_bridge.py [--port 8765]
"""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import shutil
import socket
import subprocess
import tempfile


def check_arduino_cli():
    cli = shutil.which("arduino-cli")
    if not cli:
        return False, False, []
    core_ok = False
    ports = []
    try:
        cores = subprocess.check_output(
            [cli, "core", "list", "--format", "json"], text=True, timeout=10
        )
        data = json.loads(cores)
        platforms = data.get("platforms", data if isinstance(data, list) else [])
        core_ok = any(p.get("id") == "arduino:avr" for p in platforms)
    except Exception:
        pass
    try:
        board_raw = subprocess.check_output(
            [cli, "board", "list", "--format", "json"], text=True, timeout=10
        )
        board_data = json.loads(board_raw)
        detected = board_data.get("detected_ports", [])
        for entry in detected:
            addr = entry.get("port", {}).get("address")
            if addr:
                ports.append(addr)
    except Exception:
        pass
    return True, core_ok, ports


def compile_sketch(sketch_source: str, fqbn: str):
    tmp = tempfile.mkdtemp(prefix="vendroid_build_")
    try:
        sketch_dir = os.path.join(tmp, "sketch")
        out_dir = os.path.join(tmp, "out")
        os.makedirs(sketch_dir, exist_ok=True)
        os.makedirs(out_dir, exist_ok=True)
        sketch_file = os.path.join(sketch_dir, "sketch.ino")
        with open(sketch_file, "w", encoding="utf-8") as f:
            f.write(sketch_source)

        proc = subprocess.run(
            [
                "arduino-cli",
                "compile",
                "--fqbn",
                fqbn,
                "--output-dir",
                out_dir,
                sketch_dir,
            ],
            capture_output=True,
            text=True,
            timeout=60,
        )
        log = (proc.stdout or "") + (proc.stderr or "")
        if proc.returncode != 0:
            return {"ok": False, "log": log.strip()}

        hex_path = os.path.join(out_dir, "sketch.ino.hex")
        if not os.path.exists(hex_path):
            for name in os.listdir(out_dir):
                if name.endswith(".hex") and "bootloader" not in name:
                    hex_path = os.path.join(out_dir, name)
                    break
        with open(hex_path, "r", encoding="utf-8") as f:
            hex_text = f.read()
        return {
            "ok": True,
            "hex": hex_text,
            "size": len(hex_text),
            "log": log.strip(),
        }
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def flash_sketch(sketch_source: str, port: str, fqbn: str):
    tmp = tempfile.mkdtemp(prefix="vendroid_flash_")
    try:
        sketch_dir = os.path.join(tmp, "sketch")
        os.makedirs(sketch_dir, exist_ok=True)
        with open(os.path.join(sketch_dir, "sketch.ino"), "w", encoding="utf-8") as f:
            f.write(sketch_source)

        comp = subprocess.run(
            ["arduino-cli", "compile", "--fqbn", fqbn, sketch_dir],
            capture_output=True,
            text=True,
            timeout=60,
        )
        log = (comp.stdout or "") + (comp.stderr or "")
        if comp.returncode != 0:
            return {"ok": False, "log": log.strip()}

        up = subprocess.run(
            ["arduino-cli", "upload", "-p", port, "--fqbn", fqbn, sketch_dir],
            capture_output=True,
            text=True,
            timeout=60,
        )
        log += "\n" + (up.stdout or "") + (up.stderr or "")
        return {"ok": up.returncode == 0, "log": log.strip()}
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


class Handler(BaseHTTPRequestHandler):
    def _send_json(self, code: int, payload: dict):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            cli_ok, core_ok, ports = check_arduino_cli()
            self._send_json(
                200,
                {
                    "ok": cli_ok and core_ok,
                    "arduino_cli": cli_ok,
                    "avr_core": core_ok,
                    "ports": ports,
                },
            )
            return
        self._send_json(404, {"ok": False, "log": "Not found"})

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length > 0 else b"{}"
        try:
            body = json.loads(raw.decode("utf-8"))
        except Exception as exc:
            self._send_json(400, {"ok": False, "log": f"Invalid JSON: {exc}"})
            return

        sketch = body.get("sketch", "")
        fqbn = body.get("fqbn", "arduino:avr:nano")
        if not isinstance(sketch, str) or not sketch.strip():
            self._send_json(400, {"ok": False, "log": "Missing sketch source"})
            return

        if self.path == "/compile":
            res = compile_sketch(sketch, fqbn)
            self._send_json(200 if res["ok"] else 422, res)
            return

        if self.path == "/flash":
            port = body.get("port", "")
            if not isinstance(port, str) or not port.strip():
                self._send_json(400, {"ok": False, "log": "Missing COM port"})
                return
            res = flash_sketch(sketch, port.strip(), fqbn)
            self._send_json(200 if res["ok"] else 422, res)
            return

        self._send_json(404, {"ok": False, "log": "Not found"})

    def log_message(self, format, *args):
        print(f"[bridge] {format % args}")


def local_ips():
    ips = []
    try:
        host = socket.gethostname()
        for info in socket.getaddrinfo(host, None, socket.AF_INET):
            ip = info[4][0]
            if not ip.startswith("127."):
                ips.append(ip)
    except Exception:
        pass
    return sorted(set(ips))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    server = ThreadingHTTPServer(("0.0.0.0", args.port), Handler)
    ips = local_ips()
    print(f"Vendroid Arduino Compiler Bridge listening on port {args.port}")
    for ip in ips:
        print(f"  App URL: http://{ip}:{args.port}")
    server.serve_forever()
