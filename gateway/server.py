"""Puerta de enlace de ZEUS Chat. Solo permite chat general autenticado."""
from hmac import compare_digest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import sys
from threading import Lock, Thread
from time import monotonic
from urllib.error import HTTPError
from urllib.request import Request, urlopen

BUSY = Lock()
WINDOW = []
TOKEN = os.environ.get("ZEUS_CHAT_GATEWAY_KEY", "")
ENGINE = os.environ.get("ZEUS_CHAT_ENGINE_KEY", "")


class Gateway(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def error(self, status, description):
        body = json.dumps({"error": description}).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.path != "/zeus-chat/chat":
            self.error(404, "Ruta desconocida.")
            return
        presented = self.headers.get("Authorization", "").encode()
        if not compare_digest(presented, ("Bearer " + TOKEN).encode()):
            self.error(401, "Acceso denegado.")
            return
        try:
            size = int(self.headers.get("Content-Length", 0))
        except ValueError:
            size = 0
        if not 0 < size <= 24000:
            self.error(413, "Tamano de solicitud no permitido.")
            return
        if self.headers.get_content_type() != "application/json":
            self.error(415, "Se requiere JSON.")
            return
        if not BUSY.acquire(blocking=False):
            self.error(429, "ZEUS ocupado.")
            return
        sent = False
        try:
            now = monotonic()
            WINDOW[:] = [item for item in WINDOW if now - item < 60]
            if len(WINDOW) >= 12:
                self.error(429, "Limite temporal alcanzado.")
                return
            self.connection.settimeout(10)
            payload = json.loads(self.rfile.read(size))
            if not isinstance(payload, dict) or set(payload) - {"messages", "stream", "max_tokens"}:
                self.error(400, "Campos no permitidos.")
                return
            WINDOW.append(now)
            upstream = Request("http://127.0.0.1:8801/v1/chat/completions", json.dumps(payload).encode(),
                               {"Authorization": "Bearer " + ENGINE, "Content-Type": "application/json"})
            try:
                response = urlopen(upstream, timeout=75)
            except HTTPError as exc:
                response = exc
            with response:
                self.send_response(response.code)
                self.send_header("Content-Type", response.headers.get("Content-Type", "application/json"))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                sent = True
                for line in response:
                    self.wfile.write(line)
                    self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass
        except (ValueError, OSError):
            if not sent:
                self.error(502, "Solicitud invalida o motor local no disponible.")
        finally:
            BUSY.release()


if __name__ == "__main__":
    if len(TOKEN) < 32 or len(ENGINE) < 32 or TOKEN == ENGINE:
        raise SystemExit("Configura dos claves independientes de al menos 32 caracteres.")
    with ThreadingHTTPServer(("127.0.0.1", 8802), Gateway) as server:
        print("Gateway ZEUS Chat: http://127.0.0.1:8802", flush=True)
        def control():
            if sys.stdin.readline().strip() == "STOP":
                server.shutdown()

        Thread(target=control, daemon=True).start()
        server.serve_forever()
