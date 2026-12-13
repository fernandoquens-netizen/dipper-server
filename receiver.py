from http.server import BaseHTTPRequestHandler, HTTPServer
import json, os, time

SAVE_DIR = "received"
os.makedirs(SAVE_DIR, exist_ok=True)
PORT = int(os.environ.get("PORT", 8000))

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        # health-проверка от Render
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.end_headers()
        self.wfile.write(b"alive")

    def do_POST(self):
        if self.path != "/api/sync":
            self.send_response(404)
            self.end_headers()
            return
        length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(length)
        try:
            data = json.loads(body)
            fname = time.strftime("%Y%m%d_%H%M%S") + ".json"
            path = os.path.join(SAVE_DIR, fname)
            with open(path, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)
            print(f"[OK] {time.strftime('%H:%M:%S')} от {self.client_address[0]} -> {path}")
            print("     total_opened:", data.get("log", {}).get("total_opened", "?"))
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"status":"ok"}')
        except Exception as e:
            print("[ОШИБКА]", e)
            self.send_response(400)
            self.end_headers()

    def log_message(self, *a):
        pass

print(f"Приёмник слушает порт {PORT} ...")
HTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
