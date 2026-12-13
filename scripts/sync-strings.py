#!/usr/bin/env python3
"""Sync Resources/Localizable.xcstrings with the strings used in the source.

Usage (via `make strings`):
    scripts/sync-strings.py <dir-with-.stringsdata> [...]

The .stringsdata files come from the Swift compiler
(`-emit-localized-strings`), so keys carry the exact format specifiers
(%@, %lld …) that `String(localized:)` / SwiftUI use at runtime.

- new keys are added (marked "new", no translations yet),
- keys no longer used are removed,
- keys without letters (e.g. "%@ · %@") are marked shouldTranslate = false,
- prints every key that still lacks a translation (German, French, Spanish; exit code 1).

Xcode's `xcstringstool sync` marks all keys stale with compiler output,
hence this script.
"""
import glob, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "Resources", "Localizable.xcstrings")
LANGS = ["de", "fr", "es"]
SPEC = re.compile(r"%(?:\d+\$)?(?:lld|ld|d|@|lf|f|\.\d+f|u|llu)")


def used_keys(dirs):
    keys = set()
    for d in dirs:
        for f in glob.glob(os.path.join(d, "*.stringsdata")):
            data = json.load(open(f, encoding="utf-8"))
            for entries in data.get("tables", {}).values():
                keys.update(e["key"] for e in entries)
    return keys


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    keys = used_keys(sys.argv[1:])
    if not keys:
        sys.exit("no .stringsdata found — build with -emit-localized-strings first")
    cat = json.load(open(CATALOG, encoding="utf-8"))
    strings = cat["strings"]
    removed = [k for k in strings if k not in keys]
    for k in removed:
        del strings[k]
    added = []
    for k in keys - strings.keys():
        if not re.search(r"[^\W\d_]", SPEC.sub("", k)):
            strings[k] = {"shouldTranslate": False}
        else:
            strings[k] = {"extractionState": "new"}
            added.append(k)
    json.dump(cat, open(CATALOG, "w", encoding="utf-8"), ensure_ascii=False, indent=2, sort_keys=True)
    open(CATALOG, "a").write("\n")
    missing = sorted(
        k for k, v in strings.items()
        if v.get("shouldTranslate", True)
        and any(lang not in v.get("localizations", {}) for lang in LANGS))
    print(f"{len(strings)} keys, {len(added)} added, {len(removed)} removed, {len(missing)} untranslated")
    for k in missing:
        langs = [l for l in LANGS if l not in strings[k].get("localizations", {})]
        print("  untranslated (" + ", ".join(langs) + "):", repr(k))
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
