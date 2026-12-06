"""Puerta de enlace de ZEUS Chat. Solo permite chat general autenticado."""
from contextlib import closing
from hmac import compare_digest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import sys
import re
import sqlite3
from pathlib import Path
from threading import Lock, Thread
from time import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

BUSY = Lock()

TOKEN = os.environ.get("ZEUS_CHAT_GATEWAY_KEY", "")
TRIAL = os.environ.get("ZEUS_CHAT_TRIAL_KEY", "")
VISITORS = os.environ.get("ZEUS_CHAT_VISITORS_SESSION") == "1"
ENGINE = os.environ.get("ZEUS_CHAT_ENGINE_KEY", "")


DB = Path(__file__).resolve().parents[1] / "private/quota.sqlite"
DAILY = int(os.environ.get("ZEUS_CHAT_DAILY_LIMIT", "120"))


def admit(browser, network):
    now = int(time())
    day = now // 86400 * 86400
    DB.parent.mkdir(exist_ok=True)
    with closing(sqlite3.connect(DB, isolation_level=None)) as db:
        db.execute("CREATE TABLE IF NOT EXISTS attempts (ts INTEGER, browser TEXT, network TEXT)")
        db.execute("BEGIN IMMEDIATE")
        db.execute("DELETE FROM attempts WHERE ts < ?", (day,))
        limits = [
            ("ts >= ?", (day,), DAILY),
            ("ts >= ?", (max(now - 60, day),), 12),
            ("ts >= ? AND browser = ?", (max(now - 60, day), browser), 3),
            ("ts >= ? AND network = ?", (max(now - 60, day), network), 6),
        ]
        for condition, params, cap in limits:
            if db.execute("SELECT count(*) FROM attempts WHERE " + condition, params).fetchone()[0] >= cap:
                db.rollback()
                return False
        db.execute("INSERT INTO attempts VALUES (?, ?, ?)", (now, browser, network))
        db.commit()
        return True


class Gateway(BaseHTTPRequestHandler):
    timeout = 10  # Applies before parsing the request line and headers.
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
        if self.path not in ("/zeus-chat/chat", "/zeus-chat/status"):
            self.error(404, "Ruta desconocida.")
            return
        presented = self.headers.get("Authorization", "").encode()
        if not compare_digest(presented, ("Bearer " + TOKEN).encode()):
            self.error(401, "Acceso denegado.")
            return
        if TRIAL and (not VISITORS or self.path == "/zeus-chat/status") and not compare_digest(self.headers.get("X-Zeus-Trial", "").encode(), TRIAL.encode()):
            self.error(403, "Acceso de prueba restringido.")
            return
        if self.path == "/zeus-chat/status":
            if not TRIAL:
                self.error(403, "Estado remoto restringido.")
                return
            request = Request("http://127.0.0.1:8801/v1/status", headers={"Authorization": "Bearer " + ENGINE})
            try:
                with urlopen(request, timeout=3) as response:
                    ready = json.load(response).get("ready") is True
            except (OSError, ValueError):
                ready = False
            self.error(200 if ready else 503, "Motor disponible." if ready else "Motor no disponible.")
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
            self.connection.settimeout(10)
            payload = json.loads(self.rfile.read(size))
            if not isinstance(payload, dict) or set(payload) - {"messages", "stream", "max_tokens"}:
                self.error(400, "Campos no permitidos.")
                return
            messages = payload.get("messages")
            maximum = payload.get("max_tokens", 256)
            if (not isinstance(messages, list) or not 1 <= len(messages) <= 24
                or any(not isinstance(row, dict) or set(row) != {"role", "content"}
                       or row["role"] not in ("user", "assistant") or not isinstance(row["content"], str)
                       or not 0 < len(row["content"].strip()) <= 3000 for row in messages)
                or messages[-1]["role"] != "user" or sum(len(row["content"]) for row in messages) > 12000
                or type(maximum) is not int or not 16 <= maximum <= 384 or type(payload.get("stream", False)) is not bool):
                self.error(400, "Mensajes o limites invalidos.")
                return
            browser = self.headers.get("X-Zeus-Browser", "")
            network = self.headers.get("X-Zeus-Network", "")
            if not re.fullmatch(r"[a-f0-9]{32}", browser) or not re.fullmatch(r"[a-f0-9]{64}", network):
                self.error(400, "Sesion o red no verificada.")
                return
            if not admit(browser, network):
                self.error(429, "Limite de uso alcanzado.")
                return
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
        except (ValueError, OSError, sqlite3.Error):
            if not sent:
                self.error(502, "Solicitud invalida o motor local no disponible.")
        finally:
            BUSY.release()


if __name__ == "__main__":
    if DAILY < 1 or len(TOKEN) < 32 or len(ENGINE) < 32 or TOKEN == ENGINE:
        raise SystemExit("Configura dos claves independientes de al menos 32 caracteres.")
    with ThreadingHTTPServer(("127.0.0.1", 8802), Gateway) as server:
        print("Gateway ZEUS Chat: http://127.0.0.1:8802", flush=True)
        def control():
            if sys.stdin.readline().strip() == "STOP":
                server.shutdown()

        Thread(target=control, daemon=True).start()
        server.serve_forever()
