from pathlib import Path
import base64
import json
import os
import secrets
import threading
import signal
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from xml.parsers.expat import ExpatError
from zipfile import BadZipFile

from request_limits import REQUEST_TIMEOUT_SECONDS
from translator import LIMIT, preview_pair, translate

TOKEN = secrets.token_urlsafe(32)
SLOT = threading.BoundedSemaphore(1)


class Handler(BaseHTTPRequestHandler):
    timeout = REQUEST_TIMEOUT_SECONDS

    def send(self, status, data, mime):
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def reply(self, status, **values):
        self.send(status, json.dumps(values).encode(), "application/json")

    def local_host(self):
        port = self.server.server_port
        return self.headers.get("Host") in (f"127.0.0.1:{port}", f"localhost:{port}")

    def do_GET(self):
        if self.path != "/" or not self.local_host():
            return self.reply(404, error="页面不存在。")
        page = Path(__file__).with_name("index.html").read_text().replace("__SESSION_TOKEN__", TOKEN).replace("__TIMEOUT_MS__", str(REQUEST_TIMEOUT_SECONDS * 1000))
        self.send(200, page.encode(), "text/html; charset=utf-8")

    def do_POST(self):
        if self.path != "/translate" or not self.local_host() or self.headers.get("X-Session") != TOKEN:
            return self.reply(403, error="请刷新本地工作台。")
        if not SLOT.acquire(blocking=False):
            return self.reply(409, error="正在处理另一份文档，请稍后重试。")
        try:
            size = int(self.headers.get("Content-Length", 0))
            if not 0 < size <= LIMIT * 4 // 3 + 65536:
                raise ValueError("文件超过 15 MB 或请求无效。")
            payload = self.rfile.read(size)
            with subprocess.Popen([sys.executable, "-B", __file__, "--translate"], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, start_new_session=True) as worker:
                try:
                    output, _ = worker.communicate(payload, timeout=REQUEST_TIMEOUT_SECONDS)
                except subprocess.TimeoutExpired:
                    try:
                        os.killpg(worker.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    worker.communicate()
                    return self.reply(504, error=f"翻译请求已达到 {REQUEST_TIMEOUT_SECONDS} 秒上限。")
            if worker.returncode != 0:
                raise ValueError("未能处理此文档，请检查文件和模型配置。")
            status, values = json.loads(output)
            self.reply(status, **values)
        except (BadZipFile, ExpatError, KeyError, TypeError):
            self.reply(400, error="文件或请求格式无效，请选择未加密的 DOCX 文件。")
        except ValueError as exc:
            self.reply(400, error=str(exc))
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception:
            self.reply(500, error="未能处理此文档，请检查文件和模型配置。")
        finally:
            SLOT.release()


if __name__ == "__main__":
    if sys.argv[1:] == ["--translate"]:
        try:
            config = json.load(sys.stdin)
            raw = base64.b64decode(config.pop("file"), validate=True)
            if len(raw) > LIMIT or not all(isinstance(config.get(k), str) and config[k].strip() for k in ("model", "endpoint", "target")):
                raise ValueError("请检查文件大小、模型设置和目标语言。")
            result, count, media = translate(raw, config)
            reply = (200, dict(file=base64.b64encode(result).decode(), count=count, media=media,
                               previews=preview_pair(raw, result)))
        except (BadZipFile, ExpatError, KeyError, TypeError):
            reply = (400, {"error":"文件或请求格式无效，请选择未加密的 DOCX 文件。"})
        except ValueError as exc:
            reply = (400, {"error":str(exc)})
        print(json.dumps(reply))
        sys.exit(0)
    port = int(os.getenv("FANYI_PORT", "8765"))
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"Word 翻译工作台  http://127.0.0.1:{server.server_port}", flush=True)
    server.serve_forever()
