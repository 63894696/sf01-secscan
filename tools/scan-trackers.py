#!/usr/bin/env python3
"""按规则 trackers 特征扫描 APK 的 DEX 字符串.

用法:
  tools/scan-trackers.py rules/rules.json <pkg> <apk>
输出 (制表符分隔):
  <pkg>\t追踪器1 (类别), 追踪器2 (类别)
无命中时不输出.
"""
import json
import os
import subprocess
import sys
import tempfile
import zipfile


def build_literal_map(rules):
    """特征里的 '.' 按分隔符处理: 同时匹配 '.' 和 '/'."""
    sigs = (rules.get("trackers") or {}).get("signatures") or {}
    m = {}
    for name, o in sigs.items():
        cats = ", ".join(o.get("categories") or [])
        label = name + (" (" + cats + ")" if cats else "")
        for alt in (o.get("code") or "").split("|"):
            alt = alt.strip()
            if alt.startswith("."):
                alt = alt[1:]
            if len(alt) < 4:
                continue
            for lit in (alt, alt.replace(".", "/")):
                m.setdefault(lit, set()).add(label)
    return m


def scan_apk(path, lit_map):
    try:
        z = zipfile.ZipFile(path)
    except Exception:
        return []
    parts = []
    try:
        for n in z.namelist():
            if n.startswith("classes") and n.endswith(".dex"):
                parts.append(z.read(n))
    except Exception:
        return []
    finally:
        z.close()
    if not parts:
        return []
    fd, pat_path = tempfile.mkstemp(suffix=".txt")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write("\n".join(lit_map) + "\n")
        hits = set()
        for part in parts:
            p = subprocess.Popen(
                ["grep", "-a", "-F", "-o", "-f", pat_path],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
            )
            out, _ = p.communicate(part)
            for line in out.splitlines():
                for label in lit_map.get(line.decode("utf-8", "replace"), ()):
                    hits.add(label)
        return sorted(hits)
    finally:
        try:
            os.unlink(pat_path)
        except OSError:
            pass


def main():
    if len(sys.argv) < 4:
        print("用法: scan-trackers.py rules.json pkg apk", file=sys.stderr)
        return 2
    rules_path, pkg, apk = sys.argv[1], sys.argv[2], sys.argv[3]
    with open(rules_path, encoding="utf-8") as f:
        rules = json.load(f)
    hits = scan_apk(apk, build_literal_map(rules))
    if hits:
        print("%s\t%s" % (pkg, ", ".join(hits)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
