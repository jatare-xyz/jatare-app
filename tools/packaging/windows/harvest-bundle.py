#!/usr/bin/env python3
"""Генерация WiX-фрагмента со списком файлов Windows-бандла.

Установщик (tools/packaging/windows/Product.wxs) не перечисляет файлы вручную —
их слишком много (бандл Flutter: exe, DLL плагинов, data/flutter_assets и т. д.).
Этот скрипт обходит каталог собранного бандла и создаёт WiX-фрагмент:

  * дерево <Directory> внутри каталога установки (APPFOLDER);
  * по одному <Component> на файл (с детерминированным GUID — uuid5, поэтому
    повторная сборка даёт те же идентификаторы, и MajorUpgrade/repair работают
    предсказуемо);
  * <ComponentGroup Id="AppFiles"> со ссылками на все компоненты.

Ключевой путь компонента — сам файл. Файлы, объявленные в Product.wxs явно
(helper службы), исключаются через --exclude.

Использование:
    harvest-bundle.py --source <каталог-бандла> --output <файл.wxs> \
        [--exclude jatare-helper.exe]
"""

import argparse
import fnmatch
import os
import sys
import uuid

# На Windows stdout/stderr по умолчанию в cp1252, и русский текст в print()
# падает с UnicodeEncodeError (в CI это ломало сборку MSI). Принудительно
# переводим потоки в UTF-8 с заменой непечатаемых символов.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, ValueError):
        pass

# Пространство имён для детерминированных GUID. Менять нельзя: от него зависят
# идентификаторы компонентов между сборками.
GUID_NAMESPACE = uuid.UUID("5bb9fdb5-b68e-40be-9c07-b1cd5f46fca8")


def component_guid(relpath: str) -> str:
    return str(uuid.uuid5(GUID_NAMESPACE, relpath.replace("\\", "/"))).upper()


def safe_id(prefix: str, relpath: str) -> str:
    """Короткий стабильный идентификатор WiX из относительного пути."""
    digest = uuid.uuid5(GUID_NAMESPACE, "id:" + relpath.replace("\\", "/")).hex
    return f"{prefix}{digest[:16]}"


def xml_escape(value: str) -> str:
    return (
        value.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


def collect(root: str, exclude: list[str]):
    """Возвращает {относительный каталог: [имена файлов]} для всего дерева.

    Шаблоны исключений проверяются и по относительному пути, и по имени файла,
    поэтому и `jatare-helper.exe`, и `*.pdb` работают как ожидается.
    """
    def skipped(relpath: str) -> bool:
        name = os.path.basename(relpath)
        return any(
            fnmatch.fnmatch(relpath, pattern) or fnmatch.fnmatch(name, pattern)
            for pattern in exclude
        )

    tree: dict[str, list[str]] = {}
    for dirpath, _dirnames, filenames in os.walk(root):
        rel = os.path.relpath(dirpath, root)
        rel = "" if rel == "." else rel.replace(os.sep, "/")
        keep = []
        for name in sorted(filenames):
            relpath = f"{rel}/{name}" if rel else name
            if skipped(relpath):
                continue
            keep.append(name)
        tree[rel] = keep
    return tree


def emit_directory(rel: str, tree: dict[str, list[str]], refs: list[str], out: list[str], indent: int) -> None:
    pad = "  " * indent
    children = sorted(d for d in tree if d != rel and os.path.dirname(d) == rel)
    files = tree.get(rel, [])

    for name in files:
        relpath = f"{rel}/{name}" if rel else name
        comp_id = safe_id("cmp_", relpath)
        refs.append(comp_id)
        out.append(f'{pad}<Component Id="{comp_id}" Guid="{component_guid(relpath)}">')
        out.append(
            f'{pad}  <File Id="{safe_id("fil_", relpath)}" '
            f'Name="{xml_escape(name)}" Source="$(var.SourceDir)\\{xml_escape(relpath.replace("/", chr(92)))}" KeyPath="yes" />'
        )
        out.append(f"{pad}</Component>")

    for child in children:
        out.append(f'{pad}<Directory Id="{safe_id("dir_", child)}" Name="{xml_escape(os.path.basename(child))}">')
        emit_directory(child, tree, refs, out, indent + 1)
        out.append(f"{pad}</Directory>")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--source", required=True, help="каталог собранного бандла")
    parser.add_argument("--output", required=True, help="куда записать WiX-фрагмент")
    parser.add_argument("--exclude", action="append", default=[], help="относительный путь, который пропустить")
    args = parser.parse_args()

    if not os.path.isdir(args.source):
        print(f"!! каталог бандла не найден: {args.source}", file=sys.stderr)
        return 1

    tree = collect(args.source, args.exclude)
    refs: list[str] = []
    body: list[str] = []
    emit_directory("", tree, refs, body, 3)

    # Корень include-файла обязан называться <Include> — иначе candle падает с
    # CNDL0048 («document element name 'Fragment' is invalid»). Внутри <Include>
    # лежит <Fragment> с деревом каталогов и списком компонент; директивой
    # <?include?> содержимое <Include> встраивается внутрь <Wix> Product.wxs.
    # XML-декларации нет: она допустима только в начале документа.
    lines = [
        "<!-- СГЕНЕРИРОВАНО harvest-bundle.py — не редактировать вручную. -->",
        "<Include>",
        "  <Fragment>",
        '    <DirectoryRef Id="APPFOLDER">',
        *body,
        "    </DirectoryRef>",
        '    <ComponentGroup Id="AppFiles">',
    ]
    lines += [f'      <ComponentRef Id="{ref}" />' for ref in refs]
    lines += ["    </ComponentGroup>", "  </Fragment>", "</Include>", ""]

    with open(args.output, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines))

    print(f"   файлов в бандле: {len(refs)} → {os.path.basename(args.output)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
