"""JSON tool adapter for the Pi desktop agent."""
import json
import subprocess
import sys
from pathlib import Path
from zipfile import ZipFile
from xml.etree import ElementTree as ET

import agent_trace
from agent_trace import span
from formats import editable_word, word_pdf
from glossary import lookup
from translator import LIMIT, W, ask, translate

def sample(path):
    if not path:
        return ""
    file=Path(path)
    if file.stat().st_size > LIMIT:
        raise ValueError("文件超过 15 MB。")
    if file.suffix.lower()==".pdf":
        import pdfplumber
        with pdfplumber.open(file) as pdf:
            pages=pdf.pages
            indices=sorted({0,len(pages)//2,len(pages)-1}) if pages else []
            return [((pages[i].extract_text() or "")[:800]) for i in indices]
    if file.suffix.lower()==".docx":
        with ZipFile(file) as package:
            if package.getinfo("word/document.xml").file_size > 80*1024**2:
                raise ValueError("文档解压后过大。")
            body=ET.fromstring(package.read("word/document.xml"))
            text=" ".join(t.text or "" for t in body.iter("{"+W+"}t"))
            return [text[:800],text[len(text)//2:len(text)//2+800],text[-800:]]
    return ""


def deliver(request, action, intent):
    target=intent.get("target")
    if action=="translate" and not target:
        return {"message":"你希望翻成哪种语言？"}
    if not request.get("source"):
        return {"message":"请附上要处理的 Word 或 PDF，我会继续刚才的要求。"}
    source=Path(request["source"])
    ext=source.suffix.lower().lstrip(".")
    if ext not in ("pdf","docx") or source.stat().st_size>LIMIT:
        raise ValueError("请使用 15 MB 以内的 Word（.docx）或 PDF。")
    fmt=(intent.get("format") or (ext if action=="translate" else "")).lower()
    fmt={"word":"docx"}.get(fmt,fmt)
    if fmt not in ("docx","pdf"):
        return {"message":"你希望输出 Word 还是 PDF？"}
    if action=="convert" and ext==fmt:
        return {"message":"原稿已经是所选格式。需要翻译时，请告诉我目标语言。"}
    translating=action=="translate"
    raw=source.read_bytes()
    scans=[]
    if ext=="pdf":
        with span("PDF → 可编辑 Word"):
            working,scans=editable_word(source,action=="translate")
    else:
        working=raw
    count=0
    media=False
    if translating:
        if not request["config"].get("model"):
            return {"message":"这项任务需要翻译。请先在右上角设置模型，再发送“重试”。"}
        working,count,media=translate(working,dict(request["config"],pipeline=True,target=target,glossary=intent.get("requirements",""),terms=request.get("terms",[])))
    output=Path(request["output"])
    output.mkdir(parents=True,exist_ok=True)
    destination=output/(source.stem+("-译稿" if translating else "-转换")+"."+fmt)
    quality = ""
    final_pdf = None
    if translating:
        with span("逐页验收译稿版面", "skill"):
            try:
                from layout_review import review
                final_pdf = word_pdf(working)
                source_pdf = raw if ext == "pdf" else word_pdf(raw)
                working, final_pdf, quality = review(working, source_pdf, request.get("visualConfig"), final_pdf)
            except (ImportError, ValueError, OSError, RuntimeError, subprocess.SubprocessError) as exc:
                quality = "版面验收未完成，当前结果需人工复核：" + str(exc)
    if fmt == "pdf":
        working = final_pdf if final_pdf is not None else word_pdf(working)
    with span("写入结果文件"):
        destination.write_bytes(working)
    if translating:
        message=f"已译为{target}，共校对 {count} 个段落。"
    else:
        message="格式转换完成，已保留原文。"
    message+= " 可打开 Word 结果继续编辑。" if fmt=="docx" else " 可打开 PDF 查看版面。"
    if action=="convert" and intent.get("reason"):
        message+=" "+str(intent["reason"])
    if ext=="pdf":
        message+=" PDF 版面经过重建，请对照原稿检查分栏、表格和分页。"
    if scans:
        message+=" 无文字层的页面已作为页面图片保留。"
    if media:
        message+=" 图片中的文字保留原样。"
    if quality:
        message += "\n" + quality
    return {"message":message,"document":str(destination)}



def invoke(name, request, args):
    if name == "sample":
        return sample(request.get("source"))
    if name == "model":
        return ask(request["config"], args["instructions"], args["history"])
    if name == "lookup_terms":
        return lookup(request.get("terms", []), args["text"], args["language"])
    if name in ("translate", "convert"):
        return deliver(request, name, args)
    raise ValueError("未知文档工具。")


if __name__ == "__main__":
    agent_trace.enabled = True
    try:
        request, args = json.load(sys.stdin)
        with span({"model":"识别文档需求","sample":"读取原文抽样","lookup_terms":"匹配自定义术语",
                   "translate":"翻译文档","convert":"转换文档格式"}[sys.argv[1]], "tool"):
            result = invoke(sys.argv[1], request, args)
        reply = {"result":result}
    except Exception as exc:
        reply = {"error":str(exc)}
    print(json.dumps(reply, ensure_ascii=False), flush=True)
