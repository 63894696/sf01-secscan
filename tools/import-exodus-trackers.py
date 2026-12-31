#!/usr/bin/env python3
"""从 Exodus Privacy API 同步追踪器特征到 rules/rules.json.

数据来源: https://reports.exodus-privacy.eu.org/api/trackers
用法:
  curl -sS -o /tmp/exodus_trackers.json https://reports.exodus-privacy.eu.org/api/trackers
  tools/import-exodus-trackers.py /tmp/exodus_trackers.json
  tools/import-exodus-trackers.py https://reports.exodus-privacy.eu.org/api/trackers --rules rules/rules.json
"""
import argparse
import json
import sys
import urllib.request
from datetime import date


def load_source(src):
    if src.startswith("http://") or src.startswith("https://"):
        req = urllib.request.Request(src, headers={"User-Agent": "sf01-secscan-rules"})
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read().decode("utf-8"))
    with open(src, encoding="utf-8") as f:
        return json.load(f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("source", help="API JSON 文件路径或 URL")
    ap.add_argument("--rules", default="rules/rules.json", help="规则文件路径")
    args = ap.parse_args()

    data = load_source(args.source)
    trackers = data.get("trackers") or {}
    sigs = {}
    for t in trackers.values():
        code = (t.get("code_signature") or "").strip()
        if not code:
            continue
        name = (t.get("name") or "").strip()
        if not name:
            continue
        cats = [str(c) for c in (t.get("categories") or []) if c]
        old = sigs.get(name)
        if old:
            merged = sorted(set(old["categories"]) | set(cats))
            old["categories"] = merged
            if len(code) > len(old["code"]):
                old["code"] = code
        else:
            sigs[name] = {"categories": cats, "code": code}

    rules_path = args.rules
    with open(rules_path, encoding="utf-8") as f:
        rules = json.load(f)

    rules["updated"] = str(date.today())
    rules["trackers"] = {
        "source": "Exodus Privacy",
        "url": "https://reports.exodus-privacy.eu.org/api/trackers",
        "updated": str(date.today()),
        "note": "来自 Exodus Privacy 的追踪器代码特征. 命中表示应用内嵌对应 SDK, 不等于恶意. 特征中的 '.' 按分隔符匹配 '.' 或 '/'.",
        "signatures": dict(sorted(sigs.items(), key=lambda kv: kv[0].lower())),
    }

    with open(rules_path, "w", encoding="utf-8") as f:
        json.dump(rules, f, ensure_ascii=False, indent=2)
        f.write("\n")

    print("已同步 Exodus 追踪器特征: %d 个" % len(sigs))


if __name__ == "__main__":
    sys.exit(main())
