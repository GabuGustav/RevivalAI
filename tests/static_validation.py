#!/usr/bin/env python3
"""Static structural checks for RevivalAI Squirrel source."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SOURCE = sorted(ROOT.glob("*.nut"))
errors = []

def check_delimiters(path: Path) -> None:
    text = path.read_text(encoding="utf-8-sig")
    stack = []
    pairs = {")": "(", "]": "[", "}": "{"}
    i, line, mode = 0, 1, "code"
    while i < len(text):
        c = text[i]
        n = text[i + 1] if i + 1 < len(text) else ""
        if c == "\n":
            line += 1
        if mode == "line":
            if c == "\n": mode = "code"
            i += 1
            continue
        if mode == "block":
            if c == "*" and n == "/": mode = "code"; i += 2
            else: i += 1
            continue
        if mode in ("string", "char"):
            if c == "\\": i += 2; continue
            if (mode == "string" and c == '"') or (mode == "char" and c == "'"): mode = "code"
            i += 1
            continue
        if c == "/" and n == "/": mode = "line"; i += 2; continue
        if c == "/" and n == "*": mode = "block"; i += 2; continue
        if c == '"': mode = "string"; i += 1; continue
        if c == "'": mode = "char"; i += 1; continue
        if c in "([{": stack.append((c, line))
        elif c in ")]}":
            if not stack or stack[-1][0] != pairs[c]:
                errors.append(f"{path.relative_to(ROOT)}:{line}: unexpected {c}")
                return
            stack.pop()
        i += 1
    if mode == "block": errors.append(f"{path.relative_to(ROOT)}: unterminated block comment")
    if mode in ("string", "char"): errors.append(f"{path.relative_to(ROOT)}: unterminated literal")
    if stack: errors.append(f"{path.relative_to(ROOT)}: unclosed delimiters {stack[-3:]}")

for source_file in SOURCE:
    check_delimiters(source_file)

main = (ROOT / "main.nut").read_text(encoding="utf-8-sig")
for dependency in re.findall(r'require\("([^"]+)"\)', main):
    if not (ROOT / dependency).is_file():
        errors.append(f"main.nut: missing required module {dependency}")
metadata = (ROOT / "info.nut").read_text(encoding="utf-8-sig")
if "RegisterAI(RevivalAI());" not in metadata:
    errors.append("info.nut: AI registration entry point missing")

if errors:
    print("\n".join(errors))
    sys.exit(1)
print(f"Static validation passed for {len(SOURCE)} Squirrel source files.")
