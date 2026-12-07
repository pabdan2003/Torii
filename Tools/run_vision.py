"""Prepare and serve Torii's bundled local MLX runtime."""
import hmac
import os
from pathlib import Path
import socket
import sys
from threading import Thread
from time import sleep

MODEL = "mlx-community/Qwen3.5-9B-4bit"
REVISION = "8b2b98c00a6b4d291155e4890773ca8f769aee53"
ROUTES = {("GET", "/v1/models"), ("GET", "/health"), ("POST", "/v1/chat/completions"),
          ("POST", "/v1/messages/count_tokens")}


def run(model, status, token, imported=False):
    if imported:
        if not (model / "config.json").is_file():
            raise ValueError("No se encontró la carpeta importada.")
    else:
        from huggingface_hub import snapshot_download

        required = ["config.json", "model.safetensors.index.json", "model-00001-of-00002.safetensors",
                    "model-00002-of-00002.safetensors", "tokenizer.json", "processor_config.json"]
        ready = model.with_name(model.name + ".ready")
        if not ready.is_file() or not all((model / name).is_file() for name in required):
            status.write_text("Descargando Qwen3.5‑9B (5,6 GiB)…")
            snapshot_download(repo_id=MODEL, revision=REVISION, local_dir=model,
                              allow_patterns=["*.json", "*.jinja", "*.safetensors"])
            ready.touch()
    status.write_text("Cargando el modelo en memoria…")
    os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["TRANSFORMERS_OFFLINE"] = "1"
    os.environ["MLX_TRUST_REMOTE_CODE"] = "false"

    os.environ["MLX_VLM_PRELOAD_MODEL"] = str(model)
    from mlx_vlm.server import app
    from starlette.responses import Response
    import uvicorn

    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    port = listener.getsockname()[1]
    endpoint = status.with_name("endpoint.pending")
    endpoint.write_text(str(port))
    endpoint.replace(status.with_name("endpoint"))

    @app.middleware("http")
    async def local_torii_requests(request, call_next):
        if request.headers.get("origin") is not None or request.headers.get("host") != f"127.0.0.1:{port}":
            return Response(status_code=403)
        provided = request.headers.get("authorization", "").encode()
        if not hmac.compare_digest(provided, b"Bearer " + token):
            return Response(status_code=401)
        if (request.method, request.url.path) not in ROUTES:
            return Response(status_code=404)
        return await call_next(request)

    uvicorn.Server(uvicorn.Config(app, access_log=False)).run(sockets=[listener])


if __name__ == "__main__":
    root = Path(sys.argv[1])
    token = os.environ.pop("TORII_MLX_TOKEN").encode()
    parent = os.getppid()

    def watch_parent():
        while os.getppid() == parent:
            sleep(2)
        os._exit(0)

    Thread(target=watch_parent, daemon=True).start()
    status = root / "status.txt"
    imported = sys.argv[2:] == ["--imported"]
    try:
        run(root / ("weights" if imported else "Qwen3.5-9B-4bit"), status, token, imported)
    except Exception:
        prefix = status.read_text() if status.exists() else ""
        message = ("No se completó la descarga de Qwen. Revisa la conexión y el espacio disponible."
                   if prefix.startswith("Descargando") else "MLX no pudo cargar Qwen en este Mac.")
        status.write_text(message)
        raise
