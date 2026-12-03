"""Start Pi in a cancellable process group, preserving the desktop JSON pipes."""
import os
import shutil
import sys
from pathlib import Path

if __name__ == "__main__":
    if os.getpgrp() != os.getpid():
        os.setpgid(0, 0)
    root = Path(__file__).resolve().parent
    runtime = root / "runtime"
    node = str(runtime / "node") if runtime.is_dir() and (runtime / "node").is_file() else None
    if not runtime.is_dir():
        node = shutil.which("node")
    if not node:
        print('{"error":"未找到文档 agent 的 Node.js 运行环境。"}', flush=True)
    else:
        os.execv(node, [node, str(root / "planner.mjs"), sys.executable])
