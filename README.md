# 译稿

macOS 桌面文档翻译工具。把 Word（.docx）或 PDF 拖进对话，输入“翻成英文 Word”或“转成 PDF”，完成后点击结果文件即可打开。每份原稿上限为 15 MiB。

## 使用

打开与 Mac 芯片匹配的 DMG，将「译稿」拖入「应用程序」。独立包自带运行环境。当前测试包未经 Apple 公证。

- **翻译**　在输入框下方选择模型，填写兼容 Chat Completions 的 API 地址、模型 ID 和 Key。可配置多组模型和密钥。密钥以可读取形式保存在当前 Mac 用户的偏好设置中。
- **格式转换**　明确的 Word/PDF 格式转换可在本机离线完成。PDF 转 Word 会重建版面，扫描件翻译前需先做 OCR。
- **术语与审校**　在「术语库」指定专业词汇译法。翻译后自动检查渲染版面；如需逐页看图，在模型设置中选择支持图片输入的审校模型。正文或页面图片会发送至相应的模型服务。

## 架构设计

```mermaid
flowchart LR
    UI["SwiftUI 桌面端"] -->|任务、对话历史、配置| Pi["Pi Agent · Node.js"]
    Pi -->|工具调用| Tools["Python 工具"]
    Tools -->|规划请求、翻译与校对| Model["所选模型服务"]
    Tools -->|读写与渲染| Files["Word / PDF · LibreOffice"]
    Tools -->|调试事件、结果路径| Pi
    Pi -->|状态与交付结果| UI
```

桌面端持有会话和附件，每次发送时启动一个可取消的任务进程。Pi 结合对话与原文抽样选择翻译、转换、查术语或追问。工具通过标准输入输出交换 JSON；界面根据实际事件显示进度，新消息可以打断当前任务。[桌面入口](Desktop.swift) · [Pi 调度](planner.mjs) · [工具入口](skills/translate-docx/scripts/document_tools.py)

翻译工具按 Word 段落和格式片段分批处理，将下一批翻译与上一批校对并行执行，再按原顺序写回。交付前渲染页面，检查文字裁切、重叠和分页变化；可定位的问题会尝试修复并复验。结果写入 `~/Library/Application Support/YiGao/Translations/`。[翻译技能](skills/translate-docx/SKILL.md) · [版面验收](skills/translate-docx/scripts/layout_review.py)

## 开发与打包

开发需要 Xcode 命令行工具、Node.js、带文档依赖的 Python 和 LibreOffice。安装依赖后运行桌面端：

```sh
npm ci --ignore-scripts
sh build-desktop.sh
YIGAO_PYTHON="$(command -v python3)" ./译稿.app/Contents/MacOS/YiGao
```

制作独立安装包时，用 `YIGAO_PYTHON_ROOT` 指定可迁移的 Python 安装目录，需含标准库、libpython、pdfplumber、python-docx 和 packaging；用 `YIGAO_OFFICE_APP` 指定 LibreOffice 应用（默认 `/Applications/LibreOffice.app`）。运行 `bash packaging/build-test-dmg.sh`，脚本会在隔离环境中自测，再将 DMG 和校验值写入 `dist/`。[打包脚本](packaging/build-test-dmg.sh)
