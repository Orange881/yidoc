---
name: translate-docx
description: 译稿的文档翻译技能，支持 Word 与 PDF、术语匹配、正文校对和页面验收。
---

# 译稿文档翻译

根据用户最新的语言、文件格式和术语要求处理当前附件。用户只要求转换格式时，直接使用本地转换工具。翻译时使用用户选择的模型，逐段核对源文，尤其注意否定词、专业名称、数字和单位。将译文写回对应的原文片段，保留粗体、链接和表格单元格的对应关系。

## 本包工具

| 工具 | 用途 |
|---|---|
| `scripts/translator.py` 的 `translate` | 输入 DOCX 字节和模型配置，分批翻译、校对并回填文字 |
| `scripts/glossary.py` 的 `lookup` | 按目标语言和原文查找适用的用户词条 |
| `scripts/formats.py` 的 `word_pdf` 和 `editable_word` | 用 LibreOffice 渲染 Word，或从有文字层的 PDF 重建可编辑 Word |
| `scripts/layout_review.py` 的 `review` | 检查渲染后的页面，试修可定位的排版问题并重新验收 |

版面验收应使用最终交付的内容。报告实际检查的页数、是否完成看图审校和仍待复核的位置。扫描页需要 OCR 时向用户说明。

桌面端由项目根目录的 `planner.mjs` 运行 Pi agent，通过 `scripts/document_tools.py` 执行文档工具。发布包提供 Python、Node.js、文档处理库和 LibreOffice，模型访问参数由调用方提供。
