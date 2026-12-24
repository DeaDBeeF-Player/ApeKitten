#!/usr/bin/env python3
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

"""Makes ApeKitten's Foundation and AppKit headers carry the annotations of Apple's headers (see
tools/swift-headers/README.md and docs/SWIFT.md).

It reads the local Xcode SDK (the headers and the .apinotes files of Foundation, AppKit and ObjectiveC with
`clang -ast-dump`), reads ApeKitten's headers the same way (the dump has the source range of every declaration),
matches the declarations by class and selector / property / enum / global / function name, and EDITS ApeKitten's
headers in place: NS_ASSUME_NONNULL_BEGIN/END, nullable/null_unspecified, NS_SWIFT_NAME, NS_REFINED_FOR_SWIFT,
NS_SWIFT_UNAVAILABLE, NS_DESIGNATED_INITIALIZER, getter=isFoo, NS_ENUM/NS_OPTIONS/NS_CLOSED_ENUM, NS_TYPED_ENUM. Only
metadata is copied: no text, no comment of Apple's headers. The run is idempotent: on annotated headers it changes
nothing (or corrects what differs from Apple's). It writes build/swift-headers-report.txt (what ApeKitten has and
Apple does not, and where the signature differs from Apple's).

    python3 -I tools/swift-headers/annotate_headers.py           # annotate (needs macOS, Xcode, clang)
    python3 -I tools/swift-headers/annotate_headers.py --check   # change nothing, exit 1 if a header would change
"""

import argparse
import glob
import os
import re
import subprocess
import sys
import tempfile

MODULES = ("Foundation", "AppKit")
SECTIONS = ("Classes", "Protocols", "Tags", "Typedefs", "Enumerators", "Globals", "Functions")
NOT_API = ("_CRAppKitInternal.h", "CRCassowary.h")      # headers of ApeKitten which are no Apple API

# ---------------------------------------------------------------------------------------------------------------------
# A small YAML reader for the subset of the API notes files of the SDK (block mappings and sequences, flow sequences of
# scalars, quoted and plain scalars, comments). The Python standard library has no YAML.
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
# clang -ast-dump (text) reader. The text dump is used, not the JSON one: only the text dump prints the argument of
# swift_name and the enum extensibility. Every declaration has its source location (file, line, column).
# ---------------------------------------------------------------------------------------------------------------------

NODE_RE = re.compile(r"^([ |`\-]*)([A-Za-z]+) 0x[0-9a-f]+ ?(.*)$")
SUPER_RE = re.compile(r"^([ |`\-]*)super ObjCInterface 0x[0-9a-f]+ '(\w+)'")
ACC_RE = re.compile(r"^([ |`\-]*)(getter|setter) ObjCMethod 0x[0-9a-f]+ '([^']*)'")
LOC_RE = re.compile(r"line:(\d+):(\d+)|col:(\d+)|(<[^>]*>|[^\s<>,:=]+):(\d+):(\d+)")
TYPE_RE = re.compile(r"'([^']*)'(?::'([^']*)')?")
NULL_KW = {"_Nonnull": "N", "__nonnull": "N", "_Nullable": "O", "__nullable": "O", "_Nullable_result": "O",
           "_Null_unspecified": "U", "__null_unspecified": "U"}
NULL_RE = re.compile(r"_Nonnull|_Nullable_result|_Nullable|_Null_unspecified|__nonnull|__nullable|__null_unspecified")
# the spellings of the nullability in the text of a header
NULL_TEXT_RE = re.compile(r"\b(?:nullable_result|nullable|nonnull|null_unspecified|null_resettable|_Nonnull|"
                          r"_Nullable_result|_Nullable|_Null_unspecified|__nonnull|__nullable|__null_unspecified)\b")
KEYWORD = {"N": "nonnull", "O": "nullable", "U": "null_unspecified"}
UNDERSCORE = {"N": "_Nonnull", "O": "_Nullable", "U": "_Null_unspecified"}
SCALAR = {"S": "U", "Scalar": "U"}      # further names of U in the API notes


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


QUALIFIERS_RE = re.compile(r"\b(__strong|__weak|__unsafe_unretained|__autoreleasing|volatile|restrict|__kindof)\b")


def pointer_like(desugared):
    d = re.sub(r"\s+", " ", QUALIFIERS_RE.sub("", desugared)).strip()
    return "*" in d or "^" in d or d in ("id", "Class", "SEL", "instancetype") or d.startswith("id<") or \
        d.startswith("id ") or d.startswith("Class ") or d.startswith("instancetype")


def norm_type(t):
    """A spelled type without nullability, ownership qualifiers and generic arguments, to compare signatures."""
    t = strip_angles_keep_id(t)
    t = NULL_RE.sub("", QUALIFIERS_RE.sub("", t))
    t = re.sub(r"\s+", " ", t).strip()
    return re.sub(r"\s*\*\s*", " *", t).replace("* *", "**").strip()


def strip_angles_keep_id(t):
    """Removes the generic arguments of a class (NSArray<X *> *), keeps the protocol list of `id<P>`."""
    out, depth, i = [], 0, 0
    while i < len(t):
        c = t[i]
        if c == "<" and not re.search(r"\bid\s*$", "".join(out)):
            depth += 1
        elif c == ">" and depth:
            depth -= 1
        elif depth == 0:
            out.append(c)
        i += 1
    return "".join(out)


TYPE_PARAMS = set()      # the names of the generic parameters (ObjectType, KeyType) seen in the dumps: they are pointers


def pointer_token_re():
    """A `*`, or the name of a pointer type (`id`, `ObjectType`) which is the innermost pointer of the type; followed
    by its nullability keyword, if any (group 1)."""
    names = ["id", "Class", "SEL"] + sorted(TYPE_PARAMS)
    return re.compile(r"(?:\b(?:%s)\b|\*)\s*(%s)?" % ("|".join(names), NULL_RE.pattern))


def pointer_levels(spelled):
    """The nullability (N/O/U/None) of each pointer of a type, from the outermost to the innermost: [O, O] for
    `NSError * _Nullable * _Nullable`, [N, N] for `const ObjectType _Nonnull * _Nonnull`; [] for a block."""
    s = QUALIFIERS_RE.sub("", strip_angles(spelled))
    s = re.sub(r"\b(?:const|__autoreleasing)\b", "", s)
    if "^" in s:
        return []
    return list(reversed([NULL_KW.get(m.group(1)) for m in pointer_token_re().finditer(s)]))


class Typ:
    def __init__(self, text):
        m = TYPE_RE.search(text)
        self.spelled = m.group(1) if m else ""
        self.desugared = (m.group(2) or m.group(1)) if m else ""
        self.levels = pointer_levels(self.spelled)
        d = re.sub(r"\s+", " ", QUALIFIERS_RE.sub("", strip_angles(self.desugared))).replace("const", "").strip()
        # how many pointers there are: `id *` and `ObjectType *` have two (a keyword in front cannot be applied)
        base = re.sub(r"[\s*]", "", d)
        self.depth = d.count("*") + (1 if base in ("id", "Class", "SEL", "instancetype") or base in TYPE_PARAMS else 0)
        self.null = nullability_of(self.spelled) or nullability_of(self.desugared)
        self.ptr = pointer_like(self.desugared) or pointer_like(self.spelled)
        self.loc = None        # of a parameter: the beginning of the declaration
        self.name_loc = None   # of a parameter: the name
        self.name = None

    def same(self, other):
        return norm_type(self.spelled) == norm_type(other.spelled) or \
            norm_type(self.desugared) == norm_type(other.desugared)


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
        self.swift_unavail = None  # the message of NS_SWIFT_UNAVAILABLE
        self.unavailable = False
        self.designated = False
        self.implicit = False
        self.weak = False
        self.readonly = False
        self.getter = None
        self.setter = None
        self.loc = self.end = self.name_loc = None
        self.module = container.module

    def describe(self):
        def t(x):
            return norm_type(x.spelled)
        if self.kind == "prop":
            attrs = ["class"] if self.is_class else []
            attrs += ["readonly"] if self.readonly else []
            attrs += ["getter=" + self.getter] if self.getter else []
            return "@property%s %s %s" % (" (%s)" % ", ".join(attrs) if attrs else "", t(self.typ), self.name)
        parts = self.name.split(":")
        if not self.params:
            sel = self.name
        else:
            sel = " ".join("%s:(%s)" % (p, t(self.params[i])) for i, p in enumerate(parts[:len(self.params)]))
        return "%s (%s)%s" % ("+" if self.is_class else "-", t(self.typ), sel)


class Container:
    """An interface, a protocol, or a category (merged by the Iface that owns it)."""

    def __init__(self, kind, name, module):
        self.kind, self.name, self.module = kind, name, module
        self.swift_name = None
        self.swift_private = False
        self.swift_unavail = None
        self.members = {}
        self.all_members = []
        self.loc = None
        self.iface = None

    def add(self, m):
        self.all_members.append(m)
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
        self.swift_unavail = None
        self.members = {}                  # (kind, is_class, name) -> Member
        self.containers = []
        self.has_def = False


class Enum:
    def __init__(self, name, module):
        self.name, self.module = name, module
        self.constants = []
        self.extensibility = None
        self.flag = False
        self.swift_name = None
        self.typ = ""


class Constant:
    def __init__(self, name, enum, loc):
        self.name, self.enum, self.loc = name, enum, loc
        self.swift_name = None
        self.swift_unavail = None


class Simple:
    """A typedef, a global variable or a function."""

    def __init__(self, name, module):
        self.name, self.module = name, module
        self.swift_name = None
        self.swift_private = False
        self.swift_unavail = None
        self.wrapper = None
        self.typ = None
        self.params = []
        self.ret = None
        self.ret_typ = None
        self.loc = self.name_loc = None
        self.underlying = ""


class Headers:
    """What the dump of one translation unit says about the declarations of interest."""

    def __init__(self, module_of):
        self.module_of = module_of
        self.ifaces = {}       # (kind, name) -> Iface
        self.enums = {}        # name -> Enum
        self.constants = {}    # constant name -> Constant
        self.typedefs = {}
        self.globals = {}
        self.functions = {}
        self.first_line = {}   # file -> line of the first declaration
        self.containers = []

    def iface(self, kind, name):
        return self.ifaces.setdefault((kind, name), Iface(kind, name))


def last_name(head):
    """The name of a declaration: the last word before the type, None when the last word is a location."""
    words = head.split()
    if not words:
        return None
    w = words[-1]
    if w.endswith(">") or re.match(r"^(?:line|col):\d+", w) or re.search(r":\d+(?::\d+)?$", w):
        return None
    return w


class LocState:
    def __init__(self):
        self.file, self.line = "", 0

    def tokens(self, text):
        """The locations printed in `text`, in order, as (file, line, column); clang drops what did not change."""
        out = []
        for m in LOC_RE.finditer(text):
            if m.group(1):
                self.line = int(m.group(1))
                col = int(m.group(2))
            elif m.group(3):
                col = int(m.group(3))
            else:
                self.file, self.line, col = m.group(4), int(m.group(5)), int(m.group(6))
            out.append((self.file, self.line, col, m.start()))
        return out


def split_head(head, st):
    """(begin, end, loc) of a node: the first and the second location of the range, and the location of the name."""
    toks = st.tokens(head)
    if not toks:
        return None, None, None
    i = head.find(" <")
    rng = []
    loc = None
    if i >= 0:
        j = i + 2
        while True:
            j = head.find(">", j)
            if j < 0 or j + 1 == len(head) or head[j + 1] == " ":
                break
            j += 1
        j = len(head) if j < 0 else j
        rng = [t for t in toks if i < t[3] < j]
        rest = [t for t in toks if t[3] > j]
        loc = rest[-1] if rest else None
    else:
        loc = toks[-1]
    begin = rng[0] if rng else None
    end = rng[-1] if rng else None
    cut = lambda t: None if t is None else t[:3]
    return cut(begin), cut(end), cut(loc)


SWIFT_UNAVAIL_RE = re.compile(r'AvailabilityAttr [^<]*<[^>]*> swift \d+ \d+ \d+ Unavailable "((?:[^"\\]|\\.)*)"')


def read_dump(text, module_of):
    h = Headers(module_of)
    st = LocState()
    stack = {}                       # depth -> object

    def mk(text):
        return Typ(text)

    for line in text.split("\n"):
        q = line.find("'")
        head = line if q < 0 else line[:q]
        sm = SUPER_RE.match(line)
        if sm:
            parent = stack.get(len(sm.group(1)) // 2 - 1)
            owner = getattr(parent, "iface", None)
            if owner is not None:
                owner.sup = sm.group(2)
                owner.module = parent.module
            continue
        am = ACC_RE.match(line)
        if am:
            parent = stack.get(len(am.group(1)) // 2 - 1)
            if isinstance(parent, Member) and parent.kind == "prop":
                if am.group(2) == "getter":
                    parent.getter = am.group(3)
                else:
                    parent.setter = am.group(3)
            continue
        nm = NODE_RE.match(line)
        if not nm:
            continue
        if nm.group(2) == "ObjCTypeParamDecl":
            TYPE_PARAMS.add(head.split()[-1])
        begin, end, loc = split_head(head, st)
        depth = len(nm.group(1)) // 2
        kind, rest = nm.group(2), nm.group(3)
        parent = stack.get(depth - 1)
        for d in [d for d in stack if d >= depth]:
            del stack[d]
        implicit = " implicit " in " " + head + " "
        if depth == 1:
            # the location of the name is the real one; the beginning of a declaration made by a macro (NS_ENUM) is
            # in the file of the macro
            where = loc or begin
            if not implicit and where and where[0] not in ("", "<invalid sloc>"):
                h.first_line[where[0]] = min(h.first_line.get(where[0], 1 << 30), where[1])
            module = module_of(where[0] if where else "")
            name = last_name(head)
            if kind in ("ObjCInterfaceDecl", "ObjCProtocolDecl") and not implicit:
                if name is None:
                    continue
                it = h.iface("class" if kind == "ObjCInterfaceDecl" else "protocol", name)
                c = Container(it.kind, name, module)
                c.iface = it
                c.loc = begin
                c.name_loc = loc
                it.containers.append(c)
                h.containers.append(c)
                if it.module is None:
                    it.module = module
                stack[depth] = c
            elif kind == "ObjCCategoryDecl":
                c = Container("category", name or "", module)
                c.loc = begin
                h.containers.append(c)
                stack[depth] = c
            elif kind == "EnumDecl":
                if name is not None:
                    e = h.enums.setdefault(name, Enum(name, module))
                    if module:
                        e.module = module
                    if q >= 0:
                        e.typ = TYPE_RE.search(line[q:]).group(1)
                    stack[depth] = e
                else:
                    e = Enum(None, module)
                    stack[depth] = e
            elif kind == "TypedefDecl" and name:
                t = h.typedefs.setdefault(name, Simple(name, module))
                t.module = module
                t.loc, t.name_loc = begin, loc
                if q >= 0:
                    t.underlying = TYPE_RE.search(line[q:]).group(1)
                stack[depth] = t
            elif kind == "VarDecl" and q >= 0 and name and (" extern" in line[q:] or " static" in line[q:]):
                g = h.globals.setdefault(name, Simple(name, module))
                g.module = module
                g.typ = mk(line[q:])
                g.loc, g.name_loc = begin, loc
                stack[depth] = g
            elif kind == "FunctionDecl" and q >= 0 and name and not implicit and " static" not in line[q:] and \
                    " inline" not in line[q:]:
                f = h.functions.setdefault(name, Simple(name, module))
                f.module = module
                f.typ = mk(line[q:])
                f.params = []
                f.ret = function_return_nullability(line[q:])
                f.ret_typ = function_return_type(line[q:])
                f.loc, f.name_loc = begin, loc
                stack[depth] = f
            continue
        if parent is None:
            continue
        module = module_of((loc or begin or ("",))[0])
        if kind == "ObjCMethodDecl" and isinstance(parent, Container):
            mm = re.search(r"\s([+-]) (\S+) '", head + "'")
            if not mm:
                continue
            m = Member("method", mm.group(2), mm.group(1) == "+", mk(line[q:]), parent)
            m.implicit = implicit    # the getter or setter of a property
            m.loc, m.end, m.name_loc = begin, end, loc
            m.module = module or parent.module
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
            m.readonly = bool(re.search(r"\breadonly\b", attrs))
            m.loc, m.end, m.name_loc = begin, end, loc
            m.module = module or parent.module
            stack[depth] = m
            parent.add(m)
            add_to_iface(parent, m)
        elif kind == "ParmVarDecl":
            if isinstance(parent, (Member, Simple)):
                t = mk(line[q:]) if q >= 0 else mk("''")
                t.loc, t.name_loc, t.name = begin, loc, last_name(head)
                parent.params.append(t)
        elif kind == "ObjCProtocol" and depth >= 2 and q >= 0:
            pn = TYPE_RE.search(line).group(1)
            if isinstance(parent, Container) and parent.iface is not None:
                parent.iface.protocols.append(pn)
        elif kind == "ObjCInterface" and isinstance(parent, Container) and parent.kind == "category":
            cn = TYPE_RE.search(line).group(1)
            parent.iface = h.iface("class", cn)
            parent.iface.containers.append(parent)
            for m in list(parent.members.values()):
                add_to_iface(parent, m)
            if parent.iface.module is None:
                parent.iface.module = parent.module
        elif kind == "EnumConstantDecl" and isinstance(parent, Enum):
            name = head.split()[-1]
            parent.constants.append(name)
            c = Constant(name, parent, loc)
            h.constants[name] = c
            stack[depth] = c
        elif kind.endswith("Attr"):
            apply_attr(h, parent, kind, line[len(nm.group(1)):], head)
    return h


def add_to_iface(container, member):
    it = container.iface
    if it is None:
        return
    old = it.members.get((member.kind, member.is_class, member.name))
    if old is None or (old.implicit and not member.implicit):
        it.members[(member.kind, member.is_class, member.name)] = member
    if it.kind == "protocol" and container.kind == "protocol":
        it.module = container.module


def function_return_type(t):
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
                return s[:i].strip()
    return None


def function_return_nullability(t):
    r = function_return_type(t)
    return nullability_of(r) if r else None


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
    elif kind == "FlagEnumAttr" and isinstance(owner, Enum):
        owner.flag = True
    elif kind == "UnavailableAttr" and hasattr(owner, "unavailable"):
        owner.unavailable = True
    elif kind == "AvailabilityAttr" and hasattr(owner, "swift_unavail"):
        mm = SWIFT_UNAVAIL_RE.search(line)
        if mm:
            owner.swift_unavail = re.sub(r"\\(.)", lambda x: x.group(1), mm.group(1))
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


# Second dump of the SDK: all the attribute macros are emptied, so that every type of the dump keeps its nullability (a
# macro in front of a declaration makes clang print the type as `NS_SWIFT_UI_ACTOR NSApplication *`, without the
# `_Null_unspecified` which the header has). The first dump has the attributes (swift_name, swift_private, ...), this
# one the types; adopt_types() puts them together.
APPLE_EMPTY_ATTRS = "".join("#undef %s\n#define %s\n" % (m, m) for m in (
    "NS_SWIFT_UI_ACTOR", "NS_SWIFT_MAIN_ACTOR", "NS_RETURNS_INNER_POINTER", "NS_REFINED_FOR_SWIFT",
    "NS_SWIFT_NOTHROW", "NS_DESIGNATED_INITIALIZER", "NS_RETURNS_RETAINED", "NS_RETURNS_NOT_RETAINED",
    "NS_REQUIRES_SUPER", "CF_RETURNS_RETAINED", "CF_RETURNS_NOT_RETAINED", "NS_NOESCAPE", "NS_SWIFT_SENDABLE",
    "NS_TYPED_ENUM", "NS_TYPED_EXTENSIBLE_ENUM")) + \
    "#undef NS_SWIFT_NAME\n#define NS_SWIFT_NAME(x)\n#undef NS_SWIFT_UNAVAILABLE\n#define NS_SWIFT_UNAVAILABLE(x)\n"


def dump_apple(sdk, clang, empty_attrs=False):
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "apple.m")
        with open(src, "w") as f:
            f.write(APPLE_PREFIX + (APPLE_EMPTY_ATTRS if empty_attrs else "") +
                    "#import <Foundation/Foundation.h>\n#import <AppKit/AppKit.h>\n")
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
        # the attribute macros are emptied: a declaration which one of them follows is dumped with a type like
        # `NS_SWIFT_NAME NSString *` which has lost its nullability. The tool reads those attributes from the text.
        empty = ["-D%s=" % m for m in ("NS_SWIFT_NAME(x)", "NS_REFINED_FOR_SWIFT", "NS_SWIFT_UNAVAILABLE(x)",
                                       "NS_SWIFT_NOTHROW", "NS_TYPED_ENUM", "NS_TYPED_EXTENSIBLE_ENUM",
                                       "NS_DESIGNATED_INITIALIZER")]
        r = run([clang, "-fsyntax-only", "-w", "-x", "objective-c", "-fobjc-arc", "-fblocks", "-Iruntime-apple",
                 "-IApeKitten", "-DCR_RUNTIME_APPLE=1", "-DOS_OBJECT_USE_OBJC=0", "-fobjc-runtime=macosx-10.12",
                 "-fno-constant-cfstrings"] + empty + ["-Xclang", "-ast-dump", src], cwd=repo)
    if "TranslationUnitDecl" not in r.stdout:
        sys.exit("clang failed on ApeKitten's headers:\n" + r.stderr[-2000:])
    return r.stdout


def adopt_types(h, t):
    """Takes the types (with their nullability) of the second dump t into the declarations of h."""
    for key, it in h.ifaces.items():
        o = t.ifaces.get(key)
        if o is None:
            continue
        for mk, om in o.members.items():
            m = it.members.get(mk)
            if m is not None and len(m.params) == len(om.params):
                m.typ, m.params = om.typ, om.params
    for name, g in h.globals.items():
        if name in t.globals:
            g.typ = t.globals[name].typ
    for name, f in h.functions.items():
        o = t.functions.get(name)
        if o is not None and len(o.params) == len(f.params):
            f.typ, f.params, f.ret, f.ret_typ = o.typ, o.params, o.ret, o.ret_typ


def apple_module_of(path):
    if "/AppKit.framework/" in path:
        return "AppKit"
    if "/Foundation.framework/" in path:
        return "Foundation"
    if "/usr/include/objc/" in path:
        return "ObjectiveC"
    return None


def ape_module_of(path):
    m = re.match(r"^(?:\./)?ApeKitten/(Foundation|AppKit)/(.*)$", path or "")
    if m and m.group(2) not in NOT_API:
        return m.group(1)
    return None


# ---------------------------------------------------------------------------------------------------------------------
# Notes of the SDK (Foundation.apinotes, AppKit.apinotes, ObjectiveC.apinotes): where almost all Swift names come from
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
    # S (scalar) is another name of U for clang. Apple also has it for a pointer: the zone of +allocWithZone:
    return SCALAR.get(ret, ret), [SCALAR.get(x, x) for x in params]


def swift_name_ok(kind, name, known):
    """Does the importer have a context to put the name in (an unknown context makes the attribute a warning)?"""
    if "self:" in name or name.startswith(("getter:", "setter:")):
        return False
    if kind in ("Tags", "Typedefs", "Classes", "Protocols", "Enumerators", "Globals"):
        parts = name.split(".")
        return len(parts) == 1 or (len(parts) == 2 and parts[0] in known)
    if kind == "Functions":
        return "." not in name.split("(")[0]
    return True


# ---------------------------------------------------------------------------------------------------------------------
# The text of a header: offsets, masked comments and strings, edits
# ---------------------------------------------------------------------------------------------------------------------

MASK_RE = re.compile(r"//[^\n]*|/\*.*?\*/|\"(?:\\.|[^\"\\\n])*\"|'(?:\\.|[^'\\\n])*'", re.S)


class Src:
    """A header. latin-1 keeps one character per byte, so the columns of clang are offsets."""

    def __init__(self, path):
        self.path = path
        with open(path, "rb") as f:
            self.text = f.read().decode("latin-1")
        self.edits = []
        self.starts = [0] + [m.end() for m in re.finditer("\n", self.text)]
        self.masked = MASK_RE.sub(lambda m: re.sub(r"[^\n]", " ", m.group(0)), self.text)
        self.seq = 0

    def off(self, line, col):
        return self.starts[line - 1] + col - 1

    def line_of(self, off):
        lo, hi = 0, len(self.starts) - 1
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if self.starts[mid] <= off:
                lo = mid
            else:
                hi = mid - 1
        return lo + 1

    def edit(self, off, delete, insert):
        self.seq += 1
        self.edits.append((off, delete, insert, self.seq))

    def apply(self):
        text = self.text
        for off, delete, insert, _ in sorted(self.edits, key=lambda e: (-e[0], -e[3])):
            text = text[:off] + insert + text[off + delete:]
        return text

    def region(self):
        """(first line, last line) between NS_ASSUME_NONNULL_BEGIN and END, None when the header has none."""
        b = re.search(r"^NS_ASSUME_NONNULL_BEGIN\b", self.masked, re.M)
        e = re.search(r"^NS_ASSUME_NONNULL_END\b", self.masked, re.M)
        if b and e:
            return self.line_of(b.start()), self.line_of(e.start())
        return None


def match_paren(t, i, open_="(", close=")"):
    depth = 0
    for j in range(i, len(t)):
        if t[j] == open_:
            depth += 1
        elif t[j] == close:
            depth -= 1
            if depth == 0:
                return j
    return -1


def skip_ws(t, i):
    while i < len(t) and t[i].isspace():
        i += 1
    return i


def stmt_end(t, i, stops):
    """The offset of the first character of `stops` at the nesting depth 0, searching from i."""
    depth = 0
    while i < len(t):
        c = t[i]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            if depth == 0 and c in stops:
                return i
            depth -= 1
        elif depth == 0 and c in stops:
            return i
        i += 1
    return -1


def rstrip_pos(t, i, lo=0):
    while i > lo and t[i - 1].isspace():
        i -= 1
    return i


IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


def parse_method(src, off):
    """The pieces of `- (ret)sel:(type)name ... ATTRS;` at off: ranges of the return type and of the parameter types
    (inside the parentheses), the range of the attribute tail, and the offset of the terminating `;`."""
    t = src.masked
    if off >= len(t) or t[off] not in "+-":
        return None
    i = skip_ws(t, off + 1)
    ret = None
    if t[i] == "(":
        j = match_paren(t, i)
        ret = (i + 1, j)
        i = j + 1
    params = []
    while True:
        i = skip_ws(t, i)
        m = IDENT.match(t, i)
        if not m:
            break
        k = skip_ws(t, m.end())
        if k < len(t) and t[k] == ":":
            i = skip_ws(t, k + 1)
            if t[i] == "(":
                j = match_paren(t, i)
                params.append((i + 1, j))
                i = j + 1
            else:
                params.append(None)
            i = skip_ws(t, i)
            m2 = IDENT.match(t, i)
            i = m2.end() if m2 else i
            continue
        if not params:
            i = m.end()       # a selector without arguments
        else:
            i = m.start()     # the attributes begin
        break
    end = stmt_end(t, i, ";{")
    if end < 0:
        return None
    return {"ret": ret, "params": params, "tail": (i, end), "end": end}


def retype(text, d, in_region, ptr_depth=1):
    """The text of a type with the nullability d (N/O/U): `nullable NSString *`, `NSError ** _Nullable`."""
    s = re.sub(r"\s+", " ", NULL_TEXT_RE.sub("", text)).strip()
    depth, stars = 0, 0
    for c in s:
        if c in "<(":
            depth += 1
        elif c in ">)":
            depth -= 1
        elif c == "*" and depth == 0:
            stars += 1
    plain = strip_angles(s)
    toks = list(pointer_token_re().finditer(plain)) if "^" not in s and "<" not in s else []
    if isinstance(d, list) and len(d) == len(toks):
        # d is outermost first, the pointers in the text are innermost first. Every level says its nullability, as
        # Apple's headers do: a region does not infer it for a pointer which has another one inside
        levels = list(reversed(d))
        out, last = [], 0
        for k, m in enumerate(toks):
            out.append(s[last:m.end(0)])
            last = m.end(0)
            out.append(" " + UNDERSCORE[levels[k]])
        out.append(s[last:])
        return re.sub(r"(_\w+)\*", r"\1 *", re.sub(r"\s+", " ", "".join(out))).strip()
    if isinstance(d, list):
        d = d[0]
    if d == "N" and in_region:
        return s
    if "^" not in s and (stars >= 2 or ptr_depth >= 2):
        return s + " " + UNDERSCORE[d]       # a keyword in front would apply to a pointer inside
    return KEYWORD[d] + " " + s


def macro_arg(text, macro):
    """(start, end) of the argument of `macro(...)` in text (balanced parentheses), None when it is not there."""
    m = re.search(r"\b%s\s*\(" % macro, text)
    if not m:
        return None
    j = match_paren(text, m.end() - 1)
    return (m.end(), j) if j > 0 else None


def mk_attr(macro, arg=None):
    return macro if arg is None else "%s(%s)" % (macro, arg)


def c_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


# ---------------------------------------------------------------------------------------------------------------------
# Matching and annotating
# ---------------------------------------------------------------------------------------------------------------------


class Stats:
    def __init__(self):
        self.c = {}
        self.lists = {}

    def n(self, key, k=1):
        self.c[key] = self.c.get(key, 0) + k

    def add(self, key, item):
        self.lists.setdefault(key, []).append(item)


class Annotator:
    def __init__(self, apple, ape, notes, srcs, stats):
        self.A, self.K, self.N, self.srcs, self.S = apple, ape, notes, srcs, stats
        self._chains = {}
        self.known = set()
        for (k, n), it in ape.ifaces.items():
            self.known.add(n)
            sn = (notes.entry("Classes" if k == "class" else "Protocols", n) or {}).get("SwiftName") or it.swift_name
            if sn and "." not in sn:
                self.known.add(sn)
        self.known.update(ape.enums)
        self.known.update(ape.typedefs)

    # --- helpers
    def src(self, loc):
        return self.srcs.get(loc[0]) if loc else None

    def in_region(self, src, line):
        r = src.region()
        return bool(r and r[0] < line < r[1])

    def module_ok(self, module, loc):
        return module in MODULES and loc is not None and loc[0] in self.srcs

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
            # ApeKitten declares some methods in the protocol which Apple has in the class of the same name, in a
            # category (NSObject: performSelectorOnMainThread:... of NSThreadPerformAdditions): look there too
            if ("class", name) in self.A.ifaces:
                for e in self._chain("class", name):
                    if e not in order:
                        order.append(e)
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
        # the protocols which ApeKitten's class adopts and Apple's class does not (NSDraggingSession <NSDraggingInfo>):
        # ApeKitten redeclares their members in the class
        ik = self.K.ifaces.get(("class", name))
        if ik:
            for p in ik.protocols:
                walk_proto(p)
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

    # --- the matching of the members
    def match_member(self, kind, cname, m):
        mk, is_class, name = m.kind, m.is_class, m.name
        am, note, owner = self.find_member(kind, cname, mk, is_class, name)
        fb = None
        if am is None and note is None:
            if mk == "prop":                     # a property here, getter and setter methods there
                am, note, owner = self.find_member(kind, cname, "method", is_class, name)
                fb = "prop-as-method"
                if am is None and note is None and not is_class and not m.readonly:
                    # Apple has only the setter (NSColorPanel setTarget:/setAction:)
                    sname = "set" + name[:1].upper() + name[1:] + ":"
                    am, note, owner = self.find_member(kind, cname, "method", False, sname)
                    fb = "prop-as-setter"
            elif not m.params or (name.startswith("set") and len(m.params) == 1):
                pn = name if not m.params else name[3:4].lower() + name[4:-1]
                am, note, owner = self.find_member(kind, cname, "prop", is_class, pn)
                fb = "method-as-prop"
        return am, note, owner, fb

    @staticmethod
    def want_null(t, a, noteval=None):
        """The nullability which ApeKitten's type t must have: Apple's type a (a note overrides it). A string N/O/U, or
        a list for a pointer to a pointer (`NSError * _Nullable * _Nullable`), None when t is not a pointer or Apple's
        type is none. Apple's type without annotation is null_unspecified."""
        if not t.ptr:
            return None
        if a is not None and a.ptr:
            if noteval is None and len(t.levels) >= 2 and len(a.levels) == len(t.levels):
                return [x or "U" for x in a.levels]
            return noteval or a.null or "U"
        return noteval

    @staticmethod
    def default_names(m):
        if m.kind == "prop":
            return (m.name,)
        parts = m.name.rstrip(":").split(":") if m.params else [m.name]
        if not m.params:
            return (m.name, m.name + "()")
        return ("%s(%s)" % (parts[0], "_:" + "".join(p + ":" for p in parts[1:])),)

    def plan_member(self, m, am, note, fb):
        note = note or {}
        n = len(m.params)
        p = {"ret": None, "params": [None] * n, "sn": None, "private": False, "designated": False,
             "unavail": None, "getter": None}
        if m.kind == "method":
            aret, aps = None, [None] * n
            if am is not None and am.kind == "method" and len(am.params) == n:
                aret, aps = am.typ, list(am.params)
            elif am is not None and am.kind == "prop":
                if n == 0:
                    aret = am.typ
                elif n == 1:
                    aps = [am.typ]
            nr, np_ = nulls_from_note(note, n)
            p["ret"] = self.want_null(m.typ, aret, nr)
            for i in range(n):
                p["params"][i] = self.want_null(m.params[i], aps[i], np_[i])
            if note.get("DesignatedInit") or (am is not None and am.kind == "method" and am.designated):
                p["designated"] = m.name.startswith("init")
        else:
            nn = note.get("Nullability") if isinstance(note.get("Nullability"), str) else None
            if note.get("Type"):
                nn = nullability_of(note["Type"]) or nn
            a = am.typ if am is not None and ((am.kind == "prop") or (am.kind == "method" and not am.params)) else None
            if fb == "prop-as-setter" and am is not None and am.kind == "method" and len(am.params) == 1:
                a = am.params[0]
            p["ret"] = self.want_null(m.typ, a, nn)
            if am is not None and am.kind == "prop" and fb is None:
                want = am.getter or am.name
                have = m.getter or m.name
                if want != have and am.typ.same(m.typ) and not am.is_class:
                    p["getter"] = am.getter
        sn = note.get("SwiftName") or (am.swift_name if am is not None else None)
        if sn:
            if swift_name_ok("Methods", sn, self.known):
                p["sn"] = sn
            else:
                self.S.add("swift_name not added (no context for the name)", "%s -> %s" % (m.name, sn))
        p["private"] = bool(note.get("SwiftPrivate") or (am is not None and am.swift_private))
        if note.get("Availability") == "nonswift":
            p["unavail"] = note.get("AvailabilityMsg") or ""
        elif am is not None and am.swift_unavail is not None:
            p["unavail"] = am.swift_unavail
        return p

    # --- phase 1: the regions
    def plan_regions(self):
        for path, src in sorted(self.srcs.items()):
            first = self.K.first_line.get(path)
            if first is None or src.region() or "NS_ASSUME_NONNULL_BEGIN" in src.masked:
                if first is not None and src.region():
                    self.S.n("headers with a region")
                continue
            lines = src.text.split("\n")
            guard = False
            code = [re.sub(r"\s+", " ", l.strip()) for l in lines]
            for k, l in enumerate(code):
                if l.startswith("#ifndef "):
                    if k + 1 < len(code) and code[k + 1] == "#define " + l[8:]:
                        guard = True
                    break
                if l.startswith("#") or (l and not l.startswith(("/*", "*", "//"))):
                    break
            depth, opener, at = 0, {}, None
            masked = src.masked.split("\n")
            for k, l in enumerate(masked):
                s = l.strip()
                if guard and k == next(i for i, x in enumerate(code) if x.startswith("#ifndef ")):
                    continue
                if re.match(r"#\s*if", s):
                    opener[depth] = k
                    depth += 1
                elif re.match(r"#\s*endif", s):
                    depth -= 1
                if k + 1 == first:
                    at = k if depth == 0 else opener[0]
                    break
            if at is None:
                continue
            src.edit(src.starts[at], 0, "NS_ASSUME_NONNULL_BEGIN\n\n")
            end = None
            if guard:
                for k in range(len(masked) - 1, -1, -1):
                    if re.match(r"\s*#\s*endif", masked[k]):
                        end = src.starts[k]
                        break
            if end is None:
                src.edit(len(src.text), 0, ("\n" if not src.text.endswith("\n") else "") + "\nNS_ASSUME_NONNULL_END\n")
            else:
                src.edit(end, 0, "NS_ASSUME_NONNULL_END\n\n")
            self.S.n("headers given a region")
            self.S.add("regions inserted", path)

    # --- phase 1b: the enums
    def plan_enums(self):
        S = self.S
        ape_names = set(self.K.enums) | set(self.K.typedefs)
        for name, ae in sorted(self.A.enums.items()):
            if ae.module not in MODULES or name not in ape_names or not ae.extensibility:
                continue
            macro = "NS_CLOSED_ENUM" if ae.extensibility == "closed" else "NS_OPTIONS" if ae.flag else "NS_ENUM"
            utype = ae.typ
            new = "%s(%s, %s)" % (macro, utype, name)
            done = False
            for src in self.srcs.values():
                m = re.search(r"\b(?:NS_ENUM|NS_OPTIONS|NS_CLOSED_ENUM)\s*\(\s*[A-Za-z_][\w ]*\s*,\s*%s\s*\)" % name,
                              src.masked)
                if m:
                    done = True
                    if m.group(0) != new:
                        src.edit(m.start(), m.end() - m.start(), new)
                        S.n("enum macro changed")
                        S.add("enums rewritten", "%s: %s -> %s" % (name, m.group(0), new))
                    break
                m = re.search(r"\btypedef\s+enum\s*\{([^{}]*)\}\s*%s\s*;" % name, src.masked)
                if m:
                    done = True
                    body = src.text[m.start(1):m.end(1)]
                    src.edit(m.start(), m.end() - m.start(), "typedef %s {%s};" % (new, body))
                    S.n("enums converted")
                    S.add("enums converted to " + macro, name)
                    break
            if not done:
                S.add("enums to convert by hand (loose constants instead of NS_ENUM/NS_OPTIONS)",
                      "%s: Apple has %s" % (name, new))

    # --- phase 2: the declarations
    def plan_all(self):
        S = self.S
        for c in self.K.containers:
            if c.kind == "category" and c.iface is None:
                continue
            it = c.iface
            if it is None or not self.module_ok(c.module, c.loc):
                continue
            if c.kind != "category":
                self.plan_container(c, it)
            self.plan_members(c, it)
        self.plan_enumerators()
        self.plan_typedefs()
        self.plan_enum_names()
        self.plan_globals()
        self.plan_functions()

    def plan_container(self, c, it):
        S = self.S
        kind = it.kind
        sec = "Classes" if kind == "class" else "Protocols"
        a = self.A.ifaces.get((kind, c.name))
        note = self.N.entry(sec, c.name)
        S.n("%s %s" % (c.module, kind))
        if not a and not note:
            S.add("ApeKitten only: %s" % kind, "%s (%s)" % (c.name, c.module))
            return
        S.n("%s %s matched" % (c.module, kind))
        note = note or {}
        sn = note.get("SwiftName") or (a.swift_name if a else None)
        want = {}
        if sn and sn != c.name and swift_name_ok(sec, sn, self.known):
            want["NS_SWIFT_NAME"] = sn
        priv = note.get("SwiftPrivate") or (a is not None and a.swift_private)
        unavail = note.get("AvailabilityMsg") or "" if note.get("Availability") == "nonswift" else \
            (a.swift_unavail if a is not None else None)
        src = self.src(c.loc)
        line = c.loc[1]
        if not src:
            return
        ls = src.starts[line - 1]
        # the attributes stand before the declaration, comments (masked) of any length between them
        begin = 0
        for m in re.finditer(r"@end\b|[;}]|^[ \t]*#.*$|\bNS_ASSUME_NONNULL_(?:BEGIN|END)\b", src.masked[:ls], re.M):
            begin = m.end()
        prev = src.masked[begin:ls] + src.masked[ls:].split("\n", 1)[0]
        add = []
        if "NS_SWIFT_NAME" in want:
            m = macro_arg(prev, "NS_SWIFT_NAME")
            if not m:
                add.append(mk_attr("NS_SWIFT_NAME", want["NS_SWIFT_NAME"]))
                S.n("swift_name added to a class or protocol")
            elif prev[m[0]:m[1]].replace(" ", "") != want["NS_SWIFT_NAME"].replace(" ", ""):
                S.add("swift_name differs from Apple's, fix by hand", "%s: %s / %s" % (
                    c.name, prev[m[0]:m[1]], want["NS_SWIFT_NAME"]))
        if priv and "NS_REFINED_FOR_SWIFT" not in prev:
            add.append("NS_REFINED_FOR_SWIFT")
            S.n("NS_REFINED_FOR_SWIFT added")
        if unavail is not None and "NS_SWIFT_UNAVAILABLE" not in prev:
            add.append(mk_attr("NS_SWIFT_UNAVAILABLE", c_string(unavail)))
            S.n("NS_SWIFT_UNAVAILABLE added")
        if add:
            src.edit(ls, 0, "\n".join(add) + "\n")

    def plan_members(self, c, it):
        S = self.S
        kind = it.kind
        for m in c.all_members:
            if m.implicit or not self.module_ok(m.module, m.loc):
                continue
            S.n("%s members" % m.module)
            am, note, owner, fb = self.match_member(kind, it.name, m)
            if am is None and note is None:
                S.n("%s members ApeKitten only" % m.module)
                S.add("ApeKitten only: member", "%s %s (%s)" % (it.name, m.describe(), m.module))
                continue
            S.n("%s members matched" % m.module)
            if am is not None:
                self.signature_diff(it, m, am, fb)
            p = self.plan_member(m, am, note, fb)
            if m.kind == "method":
                self.edit_method(it, m, p)
            else:
                self.edit_property(it, m, p)

    def signature_diff(self, it, m, am, fb):
        S = self.S
        if fb is not None:
            S.add("signature differs from Apple's", "%s | ApeKitten: %s | Apple: %s" % (
                it.name, m.describe(), am.describe()))
            return
        diff = False
        if m.kind == "method":
            if len(m.params) != len(am.params):
                diff = True
            else:
                diff = not m.typ.same(am.typ) or any(not a.same(b) for a, b in zip(m.params, am.params))
        else:
            diff = not m.typ.same(am.typ) or m.readonly != am.readonly
        if diff:
            S.add("signature differs from Apple's", "%s | ApeKitten: %s | Apple: %s" % (
                it.name, m.describe(), am.describe()))

    @staticmethod
    def current(t, d):
        return t.levels if isinstance(d, list) else t.null

    def retype_group(self, src, rng, t, d, line):
        if d is None or self.current(t, d) == d or rng is None:
            return False
        s, e = rng
        new = retype(src.text[s:e], d, self.in_region(src, line), t.depth)
        if new != src.text[s:e]:
            src.edit(s, e - s, new)
            return True
        return False

    def tail_attrs(self, src, tail, m, p, where):
        """Attributes after the declaration: NS_SWIFT_NAME, NS_REFINED_FOR_SWIFT, NS_SWIFT_UNAVAILABLE,
        NS_DESIGNATED_INITIALIZER. `tail` is the range between the last token and the `;`."""
        S = self.S
        ts, te = tail
        tt = src.masked[ts:te]
        pos = rstrip_pos(src.masked, te, ts)
        add = []
        if p["sn"] is not None:
            mm = macro_arg(tt, "NS_SWIFT_NAME")
            if not mm:
                add.append(mk_attr("NS_SWIFT_NAME", p["sn"]))
                S.n("swift_name added")
            elif tt[mm[0]:mm[1]].replace(" ", "") != p["sn"].replace(" ", ""):
                src.edit(ts + mm[0], mm[1] - mm[0], p["sn"])
                S.n("swift_name corrected")
        if p["private"] and "NS_REFINED_FOR_SWIFT" not in tt:
            add.append("NS_REFINED_FOR_SWIFT")
            S.n("NS_REFINED_FOR_SWIFT added")
        if p["unavail"] is not None and "NS_SWIFT_UNAVAILABLE" not in tt:
            add.append(mk_attr("NS_SWIFT_UNAVAILABLE", c_string(p["unavail"])))
            S.n("NS_SWIFT_UNAVAILABLE added")
        if p.get("designated") and "NS_DESIGNATED_INITIALIZER" not in tt:
            add.append("NS_DESIGNATED_INITIALIZER")
            S.n("NS_DESIGNATED_INITIALIZER added")
        if add:
            src.edit(pos, 0, " " + " ".join(add))

    def edit_method(self, it, m, p):
        S = self.S
        src = self.src(m.loc)
        pm = parse_method(src, src.off(m.loc[1], m.loc[2]))
        if pm is None or len(pm["params"]) != len(m.params):
            S.add("could not edit (declaration not understood)", "%s %s" % (it.name, m.describe()))
            return
        line = m.loc[1]
        if self.retype_group(src, pm["ret"], m.typ, p["ret"], line):
            S.n("nullability added or corrected (return types)")
        for i, rng in enumerate(pm["params"]):
            if self.retype_group(src, rng, m.params[i], p["params"][i], line):
                S.n("nullability added or corrected (parameters)")
        self.tail_attrs(src, pm["tail"], m, p, "method")

    def edit_property(self, it, m, p):
        S = self.S
        src = self.src(m.loc)
        t = src.masked
        off = src.off(m.loc[1], m.loc[2])
        if t[off:off + 9] != "@property" or m.name_loc is None:
            S.add("could not edit (declaration not understood)", "%s %s" % (it.name, m.describe()))
            return
        i = skip_ws(t, off + 9)
        attrs = None
        if t[i] == "(":
            j = match_paren(t, i)
            attrs = (i + 1, j)
            tstart = j + 1
        else:
            tstart = i
        name_off = src.off(m.name_loc[1], m.name_loc[2])
        end = stmt_end(t, name_off, ";")
        names = [a.strip() for a in src.text[attrs[0]:attrs[1]].split(",")] if attrs else []
        names = [a for a in names if a]
        new = list(names)
        d = p["ret"]
        region = self.in_region(src, m.loc[1])
        if isinstance(d, list) and self.current(m.typ, d) != d:
            # a pointer to a pointer: the keywords are in the text of the type
            new_type = retype(src.text[tstart:name_off], d, region, m.typ.depth)
            src.edit(tstart, name_off - tstart, " " + new_type + (" " if not new_type.endswith("*") else ""))
            S.n("nullability added or corrected (properties)")
        elif d is not None and not isinstance(d, list) and m.typ.null != d:
            keep = [a for a in new if a not in ("nullable", "nonnull", "null_unspecified", "null_resettable")]
            if m.weak and d == "N":
                S.add("weak property where Apple says nonnull", "%s.%s" % (it.name, m.name))
            if not (d == "N" and region):
                keep.insert(0, KEYWORD[d])
            new = keep
            S.n("nullability added or corrected (properties)")
            # a keyword inside the type, `NSString * _Nullable`
            ts = tstart
            tx = src.masked[ts:name_off]
            if NULL_TEXT_RE.search(tx):
                src.edit(ts, name_off - ts, re.sub(r"\s+", " ", NULL_TEXT_RE.sub("", src.text[ts:name_off])).rstrip() +
                         ("" if src.text[name_off - 1] == "*" else " "))
        if p["getter"] and not any(a.startswith("getter=") for a in new):
            new.append("getter=" + p["getter"])
            S.n("getter= added")
            S.add("getter renamed to Apple's", "%s.%s -> %s" % (it.name, m.name, p["getter"]))
        if new != names:
            if attrs:
                src.edit(attrs[0], attrs[1] - attrs[0], ", ".join(new))
            elif new:
                src.edit(i, 0, "(%s) " % ", ".join(new))
        self.tail_attrs(src, (name_off + len(m.name), end), m, p, "property")

    # --- enumerators
    def plan_enumerators(self):
        S = self.S
        for name, c in sorted(self.K.constants.items()):
            e = c.enum
            if e.module not in MODULES or not c.loc or c.loc[0] not in self.srcs:
                continue
            note = self.N.entry("Enumerators", name)
            if not note:
                continue
            sn = note.get("SwiftName")
            if not sn or not swift_name_ok("Enumerators", sn, self.known):
                continue
            if c.swift_name == sn:
                continue
            src = self.src(c.loc)
            off = src.off(c.loc[1], c.loc[2])
            end = stmt_end(src.masked, off, ",}")
            # the attribute is parsed before the `=` of the initializer, not after it
            if "NS_SWIFT_NAME" in src.masked[off:end]:
                continue
            attr = " " + mk_attr("NS_SWIFT_NAME", sn)
            k = off + len(name)
            ws = skip_ws(src.masked, k) - k
            if ws > 1 and src.masked[k + ws:k + ws + 1] == "=":
                # keep the `=` of an aligned list where it is, when there is room
                src.edit(k, ws, attr + " " * max(1, ws - len(attr)))
            else:
                src.edit(k, 0, attr)
            S.n("swift_name added (enumerators)")

    # --- typedefs
    def plan_typedefs(self):
        S = self.S
        for name, t in sorted(self.K.typedefs.items()):
            if t.module not in MODULES or t.loc is None or t.loc[0] not in self.srcs or name in self.K.enums:
                continue
            note = self.N.entry("Typedefs", name)
            at = self.A.typedefs.get(name)
            tag = self.N.entry("Tags", name)
            if note is None and (at is None or not at.wrapper):
                continue
            wrapper = (note or {}).get("SwiftWrapper") or (at.wrapper if at else None)
            sn = (note or {}).get("SwiftName") or (at.swift_name if at else None) or (tag or {}).get("SwiftName")
            src = self.src(t.loc)
            off = src.off(t.loc[1], t.loc[2])
            end = stmt_end(src.masked, off, ";")
            tt = src.masked[off:end]
            pos = rstrip_pos(src.masked, end, off)
            add = []
            if wrapper and t.wrapper != wrapper and "NS_TYPED" not in tt:
                add.append("NS_TYPED_ENUM" if wrapper == "enum" else "NS_TYPED_EXTENSIBLE_ENUM")
                S.n("NS_TYPED_ENUM / NS_TYPED_EXTENSIBLE_ENUM added")
            if sn and sn != name and wrapper and swift_name_ok("Typedefs", sn, self.known) and t.swift_name != sn \
                    and "NS_SWIFT_NAME" not in tt:
                add.append(mk_attr("NS_SWIFT_NAME", sn))
                S.n("swift_name added (typedefs)")
            if add:
                src.edit(pos, 0, " " + " ".join(add))

    # --- the Swift names of the enums (`NSWindow.StyleMask`): after the closing brace
    def plan_enum_names(self):
        S = self.S
        for name, e in sorted(self.K.enums.items()):
            if e.module not in MODULES:
                continue
            # Apple's notes name an enum under Tags or, when it is a typedef of an enum, under Typedefs
            note = self.N.entry("Tags", name) or {}
            ae = self.A.enums.get(name)
            sn = note.get("SwiftName") or (self.N.entry("Typedefs", name) or {}).get("SwiftName") or \
                (ae.swift_name if ae else None)
            if not sn or sn == name or not swift_name_ok("Tags", sn, self.known):
                continue
            # The importer of the Linux toolchain does not find the class of another module (a warning in every
            # compile, NSString.DrawingOptions in AppKit)
            outer = self.K.ifaces.get(("class", sn.split(".")[0])) if "." in sn else None
            if outer is not None and outer.module != e.module:
                continue
            for src in self.srcs.values():
                m = re.search(r"\b(?:NS_ENUM|NS_OPTIONS|NS_CLOSED_ENUM)\s*\(\s*[A-Za-z_][\w ]*\s*,\s*%s\s*\)\s*\{" % name,
                              src.masked)
                if not m:
                    continue
                close = match_paren(src.masked, m.end() - 1, "{", "}")
                end = stmt_end(src.masked, close + 1, ";")
                if close < 0 or end < 0:
                    break
                if "NS_SWIFT_NAME" not in src.masked[close:end]:
                    src.edit(rstrip_pos(src.masked, end, close + 1), 0, " " + mk_attr("NS_SWIFT_NAME", sn))
                    S.n("swift_name added (enums)")
                break

    # --- globals and functions
    def suffix_fix(self, src, name_off, cur, d, line):
        """The nullability of a pointer declared in C syntax (a global, the parameter or the result of a function): the
        keyword goes in front of the name, `NSString *_Nullable name`."""
        if d is None or cur == d:
            return False
        t = src.masked
        i = rstrip_pos(t, name_off)
        m = None
        for mm in NULL_TEXT_RE.finditer(t[max(0, i - 24):i]):
            if max(0, i - 24) + mm.end() == i:
                m = mm
        region = self.in_region(src, line)
        word = "" if (d == "N" and region) else UNDERSCORE[d]
        if m is not None:
            s = max(0, i - 24) + m.start()
            src.edit(s, i - s, word)
        elif word:
            src.edit(name_off, 0, word + " ")
        return True

    def plan_globals(self):
        S = self.S
        for name, g in sorted(self.K.globals.items()):
            if g.module not in MODULES or g.name_loc is None or g.name_loc[0] not in self.srcs:
                continue
            ag = self.A.globals.get(name)
            note = self.N.entry("Globals", name)
            S.n("%s globals" % g.module)
            if ag is None and note is None:
                S.n("%s globals ApeKitten only" % g.module)
                S.add("ApeKitten only: global", "%s (%s)" % (name, g.module))
                continue
            S.n("%s globals matched" % g.module)
            src = self.src(g.name_loc)
            off = src.off(g.name_loc[1], g.name_loc[2])
            note = note or {}
            if ag is not None and not ag.typ.same(g.typ):
                S.add("signature differs from Apple's", "global %s | ApeKitten: %s | Apple: %s" % (
                    name, norm_type(g.typ.spelled), norm_type(ag.typ.spelled)))
            d = self.want_null(g.typ, ag.typ if ag is not None else None,
                               note.get("Nullability") if isinstance(note.get("Nullability"), str) else None)
            if isinstance(d, list):
                d = d[0]
            if self.suffix_fix(src, off, g.typ.null, d, g.name_loc[1]):
                S.n("nullability added or corrected (globals)")
            sn = note.get("SwiftName") or (ag.swift_name if ag else None)
            end = stmt_end(src.masked, off, ";=")
            tt = src.masked[off:end]
            add = []
            if sn and sn != name and swift_name_ok("Globals", sn, self.known) and g.swift_name != sn and \
                    "NS_SWIFT_NAME" not in tt:
                add.append(mk_attr("NS_SWIFT_NAME", sn))
                S.n("swift_name added (globals)")
            unavail = note.get("AvailabilityMsg") or "" if note.get("Availability") == "nonswift" else \
                (ag.swift_unavail if ag is not None else None)
            if unavail is not None and g.swift_unavail is None and "NS_SWIFT_UNAVAILABLE" not in tt:
                add.append(mk_attr("NS_SWIFT_UNAVAILABLE", c_string(unavail)))
                S.n("NS_SWIFT_UNAVAILABLE added")
            if add:
                src.edit(rstrip_pos(src.masked, end, off), 0, " " + " ".join(add))

    def plan_functions(self):
        S = self.S
        for name, f in sorted(self.K.functions.items()):
            if f.module not in MODULES or f.name_loc is None or f.name_loc[0] not in self.srcs:
                continue
            af = self.A.functions.get(name)
            note = self.N.entry("Functions", name)
            S.n("%s functions" % f.module)
            if af is None and note is None:
                S.n("%s functions ApeKitten only" % f.module)
                S.add("ApeKitten only: function", "%s (%s)" % (name, f.module))
                continue
            S.n("%s functions matched" % f.module)
            src = self.src(f.name_loc)
            n = len(f.params)
            nr, np_ = nulls_from_note(note, n)
            if af is not None:
                if len(af.params) != n or any(not a.same(b) for a, b in zip(f.params, af.params)) or \
                        (f.ret_typ and af.ret_typ and norm_type(f.ret_typ) != norm_type(af.ret_typ)):
                    S.add("signature differs from Apple's", "function %s | ApeKitten: %s | Apple: %s" % (
                        name, norm_type(f.typ.spelled), norm_type(af.typ.spelled)))
            off = src.off(f.name_loc[1], f.name_loc[2])
            rd = None
            if f.ret and af is not None and af.ret_typ and pointer_like(f.ret_typ or ""):
                rd = nr or af.ret
            elif f.ret_typ and pointer_like(f.ret_typ) and af is not None and af.ret_typ and pointer_like(af.ret_typ):
                rd = nr or af.ret or "U"
            if self.suffix_fix(src, off, f.ret, rd, f.name_loc[1]):
                S.n("nullability added or corrected (function results)")
            for i, pt in enumerate(f.params):
                if not pt.ptr or pt.name_loc is None or pt.name is None or src is None:
                    continue
                a = af.params[i] if af is not None and len(af.params) == n else None
                d = np_[i] or (a.null or "U" if a is not None and a.ptr else None)
                poff = src.off(pt.name_loc[1], pt.name_loc[2])
                if self.suffix_fix(src, poff, pt.null, d, pt.name_loc[1]):
                    S.n("nullability added or corrected (function parameters)")
            sn = (note or {}).get("SwiftName") or (af.swift_name if af else None)
            if sn and sn != name and swift_name_ok("Functions", sn, self.known) and f.swift_name != sn:
                end = stmt_end(src.masked, off, ";{")
                if "NS_SWIFT_NAME" not in src.masked[off:end]:
                    src.edit(rstrip_pos(src.masked, end, off), 0, " " + mk_attr("NS_SWIFT_NAME", sn))
                    S.n("swift_name added (functions)")

    # --- what ApeKitten has no counterpart of
    def coverage(self):
        S = self.S
        for (kind, name), a in sorted(self.A.ifaces.items()):
            if a.module not in MODULES or not a.members:
                continue
            if (kind, name) not in self.K.ifaces:
                S.n("%s Apple %s without ApeKitten counterpart" % (a.module, kind))
        for name, e in sorted(self.A.enums.items()):
            if e.module in MODULES and name not in self.K.enums and name not in self.K.typedefs:
                S.n("%s Apple enums without ApeKitten counterpart" % e.module)
        for (kind, name), k in sorted(self.K.ifaces.items()):
            a = self.A.ifaces.get((kind, name))
            if a is None or k.module not in MODULES:
                continue
            have = set(n for (_, _, n) in k.members)
            real = [key for key, x in a.members.items() if not x.implicit]
            S.n("%s Apple members missing in ApeKitten" % a.module, sum(1 for (_, _, n) in real if n not in have))
        for name, e in sorted(self.K.enums.items()):
            ae = self.A.enums.get(name)
            if ae is None and e.module in MODULES and e.module:
                if name in self.N.sec["Tags"] or name in self.A.typedefs:
                    continue
                S.add("ApeKitten only: enum", "%s (%s)" % (name, e.module))
            elif ae is not None and e.module in MODULES:
                mine, theirs = set(e.constants), set(ae.constants)
                if mine - theirs:
                    S.add("enum constants ApeKitten has and Apple's enum has not", "%s: %s" % (
                        name, " ".join(sorted(mine - theirs))))
                S.n("Apple enum constants missing in ApeKitten", len(theirs - mine))
        for name, t in sorted(self.K.typedefs.items()):
            if t.module in MODULES and name not in self.A.typedefs and name not in self.A.enums and \
                    name not in self.K.enums and self.N.entry("Typedefs", name) is None:
                S.add("ApeKitten only: typedef", "%s (%s)" % (name, t.module))


# ---------------------------------------------------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------------------------------------------------


def header_files(repo):
    files = []
    for m in MODULES:
        for p in sorted(glob.glob(os.path.join(repo, "ApeKitten", m, "*.h"))):
            if os.path.basename(p) not in NOT_API:
                files.append(os.path.relpath(p, repo))
    return files


def load_sources(repo, files):
    return {f: Src(os.path.join(repo, f)) for f in files}


def pending(srcs):
    return {p: s for p, s in srcs.items() if s.edits and s.apply() != s.text}


def write_all(repo, srcs):
    n = 0
    for p, s in srcs.items():
        new = s.apply()
        if new != s.text:
            with open(os.path.join(repo, p), "wb") as f:
                f.write(new.encode("latin-1"))
            n += 1
    return n


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--repo", default=os.path.normpath(os.path.join(here, "..", "..")), help="ApeKitten checkout")
    ap.add_argument("--sdk", help="macOS SDK (default: xcrun --show-sdk-path)")
    ap.add_argument("--clang", default="clang")
    ap.add_argument("--report", help="default: <repo>/build/swift-headers-report.txt")
    ap.add_argument("--check", action="store_true", help="change nothing, exit 1 if a header would change")
    args = ap.parse_args()
    repo = args.repo
    os.chdir(repo)

    sdk = args.sdk or sdk_default()
    fw = os.path.join(sdk, "System", "Library", "Frameworks")
    apple = read_dump(dump_apple(sdk, args.clang), apple_module_of)
    adopt_types(apple, read_dump(dump_apple(sdk, args.clang, True), apple_module_of))
    notes = AppleNotes([os.path.join(fw, "Foundation.framework", "Headers", "Foundation.apinotes"),
                        os.path.join(fw, "AppKit.framework", "Headers", "AppKit.apinotes"),
                        os.path.join(sdk, "usr", "include", "ObjectiveC.apinotes")])
    files = header_files(repo)
    total = Stats()
    changed = []
    # pass 1: regions and enums; pass 2: the declarations (the second needs the dump of the first result);
    # pass 3 must change nothing
    for step in ("structure", "declarations", "verify"):
        ape = read_dump(dump_ape(repo, args.clang), ape_module_of)
        srcs = load_sources(repo, files)
        stats = Stats()
        an = Annotator(apple, ape, notes, srcs, stats)
        if step == "structure":
            an.plan_regions()
            an.plan_enums()
        else:
            an.plan_all()
            an.coverage()
        todo = pending(srcs)
        if args.check:
            for p in sorted(todo):
                print("would change: %s (%d edits)" % (p, len(todo[p].edits)))
            if step == "structure" and todo:
                sys.exit(1)
            if step == "declarations":
                sys.exit(1 if todo else 0)
        if step == "verify":
            if todo:
                print("not idempotent: %s" % ", ".join(sorted(todo)))
                for p, s in sorted(todo.items()):
                    for off, delete, insert, _ in sorted(s.edits):
                        ln = s.line_of(off)
                        print("  %s:%d: replace %r by %r in: %s" % (p, ln, s.text[off:off + delete], insert,
                                                                   s.text.split("\n")[ln - 1].strip()))
                sys.exit(1)
            report(args, repo, apple, ape, total, an, srcs)
            break
        n = write_all(repo, srcs)
        for k, v in stats.c.items():
            total.c[k] = total.c.get(k, 0) + v if step == "structure" or k not in ("headers with a region",) else v
        for k, v in stats.lists.items():
            total.lists.setdefault(k, []).extend(v)
        changed.append("%s: %d headers written" % (step, n))
    print("\n".join(changed))


def report(args, repo, apple, ape, total, an, srcs):
    S = an.S
    # the last (verifying) pass saw everything that is declared: its counters are the picture of the end state, the
    # earlier passes have the numbers of what was added
    lines = ["Report of tools/swift-headers/annotate_headers.py", ""]
    lines.append("== What this run added (nothing on a header tree which is already annotated) ==")
    for k in sorted(total.c):
        if "ApeKitten only" in k or "matched" in k or "Apple" in k or k in ("Foundation members", "AppKit members") or \
                k.endswith((" class", " protocol", " globals", " functions")):
            continue
        lines.append("  %-70s %d" % (k, total.c[k]))
    lines.append("")
    lines.append("== Declarations of ApeKitten (end state) ==")
    for m in MODULES:
        for what, plural in (("class", "classes"), ("protocol", "protocols")):
            lines.append("  %s %s: %d, matched with Apple: %d" % (
                m, plural, S.c.get("%s %s" % (m, what), 0), S.c.get("%s %s matched" % (m, what), 0)))
        lines.append("  %s members: %d, matched: %d, ApeKitten only: %d" % (
            m, S.c.get("%s members" % m, 0), S.c.get("%s members matched" % m, 0), S.c.get("%s members ApeKitten only" % m, 0)))
        lines.append("  %s globals: %d, matched: %d; functions: %d, matched: %d" % (
            m, S.c.get("%s globals" % m, 0), S.c.get("%s globals matched" % m, 0),
            S.c.get("%s functions" % m, 0), S.c.get("%s functions matched" % m, 0)))
        lines.append("  %s Apple classes without a counterpart: %d, protocols: %d, enums: %d; Apple members missing in "
                     "matched classes: %d, Apple enum constants missing: %s" % (
                         m, S.c.get("%s Apple class without ApeKitten counterpart" % m, 0),
                         S.c.get("%s Apple protocol without ApeKitten counterpart" % m, 0),
                         S.c.get("%s Apple enums without ApeKitten counterpart" % m, 0),
                         S.c.get("%s Apple members missing in ApeKitten" % m, 0),
                         S.c.get("Apple enum constants missing in ApeKitten", 0)))
    lines.append("")
    lists = {}
    for k, v in total.lists.items():
        lists.setdefault(k, []).extend(v)
    for k, v in S.lists.items():
        lists.setdefault(k, []).extend(v)
    for key in sorted(lists):
        items = sorted(set(lists[key]))
        lines.append("--- %s (%d)" % (key, len(items)))
        lines.extend("  " + x for x in items)
        lines.append("")
    path = args.report or os.path.join(repo, "build", "swift-headers-report.txt")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    head = [l for l in lines if not l.startswith("---") and not l.startswith("  ") or True][:40]
    print("\n".join(lines[:next(i for i, x in enumerate(lines) if x.startswith("---"))]))
    print("(full report: %s)" % path)


if __name__ == "__main__":
    main()
