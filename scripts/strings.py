#!/usr/bin/env python3
"""Interface text for translation.

  scripts/strings.py extract   -> Localization/strings.json (every L("...") literal in Sources/MacApp, plus the
                                  run-time names listed in Localization/dynamic.json)
  scripts/strings.py build     -> Packaging/Localizations/<lang>.lproj/Localizable.strings from Localization/<lang>.json
  scripts/strings.py missing <lang>  -> English strings that <lang>.json lacks (as JSON, for translating)
"""
import json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOC = os.path.join(ROOT, "Localization")
OUT = os.path.join(ROOT, "Packaging", "Localizations")

def unescape(s):
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            if n == "n": out.append("\n"); i += 2; continue
            if n == "t": out.append("\t"); i += 2; continue
            if n == '"': out.append('"'); i += 2; continue
            if n == "\\": out.append("\\"); i += 2; continue
            if n == "'": out.append("'"); i += 2; continue
            if n == "u" and s[i + 2:i + 3] == "{":
                j = s.index("}", i)
                out.append(chr(int(s[i + 3:j], 16))); i = j + 1; continue
        out.append(c); i += 1
    return "".join(out)

LIT = re.compile(r'\bL\("((?:[^"\\]|\\.)*)"\)')

def extract():
    keys = set()
    src = os.path.join(ROOT, "Sources", "MacApp")
    for f in sorted(os.listdir(src)):
        if f.endswith(".swift") and not f.startswith("SelfTest") and f != "Snapshot.swift":
            for m in LIT.finditer(open(os.path.join(src, f), encoding="utf-8").read()):
                keys.add(unescape(m.group(1)))
    dyn = os.path.join(LOC, "dynamic.json")
    if os.path.exists(dyn):
        keys |= set(json.load(open(dyn, encoding="utf-8")))
    json.dump(sorted(keys), open(os.path.join(LOC, "strings.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=0)
    print(f"{len(keys)} strings")

def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")

PH = re.compile(r"%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h)?[@dDuUxXoOfeEgGcCsSpaA%]")

def placeholders(s):
    return [p for p in PH.findall(s) if p != "%%"]

def build():
    keys = json.load(open(os.path.join(LOC, "strings.json"), encoding="utf-8"))
    os.makedirs(OUT, exist_ok=True)
    langs = ["en"] + sorted(f[:-5] for f in os.listdir(LOC) if f.endswith(".json") and f not in ("strings.json", "dynamic.json"))
    for lang in langs:
        table = {k: k for k in keys} if lang == "en" else json.load(open(os.path.join(LOC, lang + ".json"), encoding="utf-8"))
        d = os.path.join(OUT, lang + ".lproj")
        os.makedirs(d, exist_ok=True)
        bad = [k for k in keys if k in table and placeholders(k) != placeholders(table[k])]
        if bad:
            sys.exit(f"{lang}: placeholders differ in {bad[:5]}")
        lines = [f'"{esc(k)}" = "{esc(table[k])}";' for k in keys if k in table]
        open(os.path.join(d, "Localizable.strings"), "w", encoding="utf-8").write("\n".join(lines) + "\n")
        print(f"{lang}: {len(lines)} of {len(keys)}")

def missing(lang):
    keys = json.load(open(os.path.join(LOC, "strings.json"), encoding="utf-8"))
    p = os.path.join(LOC, lang + ".json")
    table = json.load(open(p, encoding="utf-8")) if os.path.exists(p) else {}
    print(json.dumps([k for k in keys if k not in table], ensure_ascii=False, indent=0))

if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "extract"
    {"extract": extract, "build": build}.get(cmd, lambda: missing(sys.argv[2]))()
