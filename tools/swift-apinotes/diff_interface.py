#!/usr/bin/env python3
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

"""Compares the Swift interface of AppKit and Foundation which the importer makes on macOS (the real SDK) and on Linux
(ApeKitten's headers, API notes and overlay), as symbol graphs, and prints the members which differ per type.

    python3 -I tools/swift-apinotes/diff_interface.py [--output FILE] [--no-build] [--refresh-mac] [--list-missing]

macOS side: `xcrun swift-symbolgraph-extract -module-name AppKit ...` (cached in build/swift-apinotes-diff/mac).
Linux side: `make swift-symbolgraph` in the Swift container (docker/swift-dev.sh), which compiles the overlays with
-emit-symbol-graph (swift-symbolgraph-extract has no option for the Objective-C interop).

Only the part of the macOS interface which exists in ApeKitten is compared: the types of the Linux graph; the members of
those types which only macOS has are counted as missing (listed with --list-missing); the members which only Linux has are
counted as extra. The members are matched by the USR (c:objc(cs)NSView(im)addSubview:), else by the Swift path.
"""

import argparse
import glob
import json
import os
import re
import subprocess
import sys

MODULES = ("Foundation", "AppKit")

DROP_KEYWORDS = {"nonisolated", "final", "override", "required", "convenience", "open", "public", "mutating", "dynamic"}
SYNONYMS = [(r"\bCGFloat\b", "Double"), (r"\bCGRect\b", "NSRect"), (r"\bCGPoint\b", "NSPoint"), (r"\bCGSize\b", "NSSize"),
            (r"\bNSInteger\b", "Int"), (r"\bNSUInteger\b", "UInt")]


def load(directory, module):
    symbols = []
    for p in sorted(glob.glob(os.path.join(directory, module + ".symbols.json")) +
                    glob.glob(os.path.join(directory, module + "@*.symbols.json"))):
        with open(p) as f:
            d = json.load(f)
        symbols.extend(d["symbols"])
    return symbols


def signature(sym):
    """The declaration as text without attributes, parameter names which are not labels, and access/final keywords."""
    frags = sym.get("declarationFragments", [])
    out = []
    i = 0
    while i < len(frags):
        f = frags[i]
        k, s = f["kind"], f["spelling"]
        if k == "attribute":
            # "@", "MainActor", " " -> skipped together with the following blank
            i += 1
            while i < len(frags) and (frags[i]["kind"] in ("attribute",) or frags[i]["spelling"].strip() == ""):
                i += 1
            continue
        if k == "keyword" and s in DROP_KEYWORDS:
            i += 1
            if i < len(frags) and frags[i]["spelling"].strip() == "":
                i += 1
            continue
        if k == "internalParam":
            if out and out[-1] == " ":
                out.pop()
            i += 1
            continue
        out.append(s)
        i += 1
    text = re.sub(r"\s+", " ", "".join(out)).strip()
    # a "_" label followed by the removed internal name
    text = text.replace("_ :", "_:")
    for pat, rep in SYNONYMS:
        text = re.sub(pat, rep, text)
    return text


def strip_optionality(text):
    text = re.sub(r"(?<=[\w\]\)>])[?!]", "", text)
    return text.replace("Optional<", "<")


def strip_bridging(text):
    text = strip_optionality(text)
    prev = None
    while prev != text:
        prev = text
        text = re.sub(r"<[^<>]*>", "", text)
    text = re.sub(r"\[[^\[\]:]*\]", "NSArray", text)
    text = re.sub(r"\[[^\[\]]*:[^\[\]]*\]", "NSDictionary", text)
    for a, b in (("String", "NSString"), ("Date", "NSDate"), ("Data", "NSData"), ("URL", "NSURL"), ("Any", "AnyObject"),
                 ("ObjCBool", "Bool"), ("NSNSString", "NSString"), ("NSNSDate", "NSDate"), ("NSNSData", "NSData"),
                 ("NSNSURL", "NSURL"), ("AnyObjectObject", "AnyObject")):
        text = re.sub(r"\b" + a + r"\b", b, text)
    return text.replace("AnyObject Object", "AnyObject")


def kind_class(k):
    return {"swift.var": "swift.property", "swift.type.property": "swift.type.property"}.get(k, k)


def index(symbols):
    by_usr, by_path = {}, {}
    for s in symbols:
        usr = s["identifier"]["precise"]
        by_usr.setdefault(usr, s)
        by_path.setdefault((".".join(s["pathComponents"]), kind_class(s["kind"]["identifier"])), s)
    return by_usr, by_path


def compare(mac, linux):
    mu, mp = index(mac)
    types = {s["pathComponents"][0] for s in linux if len(s["pathComponents"]) == 1}
    result = {"diff": [], "extra": [], "missing": [], "same": 0, "matched": 0, "types": len(types), "linux": len(linux),
              "mac": len(mac)}
    used = set()
    for s in linux:
        path = ".".join(s["pathComponents"])
        m = mu.get(s["identifier"]["precise"]) or mp.get((path, kind_class(s["kind"]["identifier"])))
        if m is None:
            result["extra"].append((s["pathComponents"][0], path, signature(s)))
            continue
        used.add(m["identifier"]["precise"] + "|" + ".".join(m["pathComponents"]))
        result["matched"] += 1
        ls, ms = signature(s), signature(m)
        mpath = ".".join(m["pathComponents"])
        cats = []
        if mpath != path:
            cats.append("name")
        if kind_class(m["kind"]["identifier"]) != kind_class(s["kind"]["identifier"]):
            cats.append("kind")
        if ls != ms:
            if strip_optionality(ls) == strip_optionality(ms):
                cats.append("optionality")
            elif strip_bridging(ls) == strip_bridging(ms):
                cats.append("bridging")
            else:
                cats.append("type")
        if cats:
            result["diff"].append((s["pathComponents"][0], path, mpath, cats, ls, ms))
        else:
            result["same"] += 1
    for m in mac:
        pc = m["pathComponents"]
        if len(pc) > 1 and pc[0] in types and (m["identifier"]["precise"] + "|" + ".".join(pc)) not in used:
            # not matched by a Linux symbol: missing on Linux, unless the same path exists there with another USR
            result["missing"].append((pc[0], ".".join(pc), signature(m)))
    return result


def run(cmd, **kw):
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True, **kw)
    return r


def mac_graphs(repo, sdk, refresh):
    base = os.path.join(repo, "build", "swift-apinotes-diff", "mac")
    version = run(["xcrun", "--sdk", "macosx", "--show-sdk-version"]).stdout.strip()
    for m in MODULES:
        out = os.path.join(base, m)
        if refresh or not glob.glob(os.path.join(out, m + ".symbols.json")):
            os.makedirs(out, exist_ok=True)
            r = run(["xcrun", "swift-symbolgraph-extract", "-module-name", m, "-target", "arm64-apple-macosx" + version,
                     "-sdk", sdk, "-output-dir", out, "-minimum-access-level", "public"])
            if r.returncode != 0:
                sys.exit("swift-symbolgraph-extract failed:\n" + r.stdout[-2000:])
    return base


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--repo", default=os.path.normpath(os.path.join(here, "..", "..")))
    ap.add_argument("--sdk")
    ap.add_argument("--build-dir", default="build/swift-apple-gtk3", help="Linux build directory (as BUILD_DIR of make)")
    ap.add_argument("--no-build", action="store_true", help="use the Linux symbol graphs which are in the build directory")
    ap.add_argument("--refresh-mac", action="store_true", help="extract the macOS symbol graphs again")
    ap.add_argument("--list-missing", action="store_true", help="list the members which only macOS has")
    ap.add_argument("--output", help="also write the result to this file")
    args = ap.parse_args()
    repo = args.repo
    sdk = args.sdk or run(["xcrun", "--show-sdk-path"]).stdout.strip()

    if not args.no_build:
        r = run(["docker/swift-dev.sh", "exec", "make", "GTK=3", "RUNTIME=apple", "-j8", "BUILD_DIR=" + args.build_dir,
                 "swift-symbolgraph"], cwd=repo)
        if r.returncode != 0:
            sys.exit("make swift-symbolgraph failed:\n" + r.stdout[-3000:])
    mac_base = mac_graphs(repo, sdk, args.refresh_mac)
    linux_base = os.path.join(repo, args.build_dir, "swift", "symbolgraph")

    lines = []
    total = {"diff": 0, "extra": 0, "missing": 0, "same": 0, "matched": 0}
    cats = {}
    for m in MODULES:
        res = compare(load(os.path.join(mac_base, m), m), load(os.path.join(linux_base, m), m))
        lines.append("=== %s: %d symbols on macOS, %d on Linux, %d types on Linux ===" % (m, res["mac"], res["linux"],
                                                                                         res["types"]))
        per = {}
        for t, path, mpath, c, ls, ms in res["diff"]:
            per.setdefault(t, []).append((path, mpath, c, ls, ms))
            for x in c:
                cats[x] = cats.get(x, 0) + 1
        for t in sorted(per):
            lines.append("%s:" % t)
            for path, mpath, c, ls, ms in sorted(per[t]):
                lines.append("  [%s] %s" % (",".join(c), path if path == mpath else "%s (macOS: %s)" % (path, mpath)))
                lines.append("      linux: %s" % ls)
                lines.append("      macOS: %s" % ms)
        if args.list_missing:
            lines.append("--- only on macOS, in types which exist on Linux (%d)" % len(res["missing"]))
            for t, path, sig in sorted(res["missing"]):
                lines.append("  %s: %s" % (path, sig))
        lines.append("--- only on Linux (%d)" % len(res["extra"]))
        for t, path, sig in sorted(res["extra"]):
            lines.append("  %s: %s" % (path, sig))
        lines.append("%s summary: matched %d, identical %d, differing %d, missing on Linux %d, only on Linux %d" % (
            m, res["matched"], res["same"], len(res["diff"]), len(res["missing"]), len(res["extra"])))
        total["diff"] += len(res["diff"])
        total["extra"] += len(res["extra"])
        total["missing"] += len(res["missing"])
        total["same"] += res["same"]
        total["matched"] += res["matched"]
    lines.append("")
    lines.append("TOTAL: matched %d, identical %d, differing %d (%s), missing on Linux %d, only on Linux %d" % (
        total["matched"], total["same"], total["diff"], ", ".join("%s %d" % (k, v) for k, v in sorted(cats.items())),
        total["missing"], total["extra"]))
    text = "\n".join(lines) + "\n"
    if args.output:
        os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
        with open(args.output, "w") as f:
            f.write(text)
    print(text if len(text) < 20000 else "\n".join(l for l in lines if l.startswith(("===", "TOTAL")) or "summary" in l))


if __name__ == "__main__":
    main()
