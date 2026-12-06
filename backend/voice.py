"""Voice endpoints installed only on the independent local chatbot."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile
from threading import Event, Lock
from time import perf_counter
import wave

VOICE = Path(__file__).resolve().parents[1] / "private/voice"
MODEL = VOICE / "ggml-tiny.bin"
PIPER = VOICE / "es_ES-sharvard-medium.onnx"
LIMIT = 30 * 32000 + 44
LOCK = Lock()
CHILD_LOCK = Lock()
STOPPING = Event()
CHILD = None


def shutdown():
    STOPPING.set()
    with CHILD_LOCK:
        if CHILD and CHILD.poll() is None:
            CHILD.kill()
    with LOCK:
        pass


def install(web):
    from inference import require_ram, ResourceError

    class Handler(web.Handler):
        def send_header(self, keyword, value):
            if keyword == "Content-Security-Policy":
                value += "; media-src 'self' blob:"
            super().send_header(keyword, value)

        def do_GET(self):
            assets = {"/voice.js": ("voice.js", "text/javascript"), "/voice.css": ("voice.css", "text/css")}
            if self.path in assets and self.allowed():
                name, kind = assets[self.path]
                return self.send_bytes((VOICE.parents[1] / "backend" / name).read_bytes(), kind)
            return super().do_GET()

        def send_bytes(self, data, kind, status=200):
            if self.path == "/" and kind.startswith("text/html"):
                data = data.replace(b"</head>", b'<link rel="stylesheet" href="/voice.css"><script defer src="/voice.js"></script></head>')
            super().send_bytes(data, kind, status)

        def do_POST(self):
            if self.path not in ("/voice/transcribe", "/voice/speak"):
                return super().do_POST()
            if not self.allowed() or self.headers.get("X-Zeus-Voice") != "1":
                return self.send_error(403)
            if not web.GPU.acquire(blocking=False):
                return self.json({"error": "ZEUS está ocupado. Intenta cuando termine."}, 429)
            try:
                with web.STATE:
                    web.get_session(self.headers.get("X-Zeus-Session"))
                require_ram(850)
                size = int(self.headers.get("Content-Length", 0))
                if not 0 < size <= (LIMIT if self.path.endswith("transcribe") else 8000):
                    raise ValueError("Audio o texto fuera del límite.")
                self.connection.settimeout(15)
                body = self.rfile.read(size)
                if len(body) != size:
                    raise ValueError("Solicitud incompleta.")
                result, elapsed = process(self.path, body, self.headers.get("X-Zeus-Speaker", "0"))
                if isinstance(result, str):
                    self.json({"text": result, "seconds": elapsed})
                else:
                    self.send_bytes(result, "audio/wav")
            except (BrokenPipeError, ConnectionResetError):
                pass
            except subprocess.TimeoutExpired:
                self.json({"error": "El motor de voz agotó el tiempo. Puedes leer la respuesta en el chat."}, 503)
            except (ValueError, OSError, EOFError, wave.Error, RuntimeError, ResourceError, subprocess.SubprocessError) as error:
                self.json({"error": str(error)}, 503 if isinstance(error, (ResourceError, RuntimeError)) else 400)
            finally:
                web.GPU.release()

    web.Handler = Handler


def process(route, body, speaker="0"):
    with LOCK, tempfile.TemporaryDirectory(prefix="zeus-voice-") as folder:
        root = Path(folder)
        wav = root / "audio.wav"
        started = perf_counter()
        if route.endswith("transcribe"):
            exe = next((VOICE / "whisper").rglob("whisper-cli.exe"), None)
            if not exe or not MODEL.is_file():
                raise RuntimeError("Whisper local todavía no está instalado.")
            wav.write_bytes(body)
            with wave.open(str(wav), "rb") as sound:
                if (sound.getnchannels(), sound.getsampwidth(), sound.getframerate()) != (1, 2, 16000):
                    raise ValueError("Se requiere WAV PCM mono a 16 kHz.")
                if not 0 < sound.getnframes() <= 480000:
                    raise ValueError("Duración máxima: 30 segundos.")
            output = root / "texto"
            run([str(exe), "-m", str(MODEL), "-f", str(wav), "-l", "es", "-t", "2",
                 "-ng", "-nt", "-otxt", "-of", str(output)])
            return output.with_suffix(".txt").read_text(encoding="utf-8").strip(), perf_counter()-started
        if not PIPER.is_file() or not (VOICE / "piper").is_dir():
            raise RuntimeError("Piper local todavía no está instalado.")
        if speaker not in ("0", "1"):
            raise ValueError("Voz desconocida.")
        text = body.decode("utf-8").strip()
        if not text:
            raise ValueError("Texto vacío.")
        env = {**os.environ, "PYTHONPATH": str(VOICE / "piper"), "OMP_NUM_THREADS": "2"}
        source = root / "texto.txt"
        source.write_text(text, encoding="utf-8")
        module = "piper_tts" if (VOICE / "piper/piper_tts/__main__.py").is_file() else "piper"
        run([sys.executable, "-m", module, "-m", str(PIPER), "--speaker", speaker,
             "--input-file", str(source), "-f", str(wav)], env)
        return wav.read_bytes(), perf_counter()-started


def run(args, env=None):
    global CHILD
    with CHILD_LOCK:
        if STOPPING.is_set():
            raise RuntimeError("ZEUS está cerrando.")
        CHILD = subprocess.Popen(args, env=env, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                 creationflags=subprocess.CREATE_NO_WINDOW)
        child = CHILD
    try:
        child.communicate(timeout=45)
        if child.returncode:
            raise RuntimeError("El motor de voz local terminó con error. Comprueba su instalación.")
    finally:
        with CHILD_LOCK:
            if child.poll() is None:
                child.kill()
            child.wait()
            CHILD = None
