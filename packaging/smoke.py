"""Exercise the bundled worker with only the operating system's default PATH."""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

from docx import Document
import pdfplumber

resources = Path(sys.argv[1]).resolve() / "Contents/Resources"
from http.server import BaseHTTPRequestHandler, HTTPServer
from threading import Thread
sys.path.insert(0, str(resources))
from translator import preview_pair

with tempfile.TemporaryDirectory() as folder:
    test = Path(folder)
    source = test / "sample.docx"
    doc = Document()
    doc.add_paragraph("Local document 2500")
    doc.save(source)

    def job(source, command, config=None):
        payload = dict(source=str(source), output=str(test/"output"), config=config or {},
                       messages=[dict(role="user", text=command)])
        run = subprocess.run([sys.executable, "-B", str(resources/"desktop_worker.py")],
                             input=json.dumps(payload), capture_output=True, text=True, check=True)
        answer = json.loads(run.stdout.splitlines()[-1])
        if "document" not in answer:
            raise RuntimeError(answer)
        return Path(answer["document"])

    pdf = job(source, "把 Word 转成 PDF")
    with pdfplumber.open(pdf) as document:
        assert "2500" in document.pages[0].extract_text()
    word = job(pdf, "把 PDF 转成 Word")
    assert "2500" in " ".join(p.text for p in Document(word).paragraphs)
    assert len(preview_pair(source.read_bytes(),word.read_bytes()) or []) == 2
    calls = []
    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *args): pass
        def do_POST(self):
            wire = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            data = json.loads(wire["messages"][1]["content"])
            if isinstance(data, list):
                if any(m["role"] == "toolResult" for m in data):
                    calls.append("plan")
                    result = dict(action="translate", target="中文", format="docx")
                else:
                    calls.append("lookup")
                    result = dict(action="lookup_terms",text="Local document",language="中文")
            else:
                calls.append("proof" if "draft" in data else "draft")
                result = [["本地文档 2500" for part in row] for row in data["paragraphs"]]
            body = json.dumps({"choices":[{"message":{"content":json.dumps(result)}}]}).encode()
            self.send_response(200)
            self.send_header("Content-Length",str(len(body)))
            self.end_headers()
            self.wfile.write(body)
    with HTTPServer(("127.0.0.1",0),Fixture) as server:
        Thread(target=server.serve_forever,daemon=True).start()
        try:
            result = job(pdf,"请把附件翻成中文 Word",dict(model="fixture",endpoint=f"http://127.0.0.1:{server.server_port}/v1"))
        finally:
            server.shutdown()
    assert calls == ["lookup","plan","draft","proof"], calls
    assert "本地文档 2500" in " ".join(p.text for p in Document(result).paragraphs)
    print("Pi glossary, translation, proofreading and offline conversion passed.",flush=True)
