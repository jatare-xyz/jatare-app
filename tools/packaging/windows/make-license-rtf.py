#!/usr/bin/env python3
"""Конвертация LICENSE в RTF для экрана лицензии установщика Windows.

Экран EULA мастера WiX (WixUI_InstallDir) показывает лицензию из RTF-файла.
Этот скрипт превращает обычный текст `LICENSE` в минимальный RTF с русскими
символами (юникод-эскейпы \\uN?, чтобы файл оставался ASCII).

Готовый `license.rtf` закоммичен рядом; скрипт нужен, чтобы пересобрать его при
изменении `LICENSE` (его вызывает build-windows-installer.sh, если есть Python).

Использование:
    make-license-rtf.py --input LICENSE --output license.rtf
"""

import argparse
import re
import sys

# На Windows stdout по умолчанию в cp1252, и русский текст в print() падает с
# UnicodeEncodeError. Принудительно переводим потоки в UTF-8.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, ValueError):
        pass


def escape(text: str) -> str:
    out = []
    for ch in text:
        code = ord(ch)
        if ch in "\\{}":
            out.append("\\" + ch)
        elif code < 128:
            out.append(ch)
        elif code < 32768:
            out.append(f"\\u{code}?")
        else:
            out.append(f"\\u{code - 65536}?")
    return "".join(out)


def convert(text: str) -> str:
    paragraphs = [p.strip() for p in re.split(r"\n\s*\n", text.strip()) if p.strip()]
    lines = []
    for paragraph in paragraphs:
        raw = paragraph.split("\n")
        for index, line in enumerate(raw):
            suffix = "\\line" if index < len(raw) - 1 else "\\par"
            lines.append(escape(line.rstrip()) + suffix)

    header = (
        r"{\rtf1\ansi\ansicpg1251\deff0\uc1"
        r"{\fonttbl{\f0\fswiss\fcharset204 Calibri;}}"
        r"{\colortbl ;\red23\green23\blue28;}"
        r"\viewkind4\pard\cf1\f0\fs18 "
    )
    return header + "\n".join(lines) + "}\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--input", required=True, help="исходный текстовый LICENSE")
    parser.add_argument("--output", required=True, help="куда записать RTF")
    args = parser.parse_args()

    with open(args.input, encoding="utf-8") as handle:
        text = handle.read()
    with open(args.output, "w", encoding="ascii") as handle:
        handle.write(convert(text))
    print(f"   лицензия → {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
