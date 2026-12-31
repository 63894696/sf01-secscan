#!/usr/bin/env python3
"""从 Echap stalkerware-indicators 同步名单到 rules/rules.json.

用法:
  tools/import-echap.py /path/to/stalkerware-indicators
  tools/import-echap.py /path/to/stalkerware-indicators --rules rules/rules.json
"""
import argparse
import csv
import json
import os
import sys
from datetime import date

try:
    import yaml
except ImportError:
    print("需要 PyYAML: python3 -m pip install --user pyyaml", file=sys.stderr)
    sys.exit(1)


def norm_cert(value):
    return str(value).strip().upper().replace(":", "").replace(" ", "")


def add_pkg(store, pkg, vendor, kind):
    pkg = str(pkg).strip()
    if not pkg:
        return
    old = store.get(pkg) or {"vendor": "", "type": ""}
    vendors = set()
    for part in [old.get("vendor", ""), vendor]:
        if part:
            for name in str(part).replace(";", "/").split("/"):
                name = name.strip()
                if name:
                    vendors.add(name)
    old["vendor"] = " / ".join(sorted(vendors))
    if not old.get("type"):
        old["type"] = kind
    elif kind and old.get("type") == "stalkerware" and kind == "watchware":
        old["type"] = kind
    store[pkg] = old


def add_cert(store, cert, vendor, kind):
    cert = norm_cert(cert)
    if not cert:
        return
    add_pkg(store, cert, vendor, kind)
    # store is a dict with same shape; caller passes cert store.


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("source", help="stalkerware-indicators 仓库目录")
    ap.add_argument("--rules", default="rules/rules.json", help="规则文件路径")
    args = ap.parse_args()

    src = args.source
    packages = {}
    certificates = {}

    for fn, fallback_type in [("ioc.yaml", "stalkerware"), ("watchware.yaml", "watchware")]:
        path = os.path.join(src, fn)
        if not os.path.isfile(path):
            continue
        with open(path, encoding="utf-8") as f:
            data = yaml.safe_load(f) or []
        for entry in data:
            vendor = entry.get("name") or ""
            if not vendor and entry.get("names"):
                vendor = entry["names"][0]
            kind = entry.get("type") or fallback_type
            for pkg in entry.get("packages") or []:
                add_pkg(packages, pkg, vendor, kind)
            for cert in entry.get("certificates") or []:
                add_pkg(certificates, cert, vendor, kind)

    samples_path = os.path.join(src, "samples.csv")
    if os.path.isfile(samples_path):
        with open(samples_path, newline="", encoding="utf-8-sig") as f:
            for row in csv.DictReader(f):
                app = (row.get("App") or "").strip()
                pkg = (row.get("Package Name") or "").strip()
                cert = (row.get("Certificate") or "").strip()
                if pkg and app and pkg not in packages:
                    add_pkg(packages, pkg, app, "stalkerware")
                if cert and app and norm_cert(cert) not in certificates:
                    add_pkg(certificates, cert, app, "stalkerware")

    # Re-key certificate store: cert keys must remain uppercase hashes.
    # add_pkg works on pkg keys; certificates already keyed by cert hash.

    rules_path = args.rules
    with open(rules_path, encoding="utf-8") as f:
        rules = json.load(f)

    rules["schema"] = 2
    rules["updated"] = str(date.today())
    rules["stalkerware"] = {
        "source": "Echap stalkerware-indicators",
        "url": "https://github.com/AssoEchap/stalkerware-indicators",
        "updated": str(date.today()),
        "note": "来自 Echap 社区维护的监控/间谍软件名单. 只覆盖已知名单, 未命中不代表安全.",
        "packages": packages,
        "certificates": certificates,
    }

    if "common" not in rules:
        rules["common"] = {}
    common = rules["common"]
    common.setdefault("homeWhitelist", rules["common"].get("homeWhitelist", []))
    common.setdefault("imeWhitelist", rules["common"].get("imeWhitelist", []))
    common["replacementGuide"] = [
        {"name": "F-Droid", "url": "https://f-droid.org/", "note": "开源应用目录, 只上架自由开源软件."},
        {"name": "GitHub Releases", "url": "https://github.com/amirzaidi/Launcher3/releases", "note": "开发者官方发布页, 优先官方仓库."},
        {"name": "Obtainium", "url": "https://f-droid.org/packages/dev.imranr.obtainium.fdroid/", "note": "从官方来源跟踪并更新应用."},
    ]
    common["replacements"] = [
        {"category": "桌面", "pkg": "fr.neamar.kiss", "name": "KISS Launcher", "source": "F-Droid", "url": "https://f-droid.org/packages/fr.neamar.kiss/"},
        {"category": "桌面", "pkg": "amirz.rootless.nexuslauncher", "name": "Rootless Pixel Launcher", "source": "GitHub Releases", "url": "https://github.com/amirzaidi/Launcher3/releases"},
        {"category": "文件管理", "pkg": "me.zhanghai.android.files", "name": "Material Files", "source": "F-Droid", "url": "https://f-droid.org/packages/me.zhanghai.android.files/"},
        {"category": "相册", "pkg": "org.fossify.gallery", "name": "Fossify Gallery", "source": "F-Droid", "url": "https://f-droid.org/packages/org.fossify.gallery/"},
        {"category": "记事", "pkg": "org.fossify.notes", "name": "Fossify Notes", "source": "F-Droid", "url": "https://f-droid.org/packages/org.fossify.notes/"},
        {"category": "音乐", "pkg": "org.fossify.musicplayer", "name": "Fossify Music Player", "source": "F-Droid", "url": "https://f-droid.org/packages/org.fossify.musicplayer/"},
        {"category": "日历", "pkg": "org.fossify.calendar", "name": "Fossify Calendar", "source": "F-Droid", "url": "https://f-droid.org/packages/org.fossify.calendar/"},
        {"category": "天气", "pkg": "org.breezyweather", "name": "Breezy Weather", "source": "F-Droid", "url": "https://f-droid.org/packages/org.breezyweather/"},
        {"category": "邮件", "pkg": "com.fsck.k9", "name": "Thunderbird / K-9 Mail", "source": "F-Droid", "url": "https://f-droid.org/packages/com.fsck.k9/"},
        {"category": "密码/验证码", "pkg": "com.beemdevelopment.aegis", "name": "Aegis Authenticator", "source": "F-Droid", "url": "https://f-droid.org/packages/com.beemdevelopment.aegis/"},
        {"category": "地图", "pkg": "app.organicmaps", "name": "Organic Maps", "source": "F-Droid", "url": "https://f-droid.org/packages/app.organicmaps/"},
        {"category": "应用获取", "pkg": "dev.imranr.obtainium.fdroid", "name": "Obtainium", "source": "F-Droid", "url": "https://f-droid.org/packages/dev.imranr.obtainium.fdroid/"},
    ]

    with open(rules_path, "w", encoding="utf-8") as f:
        json.dump(rules, f, ensure_ascii=False, indent=2)
        f.write("\n")

    print("已同步 Echap 名单: 包名 %d 条, 证书指纹 %d 条" % (len(packages), len(certificates)))


if __name__ == "__main__":
    main()