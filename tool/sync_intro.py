#!/usr/bin/env python3
"""把 content/intro.json 渲染进 README 的中文介绍块（单一事实来源）。

用法：python3 tool/sync_intro.py
README 中标记之间的内容会被整块替换，标记本身保留。
"""
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
INTRO = ROOT / "content" / "intro.json"
README = ROOT / "README.md"
START = "<!-- intro:zh:start -->"
END = "<!-- intro:zh:end -->"


def render(data: dict) -> str:
    lines = [f"**{data['tagline']}**", ""]
    for item in data["bullets"]:
        lines.append(f"- **{item['head']}**：{item['body']}")
    lines += ["", data["note"]]
    return "\n".join(lines)


def main() -> None:
    data = json.loads(INTRO.read_text(encoding="utf-8"))
    text = README.read_text(encoding="utf-8")
    if START not in text or END not in text:
        raise SystemExit(f"README 缺少标记 {START} / {END}")
    block = f"{START}\n{render(data)}\n{END}"
    text = re.sub(re.escape(START) + r".*?" + re.escape(END), block, text, flags=re.S)
    README.write_text(text, encoding="utf-8")
    print("README 中文介绍已同步自 content/intro.json")


if __name__ == "__main__":
    main()
