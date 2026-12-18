#!/usr/bin/env python3
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

"""Generates the API notes of ApeKitten's Foundation and AppKit for the Swift importer (see swift/README.md and
tools/swift-apinotes/README.md).

It reads the local Xcode SDK (headers and the .apinotes files of Foundation, AppKit and ObjectiveC), reads the headers
of ApeKitten the same way (clang -ast-dump), matches the declarations by name and selector, and writes only facts
(names, nullability, enum kinds): swift/modules/generated/<Module>.apinotes. The merged result of the generated file and
the hand-written swift/modules/<Module>.overrides.yaml is swift/modules/<Module>.apinotes (what clang reads).

    python3 -I tools/swift-apinotes/gen_apinotes.py            # everything (needs the SDK)
    python3 -I tools/swift-apinotes/gen_apinotes.py --merge    # only the merge (no SDK, no clang: what the Linux build can run)
    python3 -I tools/swift-apinotes/gen_apinotes.py --check    # exit 1 if the merged files are stale
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile

MODULES = ("Foundation", "AppKit")
SECTIONS = ("Classes", "Protocols", "Tags", "Typedefs", "Enumerators", "Globals", "Functions")

# ---------------------------------------------------------------------------------------------------------------------
# A small YAML reader for the subset of the API notes files (block mappings and sequences, flow sequences of scalars,
# quoted and plain scalars, comments). The Python standard library has no YAML.
# ---------------------------------------------------------------------------------------------------------------------


def _unquote(s):
    s = s.strip()
    if len(s) >= 2 and s[0] == "'" and s[-1] == "'":
        return s[1:-1].replace("''", "'")
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), s[1:-1])
    return s


def _strip_comment(s):
    quote = None
    for i, c in enumerate(s):
        if quote:
            if c == quote:
                quote = None
        elif c in "'\"" and (i == 0 or s[i - 1] in " [,"):
            quote = c
        elif c == "#" and (i == 0 or s[i - 1] in " \t"):
            return s[:i]
    return s


def _scalar(s):
    s = s.strip()
    if s.startswith("["):
        inner = s[1:s.rindex("]")]
        return [_scalar(x) for x in _split_flow(inner)] if inner.strip() else []
    if s[:1] in "'\"":
        return _unquote(s)
    if s == "true":
        return True
    if s == "false":
        return False
    if re.fullmatch(r"-?\d+", s):
        return int(s)
    return s


def _split_flow(s):
    items, cur, quote = [], "", None
    for c in s:
        if quote:
            cur += c
            if c == quote:
                quote = None
        elif c in "'\"":
            quote = c
            cur += c
        elif c == ",":
            items.append(cur)
            cur = ""
        else:
            cur += c
    if cur.strip():
        items.append(cur)
    return items


def parse_yaml(text):
    lines = []
    for raw in text.split("\n"):
        s = _strip_comment(raw.rstrip())
        if not s.strip() or s.strip() in ("---", "..."):
            continue
        lines.append([len(s) - len(s.lstrip(" ")), s.strip()])
    pos = [0]

    def block(indent):
        ind, text = lines[pos[0]]
        if text.startswith("- ") or text == "-":
            return seq(ind)
        return mapping(ind)

    def split_key(text):
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*):(?: +(.*))?$", text)
        return (m.group(1), m.group(2)) if m else (None, None)

    def mapping(indent):
        d = {}
        while pos[0] < len(lines) and lines[pos[0]][0] == indent:
            key, val = split_key(lines[pos[0]][1])
            if key is None:
                raise ValueError("cannot parse: %r" % lines[pos[0]][1])
            pos[0] += 1
            if val is None or val == "":
                if pos[0] < len(lines) and (lines[pos[0]][0] > indent or
                                            (lines[pos[0]][0] == indent and lines[pos[0]][1].startswith("- "))):
                    d[key] = block(lines[pos[0]][0])
                else:
                    d[key] = None
            else:
                d[key] = _scalar(val)
        return d

    def seq(indent):
        items = []
        while pos[0] < len(lines) and lines[pos[0]][0] == indent and (lines[pos[0]][1].startswith("- ") or
                                                                      lines[pos[0]][1] == "-"):
            text = lines[pos[0]][1]
            rest = text[1:].lstrip(" ")
            offset = len(text) - len(rest)
            if not rest:
                pos[0] += 1
                items.append(block(lines[pos[0]][0]))
                continue
            key, _ = split_key(rest)
            if key is None:
                pos[0] += 1
                items.append(_scalar(rest))
            else:
                lines[pos[0]] = [indent + offset, rest]
                items.append(mapping(indent + offset))
        return items

    if not lines:
        return {}
    return block(lines[0][0])


# ---------------------------------------------------------------------------------------------------------------------
# The YAML writer: fixed key order, sorted entries, so that the output is stable.
# ---------------------------------------------------------------------------------------------------------------------

KEY_ORDER = ["Name", "Selector", "MethodKind", "PropertyKind", "SwiftName", "SwiftPrivate", "Availability",
             "AvailabilityMsg", "EnumKind", "SwiftWrapper", "SwiftImportAsAccessors", "DesignatedInit", "Nullability",
             "NullabilityOfRet", "Methods", "Properties"]
KIND_ORDER = {"Class": 0, "Instance": 1}


def _q(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", v) and v not in ("true", "false", "null", "none"):
        return v
    return "'" + v.replace("'", "''") + "'"


def _entry_sort_key(e):
    return (e.get("Name", ""), KIND_ORDER.get(e.get("MethodKind", e.get("PropertyKind", "")), 2), e.get("Selector", ""))


def _emit_entry(e, indent, out):
    keys = [k for k in KEY_ORDER if k in e] + sorted(k for k in e if k not in KEY_ORDER)
    first = True
    for k in keys:
        v = e[k]
        pre = (" " * (indent - 2) + "- ") if first else " " * indent
        first = False
        if isinstance(v, list) and v and isinstance(v[0], dict):
            out.append("%s%s:" % (pre, k))
            for sub in sorted(v, key=_entry_sort_key):
                _emit_entry(sub, indent + 2, out)
        elif isinstance(v, list):
            out.append("%s%s: [ %s ]" % (pre, k, ", ".join(_q(x) for x in v)))
        else:
            out.append("%s%s: %s" % (pre, k, _q(v)))


def dump_yaml(doc, header):
    out = [header, "---", "Name: %s" % doc["Name"]]
    for sec in SECTIONS:
        entries = doc.get(sec)
        if not entries:
            continue
        out.append("%s:" % sec)
        for e in sorted(entries, key=_entry_sort_key):
            _emit_entry(e, 2, out)
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------------------------------------------------------------
# Merge: overrides win over the generated entries
# ---------------------------------------------------------------------------------------------------------------------


def _key(sec, e):
    if "Selector" in e:
        return ("m", e["Selector"], e.get("MethodKind", "Instance"))
    if sec == "Properties":
        return ("p", e["Name"], e.get("PropertyKind", "Instance"))
    return (e["Name"],)


def _merge_list(sec, base, ovr):
    index = {_key(sec, e): e for e in base}
    result = list(base)
    for o in ovr or []:
        k = _key(sec, o)
        if k in index:
            merged = _merge_entry(index[k], o)
            result[result.index(index[k])] = merged
            index[k] = merged
        else:
            result.append(dict(o))
            index[k] = result[-1]
    return [e for e in result if not e.get("Omit")]


def _merge_entry(base, o):
    m = dict(base)
    for k, v in o.items():
        if k in ("Methods", "Properties"):
            m[k] = _merge_list(k, base.get(k, []), v)
        elif k != "Omit":
            m[k] = v
        else:
            m["Omit"] = v
    for k in ("Methods", "Properties"):
        if k in m and not m[k]:
            del m[k]
    return m


def merge_docs(gen, ovr):
    doc = {"Name": gen["Name"]}
    for sec in SECTIONS:
        lst = _merge_list(sec, gen.get(sec) or [], (ovr or {}).get(sec) or [])
        if lst:
            doc[sec] = lst
    return doc


def merged_text(module, modules_dir):
    gen_path = os.path.join(modules_dir, "generated", module + ".apinotes")
    ovr_path = os.path.join(modules_dir, module + ".overrides.yaml")
    with open(gen_path) as f:
        gen = parse_yaml(f.read())
    ovr = {}
    if os.path.exists(ovr_path):
        with open(ovr_path) as f:
            ovr = parse_yaml(f.read())
    header = ("# Copyright (C) 2026 Oleksiy Yakovenko\n"
              "# Licensed under the MIT license, see the LICENSE file in the root of this repository.\n\n"
              "# GENERATED by tools/swift-apinotes/gen_apinotes.py: do not edit. It is swift/modules/generated/%s.apinotes\n"
              "# (names and nullability taken from the SDK headers) merged with swift/modules/%s.overrides.yaml (hand-written,\n"
              "# wins on a conflict). Edit the overrides and run `python3 -I tools/swift-apinotes/gen_apinotes.py --merge`.\n"
              "# clang finds this file because it is named like the module and lies next to swift/modules/module.modulemap." %
              (module, module))
    return dump_yaml(merge_docs(gen, ovr), header)


# ---------------------------------------------------------------------------------------------------------------------
# clang -ast-dump (text) reader
# ---------------------------------------------------------------------------------------------------------------------

NODE_RE = re.compile(r"^([ |`\-]*)([A-Za-z]+) 0x[0-9a-f]+ ?(.*)$")
SUPER_RE = re.compile(r"^([ |`\-]*)super ObjCInterface 0x[0-9a-f]+ '(\w+)'")
FILE_RE = re.compile(r"(?<![\w/.])(<[^<>']+>|[^\s<>,'\"]+?):\d+:\d+")
TYPE_RE = re.compile(r"'([^']*)'(?::'([^']*)')?")
NULL_KW = {"_Nonnull": "N", "__nonnull": "N", "_Nullable": "O", "__nullable": "O", "_Nullable_result": "O",
           "_Null_unspecified": "U", "__null_unspecified": "U"}
NULL_RE = re.compile(r"_Nonnull|_Nullable_result|_Nullable|_Null_unspecified|__nonnull|__nullable|__null_unspecified")


def strip_angles(t):
    out, depth = [], 0
    for c in t:
        if c == "<":
            depth += 1
        elif c == ">":
            depth -= 1
        elif depth == 0:
            out.append(c)
    return "".join(out)


def nullability_of(t):
    """N/O/U for the outermost pointer of the type, None when the type has no annotation."""
    t = strip_angles(t)
    i = t.find("(^")
    if i >= 0:
        j = t.index(")", i)
        m = NULL_RE.search(t[i:j])
        return NULL_KW[m.group(0)] if m else None
    found = NULL_RE.findall(t)
    return NULL_KW[found[-1]] if found else None


QUALIFIERS_RE = re.compile(r"\b(__strong|__weak|__unsafe_unretained|__autoreleasing|const|volatile|restrict|__kindof)\b")


def pointer_like(desugared):
    d = re.sub(r"\s+", " ", QUALIFIERS_RE.sub("", desugared)).strip()
    return "*" in d or "^" in d or d in ("id", "Class", "SEL", "instancetype") or d.startswith("id<") or \
        d.startswith("id ") or d.startswith("Class ") or d.startswith("instancetype")


class Typ:
    def __init__(self, text):
        m = TYPE_RE.search(text)
        self.spelled = m.group(1) if m else ""
        self.desugared = (m.group(2) or m.group(1)) if m else ""
        self.null = nullability_of(self.spelled) or nullability_of(self.desugared)
        self.ptr = pointer_like(self.desugared) or pointer_like(self.spelled)


class Member:
    def __init__(self, kind, name, is_class, typ, container):
        self.kind = kind          # "method" or "prop"
        self.name = name          # selector or property name
        self.is_class = is_class
        self.typ = typ            # return type of a method, type of a property
        self.params = []          # Typ of each parameter
        self.container = container
        self.swift_name = None
        self.swift_private = False
        self.unavailable = False
        self.designated = False
        self.implicit = False
        self.weak = False
        self.module = container.module


class Container:
    """An interface, a protocol, or a category (merged by the Iface that owns it)."""

    def __init__(self, kind, name, module):
        self.kind, self.name, self.module = kind, name, module
        self.swift_name = None
        self.swift_private = False
        self.members = {}

    def add(self, m):
        old = self.members.get((m.kind, m.is_class, m.name))
        if old is None or (old.implicit and not m.implicit):
            self.members[(m.kind, m.is_class, m.name)] = m


class Iface:
    def __init__(self, kind, name):
        self.kind, self.name = kind, name   # kind: "class" or "protocol"
        self.module = None
        self.sup = None
        self.protocols = []
        self.swift_name = None
        self.swift_private = False
        self.members = {}                  # (kind, is_class, name) -> Member
        self.has_def = False
        self.defined = False


class Enum:
    def __init__(self, name, module):
        self.name, self.module = name, module
        self.constants = []
        self.extensibility = None
        self.flag = False
        self.swift_name = None
        self.typ = ""


class Simple:
    def __init__(self, name, module):
        self.name, self.module = name, module
        self.swift_name = None
        self.swift_private = False
        self.wrapper = None
        self.typ = None
        self.params = []
        self.ret = None
        self.unavailable = False
        self.underlying = ""


class Headers:
    """What the dump of one translation unit says about the declarations of interest."""

    def __init__(self, module_of):
        self.module_of = module_of
        self.ifaces = {}       # (kind, name) -> Iface
        self.enums = {}        # name -> Enum
        self.loose = {}        # constant name -> module (constants of enums without a name)
        self.loose_enums = []  # (module, [constants])
        self.typedefs = {}
        self.globals = {}
        self.functions = {}
        self.enum_constants = {}  # constant name -> (enum name or None, Simple-like swift_name holder)

    def iface(self, kind, name):
        return self.ifaces.setdefault((kind, name), Iface(kind, name))


def read_dump(text, module_of):
    h = Headers(module_of)
    cur_file = ""
    stack = {}                       # depth -> object
    typs = []

    def mk(text):
        t = Typ(text)
        typs.append((t, cur_file))
        return t

    for line in text.split("\n"):
        q = line.find("'")
        head = line if q < 0 else line[:q]
        for m in FILE_RE.finditer(head):
            f = m.group(1)
            if f not in ("line", "col"):
                cur_file = f
        sm = SUPER_RE.match(line)
        if sm:
            parent = stack.get(len(sm.group(1)) // 2 - 1)
            owner = getattr(parent, "iface", None)
            if owner is not None:
                owner.sup = sm.group(2)
                owner.module = parent.module
            continue
        nm = NODE_RE.match(line)
        if not nm:
            continue
        depth = len(nm.group(1)) // 2
        kind, rest = nm.group(2), nm.group(3)
        parent = stack.get(depth - 1)
        for d in [d for d in stack if d >= depth]:
            del stack[d]
        module = module_of(cur_file)
        implicit = " implicit " in " " + head + " "
        if depth == 1:
            name = last_name(head)
            if kind in ("ObjCInterfaceDecl", "ObjCProtocolDecl") and not implicit:
                if name is None:
                    continue
                it = h.iface("class" if kind == "ObjCInterfaceDecl" else "protocol", name)
                c = Container(it.kind, name, module)
                c.iface = it
                if it.module is None:
                    it.module = module
                stack[depth] = c
            elif kind == "ObjCCategoryDecl":
                c = Container("category", name or "", module)
                c.iface = None
                stack[depth] = c
            elif kind == "EnumDecl":
                if name is not None:
                    e = h.enums.setdefault(name, Enum(name, module))
                    if module:
                        e.module = module
                    stack[depth] = e
                else:
                    e = Enum(None, module)
                    h.loose_enums.append(e)
                    stack[depth] = e
            elif kind == "TypedefDecl" and name:
                t = h.typedefs.setdefault(name, Simple(name, module))
                t.module = module
                stack[depth] = t
            elif kind == "VarDecl" and q >= 0 and name and (" extern" in line[q:] or " static" in line[q:]):
                g = h.globals.setdefault(name, Simple(name, module))
                g.module = module
                g.typ = mk(line[q:])
                stack[depth] = g
            elif kind == "FunctionDecl" and q >= 0 and name and not implicit and " static" not in line[q:] and \
                    " inline" not in line[q:]:
                f = h.functions.setdefault(name, Simple(name, module))
                f.module = module
                f.typ = mk(line[q:])
                f.params = []
                f.ret = function_return_nullability(line[q:])
                stack[depth] = f
            continue
        if parent is None:
            continue
        if kind == "ObjCMethodDecl" and isinstance(parent, Container):
            mm = re.search(r"\s([+-]) (\S+) '", head + "'")
            if not mm:
                continue
            m = Member("method", mm.group(2), mm.group(1) == "+", mk(line[q:]), parent)
            m.implicit = implicit    # the getter or setter of a property
            stack[depth] = m
            parent.add(m)
            add_to_iface(parent, m)
        elif kind == "ObjCPropertyDecl" and isinstance(parent, Container):
            name = last_name(head)
            tail = line[q:]
            if name is None:
                continue
            attrs = tail[tail.rfind("'") + 1:]
            m = Member("prop", name, bool(re.search(r"\bclass\b", attrs)), mk(tail), parent)
            m.weak = bool(re.search(r"\bweak\b", attrs))
            stack[depth] = m
            parent.add(m)
            add_to_iface(parent, m)
        elif kind == "ParmVarDecl":
            if isinstance(parent, (Member, Simple)):
                parent.params.append(mk(line[q:]) if q >= 0 else mk("''"))
        elif kind == "ObjCProtocol" and depth >= 2 and q >= 0:
            pn = TYPE_RE.search(line).group(1)
            if isinstance(parent, Container):
                if parent.iface is not None:
                    parent.iface.protocols.append(pn)
                else:
                    cat_add_protocol(h, parent, pn)
        elif kind == "ObjCInterface" and isinstance(parent, Container) and parent.kind == "category":
            cn = TYPE_RE.search(line).group(1)
            parent.iface = h.iface("class", cn)
            for m in list(parent.members.values()):
                add_to_iface(parent, m)
            if parent.iface.module is None:
                parent.iface.module = parent.module
            # members added after this line: handled by the check above (parent.iface is set now)
        elif kind == "EnumConstantDecl" and isinstance(parent, Enum):
            name = head.split()[-1]
            parent.constants.append(name)
            h.enum_constants[name] = parent
        elif kind.endswith("Attr"):
            apply_attr(h, parent, kind, line[len(nm.group(1)):], head)
    return h


def cat_add_protocol(h, cat, pn):
    pass


def last_name(head):
    """The name of a declaration: the last word before the type, None when the last word is a location."""
    words = head.split()
    if not words:
        return None
    w = words[-1]
    if w.endswith(">") or re.match(r"^(?:line|col):\d+", w) or re.search(r":\d+(?::\d+)?$", w):
        return None
    return w


def add_to_iface(container, member):
    it = container.iface
    if it is None:
        return
    old = it.members.get((member.kind, member.is_class, member.name))
    if old is None or (old.implicit and not member.implicit):
        it.members[(member.kind, member.is_class, member.name)] = member
    if it.kind == "protocol" and container.kind == "protocol":
        it.module = container.module


def function_return_nullability(t):
    m = TYPE_RE.search(t)
    s = m.group(1)
    if not s.endswith(")"):
        return None
    depth = 0
    for i in range(len(s) - 1, -1, -1):
        if s[i] == ")":
            depth += 1
        elif s[i] == "(":
            depth -= 1
            if depth == 0:
                return nullability_of(s[:i])
    return None


def apply_attr(h, owner, kind, line, head):
    am = re.search(r">\s+(.*)$", line)
    arg = am.group(1) if am else ""
    sn = re.match(r'"(.*)"', arg)
    if kind == "SwiftNameAttr" and sn:
        if hasattr(owner, "swift_name"):
            owner.swift_name = sn.group(1)
    elif kind == "SwiftPrivateAttr":
        if hasattr(owner, "swift_private"):
            owner.swift_private = True
    elif kind == "SwiftNewTypeAttr" and isinstance(owner, Simple):
        owner.wrapper = "struct" if "NK_Struct" in arg else "enum" if "NK_Enum" in arg else None
    elif kind == "EnumExtensibilityAttr" and isinstance(owner, Enum):
        if "Closed" in arg:
            owner.extensibility = "closed"
        elif "Open" in arg and owner.extensibility is None:
            owner.extensibility = "open"
        elif "Open" in arg:
            pass
    elif kind == "FlagEnumAttr" and isinstance(owner, Enum):
        owner.flag = True
    elif kind == "UnavailableAttr" and hasattr(owner, "unavailable"):
        owner.unavailable = True
    elif kind == "ObjCDesignatedInitializerAttr" and isinstance(owner, Member):
        owner.designated = True


# ---------------------------------------------------------------------------------------------------------------------
# Running clang
# ---------------------------------------------------------------------------------------------------------------------


def run(cmd, **kw):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True, **kw)


def sdk_default():
    return run(["xcrun", "--show-sdk-path"]).stdout.strip()


# The availability macros are emptied: a type which a macro qualifies (`@property (readonly) API_AVAILABLE(macos(10.11))
# NSView *view`) is dumped as `API_AVAILABLE NSView *` without the nullability that it has.
APPLE_PREFIX = """#include <os/availability.h>
#import <Foundation/NSObjCRuntime.h>
#undef API_AVAILABLE
#define API_AVAILABLE(...)
#undef API_DEPRECATED
#define API_DEPRECATED(...)
#undef API_DEPRECATED_WITH_REPLACEMENT
#define API_DEPRECATED_WITH_REPLACEMENT(...)
#undef API_UNAVAILABLE
#define API_UNAVAILABLE(...)
#undef NS_AVAILABLE
#define NS_AVAILABLE(...)
#undef NS_AVAILABLE_MAC
#define NS_AVAILABLE_MAC(...)
#undef NS_DEPRECATED
#define NS_DEPRECATED(...)
#undef NS_DEPRECATED_MAC
#define NS_DEPRECATED_MAC(...)
"""


def dump_apple(sdk, clang):
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "apple.m")
        with open(src, "w") as f:
            f.write(APPLE_PREFIX + "#import <Foundation/Foundation.h>\n#import <AppKit/AppKit.h>\n")
        r = run([clang, "-isysroot", sdk, "-fobjc-arc", "-fblocks", "-x", "objective-c", "-fsyntax-only", "-w",
                 "-Xclang", "-ast-dump", src])
    if "TranslationUnitDecl" not in r.stdout:
        sys.exit("clang failed on the SDK headers:\n" + r.stderr[-2000:])
    return r.stdout


def dump_ape(repo, clang):
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "ape.m")
        with open(src, "w") as f:
            f.write("#import <AppKit/AppKit.h>\n")
        r = run([clang, "-fsyntax-only", "-w", "-x", "objective-c", "-fobjc-arc", "-fblocks", "-Iruntime-apple",
                 "-IApeKitten", "-DCR_RUNTIME_APPLE=1", "-DOS_OBJECT_USE_OBJC=0", "-fobjc-runtime=macosx-10.12",
                 "-fno-constant-cfstrings", "-Xclang", "-ast-dump", src], cwd=repo)
    if "TranslationUnitDecl" not in r.stdout:
        sys.exit("clang failed on ApeKitten's headers:\n" + r.stderr[-2000:])
    return r.stdout


def apple_module_of(path):
    if "/AppKit.framework/" in path:
        return "AppKit"
    if "/Foundation.framework/" in path:
        return "Foundation"
    if "/usr/include/objc/" in path:
        return "ObjectiveC"
    return None


def ape_module_of(path):
    m = re.match(r"^(?:\./)?ApeKitten/(Foundation|AppKit)/", path)
    return m.group(1) if m else None


# ---------------------------------------------------------------------------------------------------------------------
# Notes of the SDK (Foundation.apinotes, AppKit.apinotes, ObjectiveC.apinotes)
# ---------------------------------------------------------------------------------------------------------------------


class AppleNotes:
    def __init__(self, files):
        self.sec = {s: {} for s in SECTIONS}
        for p in files:
            if not os.path.exists(p):
                continue
            with open(p) as f:
                doc = parse_yaml(f.read())
            for s in SECTIONS:
                for e in doc.get(s) or []:
                    cur = self.sec[s].setdefault(e["Name"], {"Name": e["Name"]})
                    for k, v in e.items():
                        if k in ("Methods", "Properties"):
                            tgt = cur.setdefault(k, {})
                            for x in v:
                                kk = (x.get("Selector") or x["Name"], x.get("MethodKind") or x.get("PropertyKind") or "Instance")
                                tgt.setdefault(kk, x)
                        else:
                            cur.setdefault(k, v)

    def entry(self, sec, name):
        return self.sec[sec].get(name)

    def member(self, sec, cname, key, kind):
        e = self.sec[sec].get(cname)
        if not e:
            return None
        return (e.get("Methods" if kind == "method" else "Properties") or {}).get(key)


def nulls_from_note(note, nparams):
    """(ret, [params]) of a note (Nullability, NullabilityOfRet, Parameters, ResultType); None where it says nothing."""
    ret, params = None, [None] * nparams
    if not note:
        return ret, params
    if note.get("NullabilityOfRet"):
        ret = note["NullabilityOfRet"]
    if note.get("ResultType"):
        ret = nullability_of(note["ResultType"]) or ret
    nl = note.get("Nullability")
    if isinstance(nl, list):
        for i, v in enumerate(nl[:nparams]):
            params[i] = v
    for p in note.get("Parameters") or []:
        i = p.get("Position", 0)
        if 0 <= i < nparams:
            if p.get("Nullability"):
                params[i] = p["Nullability"]
            elif p.get("Type"):
                params[i] = nullability_of(p["Type"]) or params[i]
    return ret, params


# ---------------------------------------------------------------------------------------------------------------------
# Matching and generating
# ---------------------------------------------------------------------------------------------------------------------


class Stats:
    def __init__(self):
        self.c = {}
        self.lists = {}

    def n(self, key, k=1):
        self.c[key] = self.c.get(key, 0) + k

    def add(self, key, item):
        self.lists.setdefault(key, []).append(item)


def swift_name_ok(kind, name, known, how):
    """Does the importer have a context to put the name in (an unknown context makes the note a warning or an error)?"""
    if "self:" in name or name.startswith(("getter:", "setter:")):
        return False
    if kind in ("Tags", "Typedefs", "Classes", "Protocols"):
        parts = name.split(".")
        return len(parts) == 1 or (len(parts) == 2 and parts[0] in known)
    if kind in ("Enumerators", "Globals"):
        parts = name.split(".")
        return len(parts) == 1 or (len(parts) == 2 and parts[0] in known)
    if kind == "Functions":
        return "." not in name.split("(")[0]
    return True


class Generator:
    def __init__(self, apple, ape, notes, stats):
        self.A, self.K, self.N, self.S = apple, ape, notes, stats
        self._chains = {}
        self.out = {m: {s: {} for s in SECTIONS} for m in MODULES}
        self.known = set()
        for (k, n), it in ape.ifaces.items():
            self.known.add(n)
        self.known.update(n for n in ape.enums)
        self.known.update(n for n in ape.typedefs)
        # the Swift names of the renamed classes (NSNumberFormatter is NumberFormatter: NumberFormatter.Style)
        for (k, n), it in ape.ifaces.items():
            sn = (notes.entry("Classes" if k == "class" else "Protocols", n) or {}).get("SwiftName")
            if sn and "." not in sn:
                self.known.add(sn)

    # --- lookup in Apple's declarations: the class, its categories, its superclasses, their protocols
    def chain(self, kind, name):
        key = (kind, name)
        if key not in self._chains:
            self._chains[key] = self._chain(kind, name)
        return self._chains[key]

    def _chain(self, kind, name):
        seen, order = set(), []

        def walk_proto(pn):
            if ("protocol", pn) in seen:
                return
            seen.add(("protocol", pn))
            it = self.A.ifaces.get(("protocol", pn))
            order.append(("protocols", pn))
            if it:
                for p in it.protocols:
                    walk_proto(p)

        if kind == "protocol":
            walk_proto(name)
            return order
        c = name
        while c and ("class", c) not in seen:
            seen.add(("class", c))
            order.append(("classes", c))
            it = self.A.ifaces.get(("class", c))
            if it:
                for p in it.protocols:
                    walk_proto(p)
            c = it.sup if it else None
        return order

    def find_member(self, kind, cname, key_kind, is_class, name):
        """The Apple Member (header) and the note for it, searching the chain; (member, note, owner name)."""
        member = note = None
        owner = None
        for sec, n in self.chain(kind, cname):
            nsec = "Classes" if sec == "classes" else "Protocols"
            it = self.A.ifaces.get(("class" if sec == "classes" else "protocol", n))
            if member is None and it:
                member = it.members.get((key_kind, is_class, name))
                if member:
                    owner = n
            if note is None:
                note = self.N.member(nsec, n, (name, "Class" if is_class else "Instance"), key_kind)
                if note and owner is None:
                    owner = n
        return member, note, owner

    def target(self, module, sec, name):
        d = self.out[module][sec]
        return d.setdefault(name, {"Name": name})

    def generate(self):
        S = self.S
        for (kind, name), it in sorted(self.K.ifaces.items()):
            if it.module not in MODULES:
                continue
            sec = "Classes" if kind == "class" else "Protocols"
            asec = "classes" if kind == "class" else "protocols"
            S.n("ape %s %s" % (it.module, kind))
            a = self.A.ifaces.get((kind, name))
            note = self.N.entry(sec, name)
            if not a and not note:
                S.add("unmatched ape %s" % kind, "%s (%s)" % (name, it.module))
                S.n("unmatched ape %s %s" % (it.module, kind))
                continue
            S.n("matched %s %s" % (it.module, kind))
            e = {}
            sn = (note or {}).get("SwiftName") or (a.swift_name if a else None)
            if sn and sn != name and swift_name_ok(sec, sn, self.known, "class"):
                e["SwiftName"] = sn
            elif sn and sn != name:
                S.n("swift_name dropped (no context)")
                S.add("swift_name dropped", "%s -> %s" % (name, sn))
            if note:
                for k in ("Availability", "AvailabilityMsg", "SwiftPrivate"):
                    if k in note:
                        e[k] = note[k]
            if a and a.swift_private:
                e["SwiftPrivate"] = True
            if e:
                self.target(it.module, sec, name).update(e)
            self.members_of(kind, name, it, sec)
        # apple-side coverage
        for (kind, name), a in sorted(self.A.ifaces.items()):
            if a.module not in MODULES or not a.members:
                continue
            if (kind, name) not in self.K.ifaces:
                S.n("apple %s %s unmatched" % (a.module, kind))
                S.add("apple %s only" % kind, "%s (%s, %d members)" % (name, a.module,
                                                                       sum(1 for x in a.members.values() if not x.implicit)))
        self.enums()
        self.typedefs()
        self.globals()
        self.functions()

    def members_of(self, kind, cname, it, sec):
        S = self.S
        for (mk, is_class, name), m in sorted(it.members.items()):
            if m.module not in MODULES or m.implicit:
                continue
            S.n("ape %s member" % m.module)
            am, note, owner = self.find_member(kind, cname, mk, is_class, name)
            fb = None
            if am is None and note is None:
                # a property in one header and getter/setter methods in the other
                if mk == "prop":
                    am, note, owner = self.find_member(kind, cname, "method", is_class, name)
                    fb = "prop-as-method"
                elif not m.params or (name.startswith("set") and len(m.params) == 1):
                    pn = name if not m.params else name[3:4].lower() + name[4:-1]
                    am, note, owner = self.find_member(kind, cname, "prop", is_class, pn)
                    fb = "method-as-prop"
            if am is None and note is None:
                S.n("unmatched ape %s member" % m.module)
                S.add("unmatched ape member", "%s %s%s (%s)" % (cname, "+" if is_class else "-", name, m.module))
                continue
            S.n("matched %s member" % m.module)
            if fb:
                S.n("matched via %s" % fb)
            if owner != cname:
                S.n("matched via inheritance or protocol")
            e = self.member_entry(mk, m, am, note, fb)
            if e:
                S.n("emitted %s member" % m.module)
                lst = self.target(m.module, sec, cname).setdefault("Methods" if mk == "method" else "Properties", [])
                lst.append(e)

    def member_entry(self, mk, m, am, note, fb):
        S = self.S
        e = {}
        note = note or {}
        kind = "Class" if m.is_class else "Instance"
        sn = note.get("SwiftName") or (am.swift_name if am else None)
        if mk == "method":
            e["Selector"] = m.name
            e["MethodKind"] = kind
            nparams = len(m.params)
            # nullability: header types first, then the notes
            ret = am.typ.null if am is not None else None
            ps = [None] * nparams
            if am is not None and am.kind == "method" and len(am.params) == nparams:
                ps = [p.null for p in am.params]
            elif am is not None and am.kind == "prop" and nparams == 1:
                ps = [am.typ.null]
            nr, np_ = nulls_from_note(note, nparams)
            ret = nr or ret
            ps = [np_[i] or ps[i] for i in range(nparams)]
            if m.typ.ptr and ret in ("N", "O", "U") and ret != "U":
                e["NullabilityOfRet"] = ret
            lst = [(ps[i] if m.params[i].ptr and ps[i] else ("U" if m.params[i].ptr else "S")) for i in range(nparams)]
            while lst and lst[-1] in ("U", "S"):
                lst.pop()
            if any(x in ("N", "O") for x in lst):
                e["Nullability"] = lst
            if note.get("DesignatedInit") or (am is not None and am.kind == "method" and am.designated):
                if m.name.startswith("init"):
                    e["DesignatedInit"] = True
        else:
            e["Name"] = m.name
            e["PropertyKind"] = kind
            n = am.typ.null if am is not None else None
            n = note.get("Nullability") if isinstance(note.get("Nullability"), str) else n
            if note.get("Type"):
                n = nullability_of(note["Type"]) or n
            if m.weak and n == "N":
                # clang rejects a weak property which is nonnull (it can become nil)
                S.n("weak ApeKitten property, Apple says nonnull: not emitted")
                S.add("weak property where Apple says nonnull", "%s" % m.name)
                n = None
            if m.typ.ptr and n in ("N", "O"):
                e["Nullability"] = n
            if note.get("SwiftImportAsAccessors"):
                e["SwiftImportAsAccessors"] = True
        if sn and swift_name_ok("Methods", sn, self.known, "member"):
            e["SwiftName"] = sn
        elif sn:
            S.n("swift_name dropped (no context)")
            S.add("swift_name dropped", "%s -> %s" % (m.name, sn))
        if note.get("SwiftPrivate") or (am is not None and am.swift_private):
            e["SwiftPrivate"] = True
        if note.get("Availability"):
            e["Availability"] = note["Availability"]
            if note.get("AvailabilityMsg"):
                e["AvailabilityMsg"] = note["AvailabilityMsg"]
        elif am is not None and am.unavailable and False:
            pass
        keys = set(e) - {"Selector", "MethodKind", "Name", "PropertyKind"}
        return e if keys else None

    def enums(self):
        S = self.S
        done = set()
        for name, e in sorted(self.K.enums.items()):
            if e.module not in MODULES:
                continue
            S.n("ape %s enum" % e.module)
            self.enum_one(name, e, "Tags")
        # the constants of all enums, named or not (notes of the SDK for the Enumerators)
        for cname, e in sorted(self.K.enum_constants.items()):
            if e.module in MODULES:
                self.enumerator(cname, e.module)
        for name, e in sorted(self.A.enums.items()):
            if e.module in MODULES and name not in self.K.enums:
                S.n("apple %s enum unmatched" % e.module)
                S.add("apple enum only", "%s (%s, %d constants)" % (name, e.module, len(e.constants)))

    def enum_kind_of(self, name, ae):
        note = self.N.entry("Tags", name)
        if note and note.get("EnumKind"):
            return note["EnumKind"]
        if ae is not None and ae.extensibility:
            if ae.extensibility == "closed":
                return "NSClosedEnum"
            return "NSOptions" if ae.flag else "NSEnum"
        return None

    def enum_one(self, name, e, sec):
        S = self.S
        ae = self.A.enums.get(name)
        note = self.N.entry("Tags", name)
        if ae is None and note is None:
            S.n("unmatched ape %s enum" % e.module)
            S.add("unmatched ape enum", "%s (%s)" % (name, e.module))
            return
        S.n("matched %s enum" % e.module)
        out = {}
        kind = self.enum_kind_of(name, ae)
        if kind:
            out["EnumKind"] = kind
        sn = (note or {}).get("SwiftName") or (ae.swift_name if ae else None)
        if sn and sn != name:
            if swift_name_ok("Tags", sn, self.known, "tag"):
                out["SwiftName"] = sn
            else:
                S.n("swift_name dropped (no context)")
                S.add("swift_name dropped", "%s -> %s" % (name, sn))
        if note and note.get("Availability"):
            out["Availability"] = note["Availability"]
        if out:
            S.n("emitted %s enum" % e.module)
            self.target(e.module, "Tags", name).update(out)
        if ae is not None:
            mine, theirs = set(e.constants), set(ae.constants)
            if mine - theirs:
                S.add("enum constants not in Apple's enum", "%s: %s" % (name, " ".join(sorted(mine - theirs))))
            if theirs - mine:
                S.n("apple enum constants missing", len(theirs - mine))

    def enumerator(self, cname, module):
        note = self.N.entry("Enumerators", cname)
        if not note:
            return
        out = {}
        sn = note.get("SwiftName")
        if sn and swift_name_ok("Enumerators", sn, self.known, "enumerator"):
            out["SwiftName"] = sn
        elif sn:
            self.S.n("swift_name dropped (no context)")
            self.S.add("swift_name dropped", "%s -> %s" % (cname, sn))
        if note.get("Availability"):
            out["Availability"] = note["Availability"]
        if out:
            self.S.n("emitted %s enumerator" % module)
            self.target(module, "Enumerators", cname).update(out)

    def typedefs(self):
        S = self.S
        for name, t in sorted(self.K.typedefs.items()):
            if t.module not in MODULES:
                continue
            if name in self.K.enums:
                continue   # an enum with this name: handled as a tag
            note = self.N.entry("Typedefs", name)
            at = self.A.typedefs.get(name)
            ae = self.A.enums.get(name)
            tag = self.N.entry("Tags", name)
            if note is None and (at is None or not at.wrapper):
                if tag is not None or ae is not None:
                    # an NS_ENUM/NS_OPTIONS type of Apple which ApeKitten declares as a typedef of an integer type
                    S.add("typedef where Apple has an enum (candidates for NS_ENUM/NS_OPTIONS in the headers)",
                          "%s (%s)" % (name, t.module))
                continue
            S.n("matched %s typedef" % t.module)
            out = {}
            wrapper = (note or {}).get("SwiftWrapper") or (at.wrapper if at else None)
            sn = (note or {}).get("SwiftName") or (at.swift_name if at else None) or (tag or {}).get("SwiftName")
            if wrapper in ("struct", "enum"):
                out["SwiftWrapper"] = wrapper
            if sn and sn != name and wrapper:
                if swift_name_ok("Typedefs", sn, self.known, "typedef"):
                    out["SwiftName"] = sn
                else:
                    S.n("swift_name dropped (no context)")
                    S.add("swift_name dropped", "%s -> %s" % (name, sn))
            if out:
                S.n("emitted %s typedef" % t.module)
                self.target(t.module, "Typedefs", name).update(out)
        for name, t in sorted(self.A.typedefs.items()):
            if t.module in MODULES and name not in self.K.typedefs and name not in self.K.enums:
                S.n("apple %s typedef unmatched" % t.module)

    def globals(self):
        S = self.S
        for name, g in sorted(self.K.globals.items()):
            if g.module not in MODULES:
                continue
            S.n("ape %s global" % g.module)
            ag = self.A.globals.get(name)
            note = self.N.entry("Globals", name)
            if ag is None and note is None:
                S.add("unmatched ape global", "%s (%s)" % (name, g.module))
                S.n("unmatched ape %s global" % g.module)
                continue
            S.n("matched %s global" % g.module)
            out = {}
            n = (note or {}).get("Nullability") or (ag.typ.null if ag is not None else None)
            if g.typ.ptr and n in ("N", "O"):
                out["Nullability"] = n
            sn = (note or {}).get("SwiftName") or (ag.swift_name if ag else None)
            if sn and sn != name:
                if swift_name_ok("Globals", sn, self.known, "global"):
                    out["SwiftName"] = sn
                else:
                    S.n("swift_name dropped (no context)")
                    S.add("swift_name dropped", "%s -> %s" % (name, sn))
            if note and note.get("Availability"):
                out["Availability"] = note["Availability"]
            if out:
                S.n("emitted %s global" % g.module)
                self.target(g.module, "Globals", name).update(out)
        for name, g in sorted(self.A.globals.items()):
            if g.module in MODULES and name not in self.K.globals:
                S.n("apple %s global unmatched" % g.module)

    def functions(self):
        S = self.S
        for name, f in sorted(self.K.functions.items()):
            if f.module not in MODULES:
                continue
            S.n("ape %s function" % f.module)
            af = self.A.functions.get(name)
            note = self.N.entry("Functions", name)
            if af is None and note is None:
                S.add("unmatched ape function", "%s (%s)" % (name, f.module))
                S.n("unmatched ape %s function" % f.module)
                continue
            S.n("matched %s function" % f.module)
            out = {}
            n = len(f.params)
            nr, np_ = nulls_from_note(note, n)
            ret = nr or (af.ret if af is not None else None)
            ps = [np_[i] or (af.params[i].null if af is not None and len(af.params) == n else None) for i in range(n)]
            lst = [(ps[i] if f.params[i].ptr and ps[i] else ("U" if f.params[i].ptr else "S")) for i in range(n)]
            while lst and lst[-1] in ("U", "S"):
                lst.pop()
            if any(x in ("N", "O") for x in lst):
                out["Nullability"] = lst
            if ret in ("N", "O"):
                out["NullabilityOfRet"] = ret
            sn = (note or {}).get("SwiftName") or (af.swift_name if af else None)
            if sn and sn != name:
                if swift_name_ok("Functions", sn, self.known, "function"):
                    out["SwiftName"] = sn
                else:
                    S.n("swift_name dropped (no context)")
                    S.add("swift_name dropped", "%s -> %s" % (name, sn))
            if note and note.get("Availability"):
                out["Availability"] = note["Availability"]
            if out:
                S.n("emitted %s function" % f.module)
                self.target(f.module, "Functions", name).update(out)

    def documents(self):
        docs = {}
        for m in MODULES:
            doc = {"Name": m}
            for sec in SECTIONS:
                entries = list(self.out[m][sec].values())
                if sec in ("Classes", "Protocols"):
                    entries = [e for e in entries if len(e) > 1 or e.get("Methods") or e.get("Properties")]
                else:
                    entries = [e for e in entries if len(e) > 1]
                if entries:
                    doc[sec] = entries
            docs[m] = doc
        return docs


def count_entries(doc):
    c = {}
    for sec in SECTIONS:
        c[sec] = len(doc.get(sec) or [])
    c["Methods"] = sum(len(e.get("Methods", [])) for s in ("Classes", "Protocols") for e in doc.get(s) or [])
    c["Properties"] = sum(len(e.get("Properties", [])) for s in ("Classes", "Protocols") for e in doc.get(s) or [])
    return c


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--repo", default=os.path.normpath(os.path.join(here, "..", "..")), help="ApeKitten checkout")
    ap.add_argument("--sdk", help="macOS SDK (default: xcrun --show-sdk-path)")
    ap.add_argument("--clang", default="clang")
    ap.add_argument("--modules-dir", help="default: <repo>/swift/modules")
    ap.add_argument("--report", help="file for the coverage report (default: <repo>/build/swift-apinotes-report.txt)")
    ap.add_argument("--merge", action="store_true", help="only merge generated/ and the overrides (no SDK needed)")
    ap.add_argument("--check", action="store_true", help="exit 1 if the merged files are not up to date")
    args = ap.parse_args()
    modules_dir = args.modules_dir or os.path.join(args.repo, "swift", "modules")

    if args.check or args.merge:
        bad = 0
        for m in MODULES:
            text = merged_text(m, modules_dir)
            path = os.path.join(modules_dir, m + ".apinotes")
            if args.check:
                if not os.path.exists(path) or open(path).read() != text:
                    print("stale: %s (run: python3 -I tools/swift-apinotes/gen_apinotes.py --merge)" % path)
                    bad = 1
            else:
                write_if_changed(path, text)
        sys.exit(bad)

    sdk = args.sdk or sdk_default()
    fw = os.path.join(sdk, "System", "Library", "Frameworks")
    apple = read_dump(dump_apple(sdk, args.clang), apple_module_of)
    ape = read_dump(dump_ape(args.repo, args.clang), ape_module_of)
    notes = AppleNotes([os.path.join(fw, "Foundation.framework", "Headers", "Foundation.apinotes"),
                        os.path.join(fw, "AppKit.framework", "Headers", "AppKit.apinotes"),
                        os.path.join(sdk, "usr", "include", "ObjectiveC.apinotes")])
    stats = Stats()
    gen = Generator(apple, ape, notes, stats)
    gen.generate()
    docs = gen.documents()
    for m in MODULES:
        header = ("# Copyright (C) 2026 Oleksiy Yakovenko\n"
                  "# Licensed under the MIT license, see the LICENSE file in the root of this repository.\n\n"
                  "# GENERATED by tools/swift-apinotes/gen_apinotes.py from the SDK headers and notes: do not edit.\n"
                  "# Names, nullability and enum kinds only (facts). The hand-written exceptions are in\n"
                  "# swift/modules/%s.overrides.yaml, the merged file is swift/modules/%s.apinotes." % (m, m))
        write_if_changed(os.path.join(modules_dir, "generated", m + ".apinotes"), dump_yaml(docs[m], header))
        write_if_changed(os.path.join(modules_dir, m + ".apinotes"), merged_text(m, modules_dir))
    report(args, apple, ape, stats, docs)


def write_if_changed(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path) and open(path).read() == text:
        return
    with open(path, "w") as f:
        f.write(text)


def report(args, apple, ape, stats, docs):
    lines = []
    c = stats.c

    def g(k):
        return c.get(k, 0)

    # Apple's totals per module (seen in the headers of the framework)
    for m in MODULES + ("ObjectiveC",):
        ac = sum(1 for (k, n), a in apple.ifaces.items() if a.module == m and k == "class")
        ap_ = sum(1 for (k, n), a in apple.ifaces.items() if a.module == m and k == "protocol")
        am = sum(1 for a in apple.ifaces.values() if a.module == m for x in a.members.values() if not x.implicit)
        ae = sum(1 for e in apple.enums.values() if e.module == m)
        lines.append("Apple %s: %d classes, %d protocols, %d members (methods+properties), %d named enums, "
                     "%d typedefs, %d globals, %d functions" % (
                         m, ac, ap_, am, ae, sum(1 for t in apple.typedefs.values() if t.module == m),
                         sum(1 for t in apple.globals.values() if t.module == m),
                         sum(1 for t in apple.functions.values() if t.module == m)))
    for m in MODULES:
        cnt = count_entries(docs[m])
        lines.append("")
        lines.append("== %s ==" % m)
        for kind in ("class", "protocol"):
            lines.append("ApeKitten %s: %d, matched with Apple: %d, unmatched: %d" % (
                "classes" if kind == "class" else "protocols", g("ape %s %s" % (m, kind)), g("matched %s %s" % (m, kind)), g("unmatched ape %s %s" % (m, kind))))
        lines.append("ApeKitten members (methods+properties) in the module: %d, matched: %d, unmatched: %d, emitted: %d" % (
            g("ape %s member" % m), g("matched %s member" % m), g("unmatched ape %s member" % m), g("emitted %s member" % m)))
        lines.append("ApeKitten named enums: %d, matched: %d, unmatched: %d, emitted (EnumKind/SwiftName): %d" % (
            g("ape %s enum" % m), g("matched %s enum" % m), g("unmatched ape %s enum" % m), g("emitted %s enum" % m)))
        lines.append("ApeKitten globals: %d, matched: %d, emitted: %d; functions: %d, matched: %d, emitted: %d; "
                     "typedefs emitted: %d; enumerators emitted: %d" % (
                         g("ape %s global" % m), g("matched %s global" % m), g("emitted %s global" % m),
                         g("ape %s function" % m), g("matched %s function" % m), g("emitted %s function" % m),
                         g("emitted %s typedef" % m), g("emitted %s enumerator" % m)))
        lines.append("Apple declarations without an ApeKitten counterpart: %d classes, %d protocols, %d enums, "
                     "%d typedefs, %d globals" % (
                         g("apple %s class unmatched" % m), g("apple %s protocol unmatched" % m),
                         g("apple %s enum unmatched" % m), g("apple %s typedef unmatched" % m),
                         g("apple %s global unmatched" % m)))
        lines.append("Output entries: " + ", ".join("%s %d" % (k, v) for k, v in cnt.items() if v))
    lines.append("")
    for k in ("matched via inheritance or protocol", "matched via prop-as-method", "matched via method-as-prop",
              "swift_name dropped (no context)", "apple enum constants missing"):
        lines.append("%s: %d" % (k, g(k)))
    # Apple members of matched classes which ApeKitten does not declare
    missing = 0
    detail = []
    for (kind, name), a in sorted(apple.ifaces.items()):
        k = ape.ifaces.get((kind, name))
        if not k or a.module not in MODULES:
            continue
        have = set((mk, ic, n) for (mk, ic, n) in k.members)
        names = set(n for (_, _, n) in have)
        real = [key for key, x in a.members.items() if not x.implicit]
        miss = [(mk, ic, n) for (mk, ic, n) in real if (mk, ic, n) not in have and n not in names]
        missing += len(miss)
        if miss:
            detail.append("%s %s (%s): %d of %d members not in ApeKitten" % (kind, name, a.module, len(miss), len(real)))
    lines.append("Apple members of matched classes and protocols which ApeKitten does not declare: %d" % missing)
    lines.append("")
    for key in sorted(stats.lists):
        lines.append("--- %s (%d)" % (key, len(stats.lists[key])))
        lines.extend("  " + x for x in sorted(stats.lists[key]))
    lines.append("--- Apple members missing per matched class (%d classes)" % len(detail))
    lines.extend("  " + x for x in detail)
    lines.append("--- Apple classes and protocols without an ApeKitten counterpart")
    path = args.report or os.path.join(args.repo, "build", "swift-apinotes-report.txt")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    print("\n".join(lines[:next(i for i, x in enumerate(lines) if x.startswith("---"))]))
    print("(full report: %s)" % path)


if __name__ == "__main__":
    main()
