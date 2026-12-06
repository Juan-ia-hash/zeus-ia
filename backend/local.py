"""Arranca una interfaz ZEUS separada sobre el motor existente."""
import argparse
import _thread
from threading import Thread
from pathlib import Path
import socket
import sys

APP = Path(__file__).resolve().parents[1]


def check_original():
    for port in (8789, 8790):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
            probe.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            try:
                probe.bind(("127.0.0.1", port))
            except OSError as exc:
                raise SystemExit(f"El puerto {port} no está disponible. Comprueba ZEUS original y NextYou.") from exc


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--engine", type=Path, required=True)
    parser.add_argument("--keys", type=Path)
    args = parser.parse_args()
    check_original()
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(args.engine.resolve() / "scripts"))
    import phase8_web as web
    import knowledge_web as knowledge
    import voice
    voice.install(web)

    state = APP / "private"
    state.mkdir(exist_ok=True)
    knowledge.INDEX = state / "knowledge.sqlite"
    knowledge.LIBRARIES = state / "libraries"
    def control():
        if sys.stdin.readline().strip() == "STOP":
            voice.shutdown()
            _thread.interrupt_main()

    Thread(target=control, daemon=True).start()
    try:
        web.serve(phase9=True, port=8801, api_keys=args.keys)
    except KeyboardInterrupt:
        pass
    finally:
        voice.shutdown()


if __name__ == "__main__":
    main()
