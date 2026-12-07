"""Local HTTP test double for the Qwen connector. Does not load MLX."""
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer

MODEL_ID = "/tmp/model-fixture/Qwen3.5-9B-4bit"

class Fixture(BaseHTTPRequestHandler):
    def reply(self, payload):
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(payload).encode())

    def do_GET(self):
        if self.path == "/health":
            self.reply({"effective_context_limit": 262144})
            return
        if self.path != "/v1/models":
            self.send_error(404)
            return
        self.reply({"data": [{"id": "mlx-community/Qwen3.5-9B-MLX-4bit"}, {"id": MODEL_ID}]})

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path == "/v1/messages/count_tokens":
            if request["model"] != MODEL_ID or not request["system"] or request["messages"] != [
                {"role": "user", "content": "Describe un transistor."}
            ]:
                self.send_error(400)
                return
            self.reply({"input_tokens": 21})
            return
        if self.path != "/v1/chat/completions":
            self.send_error(404)
            return
        if request.get("model") != MODEL_ID:
            self.send_error(400)
            return
        if not request.get("stream") and request.get("response_format", {}).get("type") == "json_schema":
            prompt = request["messages"][-1]["content"].lower()
            action = "inspect" if "lee el esquema de moon" in prompt else "answer"
            if "555 astable" in prompt:
                actions = request["response_format"]["json_schema"]["schema"]["properties"]["action"]["enum"]
                if "create_555_astable" not in actions:
                    self.send_error(400)
                    return
                action = "create_555_astable"
            self.reply({"choices": [{"message": {"content": json.dumps({"action": action, "query": ""})}}]})
            return
        message = request["messages"][-1]
        if (not request.get("stream") or request.get("max_tokens") != 4096
                or message.get("role") != "user" or message.get("content") not in (
                    "Describe un transistor.", "Respuesta larga."
                )):
            self.send_error(400)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for delta, reason in [
            ({"reasoning": "contenido interno"}, None),
            ({"content": "Respuesta "}, None),
            ({"content": "verificada."}, None),
            ({}, "length" if message["content"] == "Respuesta larga." else "stop"),
        ]:
            payload = json.dumps({"choices": [{"delta": delta, "finish_reason": reason}]})
            self.wfile.write(f"data: {payload}\n\n".encode())
            self.wfile.flush()
        self.wfile.write(b'data: {"choices": [], "usage": {"total_tokens": 25}}\n\ndata: [DONE]\n\n')

if __name__ == "__main__":
    with HTTPServer(("127.0.0.1", int(os.environ.get("TORII_TEST_MLX_PORT", "18765"))), Fixture) as server:
        server.serve_forever()
