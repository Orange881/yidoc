"""Local PDF/Word conversion for the desktop worker."""
import io
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from request_limits import REQUEST_TIMEOUT_SECONDS


def word_pdf(data):
    office = Path(__file__).resolve().parents[3] / "runtime/LibreOffice.app/Contents/MacOS/soffice"
    if not office.is_file():
        deps = Path(sys.executable).parent.parent.parent
        office = deps / "native/libreoffice-headless/libreoffice/LibreOfficeDev.app/Contents/MacOS/soffice"
    if not office.is_file():
        office = Path("/Applications/LibreOffice.app/Contents/MacOS/soffice")
    if not office.is_file():
        raise ValueError("未找到 LibreOffice，请使用含运行环境的译稿独立版。")
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        source = root / "document.docx"
        source.write_bytes(data)
        env = {**os.environ, "TMPDIR": "/private/tmp"}
        fontconfig = office.parents[1] / "Resources/fontconfig/fonts.conf"
        if fontconfig.is_file():
            env["FONTCONFIG_FILE"] = str(fontconfig)
        subprocess.run([str(office), "-env:UserInstallation=" + (root / "profile").as_uri(),
                        "--headless", "--norestore", "--convert-to", "pdf", "--outdir", folder, str(source)],
                       capture_output=True, timeout=REQUEST_TIMEOUT_SECONDS, env=env)
        result = root / "document.pdf"
        if not result.is_file() or not result.read_bytes().startswith(b"%PDF"):
            raise ValueError("Word 导出 PDF 失败，请确认文件可以在 Word 中正常打开。")
        return result.read_bytes()


def editable_word(source, translating):
    import pdfplumber
    from docx import Document
    from docx.shared import Pt
    from docx.enum.section import WD_SECTION
    doc = Document()
    scans = []
    with pdfplumber.open(source) as pdf:
        for number, page in enumerate(pdf.pages, 1):
            section = doc.sections[0] if number == 1 else doc.add_section(WD_SECTION.NEW_PAGE)
            section.page_width, section.page_height = Pt(page.width), Pt(page.height)
            section.left_margin = section.right_margin = Pt(28)
            section.top_margin = section.bottom_margin = Pt(28)
            width = max(page.width-56, 1)
            def picture(crop, size):
                stream = io.BytesIO()
                crop.to_image(resolution=130).original.save(stream, "PNG")
                stream.seek(0)
                doc.add_picture(stream, width=Pt(min(size,width)))
            if not any(c.get("text","").strip() for c in page.chars):
                if translating:
                    raise ValueError(f"PDF 第 {number} 页没有可提取文字；请先做 OCR，再提交翻译。")
                picture(page, width); scans.append(number)
                continue
            tables = page.find_tables()
            def in_table(char):
                x = (char["x0"]+char["x1"])/2
                y = (char["top"]+char["bottom"])/2
                return any(t.bbox[0]<=x<=t.bbox[2] and t.bbox[1]<=y<=t.bbox[3] for t in tables)
            remaining = page.filter(lambda obj: obj["object_type"]!="char" or not in_table(obj))
            items = [(line["top"],line["x0"],"line",line) for line in remaining.extract_text_lines()]
            items.extend((t.bbox[1],t.bbox[0],"table",t) for t in tables)
            items.extend((im["top"],im["x0"],"image",im) for im in page.images)
            for _,__,kind,value in sorted(items,key=lambda entry:entry[:2]):
                if kind=="table":
                    rows=value.extract()
                    table=doc.add_table(rows=0,cols=len(rows[0]))
                    table.style="Table Grid"
                    for row in rows:
                        for cell,text in zip(table.add_row().cells,row):
                            cell.text=text or ""
                elif kind=="image":
                    box=(max(page.bbox[0],value["x0"]),max(page.bbox[1],value["top"]),
                         min(page.bbox[2],value["x1"]),min(page.bbox[3],value["bottom"]))
                    if box[2]>box[0] and box[3]>box[1]:
                        picture(page.crop(box),box[2]-box[0])
                else:
                    p=doc.add_paragraph()
                    p.paragraph_format.space_after=Pt(0)
                    run=p.add_run(value["text"])
                    chars=value.get("chars") or []
                    if chars:
                        run.font.size=Pt(max(5,min(72,chars[0]["size"])))
                        run.bold="bold" in chars[0]["fontname"].lower()
            page.close()
    result=io.BytesIO()
    doc.save(result)
    return result.getvalue(), scans
