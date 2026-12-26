#!/usr/bin/env python3
# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
"""Loopback endpoint for the native binding's transport tests. It echoes requests and stands for no service.

Path segments ask for transport behaviour, in any combination: `delay-<ms>` waits before replying,
`status-<code>` replies with that status, `get-<code>` does so to a GET and `config-<code>` when the
path ends in `/config`, both before `status`, and `redirect-<n>` answers 302 to the same path with
`n` one lower until it is zero. `away` redirects to this server under another host name, which is
another origin, and from there `back` to the first one."""
import argparse
import base64
import http.server
import json
import os
import socket
import ssl
import sys
import threading
import time


class Handler(http.server.BaseHTTPRequestHandler):
    def handle(self):
        try:
            super().handle()
        except (BrokenPipeError, ConnectionResetError):
            pass  # Expected when a client rejects the certificate or aborts a body.

    def log_message(self, *_args):
        pass

    def do_GET(self):
        self.respond()

    def do_POST(self):
        self.respond()

    def raw(self, reply):
        """Send a reply byte for byte, for heads the standard library would not write."""
        self.wfile.write(reply)
        self.wfile.flush()
        self.close_connection = True

    def respond(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        route = self.path.split("?")[0]
        if route == "/script":
            request = json.loads(body)
            with self.server.script_lock:
                script = self.server.script
                if not script or script[0][0] != request["method"]:
                    self.send_error(409, "Unexpected method")
                    return
                _, reply = script.pop(0)
            payload = json.dumps(reply, separators=(",", ":")).encode()
            return self.raw(b"HTTP/1.0 200 OK\r\nContent-Type: application/json\r\n\r\n" + payload)
        segments = route.split("/")
        options = {}
        for segment in segments:
            name, _, value = segment.partition("-")
            if name in ("delay", "status", "redirect", "get", "config") and value.isdigit():
                options[name] = int(value)
        if "delay" in options:
            time.sleep(options["delay"] / 1000)
        # An interim head with fields of its own, before the final redirect.
        final = b"HTTP/1.1 302 Found\r\nLocation: /status-404/final\r\nX-Stage: final\r\n" \
            b"Content-Length: 0\r\n\r\n"
        early = b"HTTP/1.1 103 Early Hints\r\nLink: </interim>; rel=preload\r\nX-Stage: interim\r\n\r\n" + final
        if route == "/early-hints":
            return self.raw(early)
        if route == "/early-hints-bare-lf":
            return self.raw(early.replace(b"\r\n", b"\n"))
        if route == "/early-hints-location":
            return self.raw(b"HTTP/1.1 103 Early Hints\r\nLocation: /stall\r\n\r\n" + final)
        if self.path == "/bare-lf":
            return self.raw(b"HTTP/1.1 200 OK\nX-Line-Ending: bare\nContent-Length: 2\n\nok")
        if self.path == "/fields":
            # A repeated name around another, and a value that is not UTF-8.
            return self.raw(b"HTTP/1.1 200 OK\r\nX-Dup: one\r\nX-Other: other\r\nX-Dup: two\r\n"
                            b"X-Raw: caf\xe9\r\nContent-Length: 2\r\n\r\nok")
        if self.path == "/short-body":
            # Ten bytes announced, four sent, then the connection closes.
            return self.raw(b"HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nabcd")
        chunked = b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nTrailer: X-After\r\n\r\n2\r\nok\r\n0\r\n"
        trailers = {
            "/trailers": b"X-After: body\r\nLocation: /trailer\r\n",
            # A value byte that is not UTF-8 is still a valid field value.
            "/trailers-raw": b"X-After: caf\xe9\r\n",
            "/trailers-malformed": b"X-Bad Name: value\r\n",
            "/trailers-after-lf": b"\nX-Bad Name: v\r\n",
            "/trailers-many": b"".join(b"X-T%d: v\r\n" % i for i in range(100)),
            # Exact 16 KiB cutoff (7 + N + 2 wire bytes, plus 2 for the final CRLF):
            # 16,383 bytes accepted, 16,384 bytes refused, and one past the native side's cap.
            "/trailers-max": b"X-Big: " + b"v" * 16372 + b"\r\n",
            "/trailers-large": b"X-Big: " + b"v" * 16373 + b"\r\n",
            "/trailers-overflow": b"X-Big: " + b"v" * 20000 + b"\r\n",
        }
        if self.path in trailers:
            return self.raw(chunked + trailers[self.path] + b"\r\n")
        if self.path == "/trailers-size-with-lf":
            return self.raw(chunked[:-2] + b"\n\r\nX-Bad Name: v\r\n\r\n")
        if self.path == "/head-then-stall":
            # The final head and two of ten body bytes at once, then nothing until the deadline.
            self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nab")
            self.wfile.flush()
            time.sleep(4)
            self.close_connection = True
            return
        if options.get("redirect", 0) > 0:
            target = "/".join(f"redirect-{options['redirect'] - 1}" if s.startswith("redirect-") else s
                              for s in segments)
            self.send_response(302)
            self.send_header("Location", target)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        for segment, host, following in ("away", "localhost", "back"), ("back", "127.0.0.1", "home"):
            if segment in segments:
                path = "/".join(following if s == segment else s for s in segments)
                self.send_response(302)
                self.send_header("Location", f"http://{host}:{self.server.server_port}{path}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
        if self.path == "/empty-reply":
            self.close_connection = True
            return
        if self.path == "/stall":
            time.sleep(4)
            return
        if segments[-1] == "oversize":
            self.send_response(options.get("status", 200))
            self.end_headers()  # HTTP/1.0 close-delimited: no Content-Length.
            try:
                self.wfile.write(b"x" * 4096)
                self.wfile.flush()
                time.sleep(4)  # A buffered/unbounded client hits its timeout instead.
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        status = options.get("status", 200)
        if segments[-1] == "config":
            status = options.get("config", status)
        if self.command == "GET":
            status = options.get("get", status)
        if self.path == "/auth":
            expected = "Basic " + base64.b64encode(b"synthetic-user:synthetic-password").decode()
            status = 200 if self.headers.get("Authorization") == expected else 401
        if self.path == "/exact":
            body = b"x" * 64
        if self.path == "/one-over":
            body = b"x" * 65
        self.send_response(status)
        self.send_header("Content-Type", "application/octet-stream")
        for name, value in self.headers.items():
            self.send_header("X-Echo-" + name.lower(), value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--tls", action="store_true")
    parser.add_argument("--cert")
    parser.add_argument("--key")
    parser.add_argument("--script", type=json.loads, default="[]")
    args = parser.parse_args()
    # Reserve a bound, non-listening socket for deterministic connection-refused tests.
    with socket.socket() as closed, http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        closed.bind(("127.0.0.1", 0))
        server.daemon_threads = True
        server.script = args.script
        server.script_lock = threading.Lock()
        if args.tls:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.load_cert_chain(args.cert, args.key)
            server.socket = context.wrap_socket(server.socket, server_side=True)
        print(f"READY {server.server_port} {closed.getsockname()[1]}", flush=True)
        # The launcher's pipe closes even when the launcher receives SIGKILL.
        def stop_on_eof():
            sys.stdin.buffer.read()
            # Exit even if accept() is blocked in a silent client's TLS handshake.
            os._exit(0)
        threading.Thread(target=stop_on_eof, daemon=True).start()
        server.serve_forever()


if __name__ == "__main__":
    main()
