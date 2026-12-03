"""Copy wheel-installed files, preserving their license notices and package data."""
from importlib.metadata import distribution
from pathlib import Path
import shutil
import sys
from packaging.requirements import Requirement

target = Path(sys.argv[1])
pending = ["pdfplumber", "python-docx"]
seen = set()
while pending:
    dist = distribution(pending.pop())
    name = dist.metadata["Name"].lower()
    if name in seen:
        continue
    seen.add(name)
    for entry in dist.files or []:
        if ".." in entry.parts or entry.is_absolute() or "__pycache__" in entry.parts:
            continue
        source = Path(dist.locate_file(entry))
        if source.is_file():
            dest = target / entry
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, dest)
    for spec in dist.requires or []:
        dep = Requirement(spec)
        if not dep.marker or dep.marker.evaluate():
            pending.append(dep.name)
