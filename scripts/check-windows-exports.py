#!/usr/bin/env python3
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

"""Checks what libapekitten.dll exports: every class, function and constant which the public headers declare, and
nothing which is in the list of excluded symbols (scripts/windows-excluded-symbols.sh).

Usage: check-windows-exports.py [--stamp FILE] --readobj LLVM_READOBJ --excluded FILE --root APEKITTEN DLL -- CLANG [FLAGS...]

CLANG lists the declarations of the headers (-extract-api). An import of a missing symbol is an error of the linker in
the program which uses it; this check finds it before there is such a program. Python 3.6 or later, no other modules.
"""

import argparse
import json
import os
import subprocess
import sys
import tempfile

# Folders and prefixes of headers which only ApeKitten itself includes
PRIVATE_FOLDERS = {'win32', 'gtk', 'gtk3', 'gtk4', 'posix', 'PDF'}
PRIVATE_PREFIXES = ('_', 'CR')


def public_headers(root):
    headers = []
    for top in ('ApeKitten', os.path.join('runtime', 'objc')):
        for folder, folders, names in os.walk(os.path.join(root, top)):
            folders[:] = sorted(set(folders) - PRIVATE_FOLDERS)
            headers += [os.path.join(folder, name) for name in sorted(names)
                        if name.endswith('.h') and not name.startswith(PRIVATE_PREFIXES)]
    return headers


def declared_symbols(clang, root):
    """The names of the symbols which the public headers promise"""
    headers = public_headers(root)
    with tempfile.TemporaryDirectory() as folder:
        output = os.path.join(folder, 'api.json')
        subprocess.run(clang + ['-w', '-extract-api', '-x', 'objective-c-header'] + headers + ['-o', output], check=True)
        with open(output, encoding='utf-8') as file:
            symbols = json.load(file)['symbols']
    classes, others = set(), set()
    for symbol in symbols:
        kind = symbol['kind']['identifier'].split('.', 1)[1]
        name = symbol['names']['title']
        words = ''.join(part['spelling'] for part in symbol.get('declarationFragments', [])).split()
        if kind == 'class':
            classes.add('$_OBJC_CLASS_' + name)
        elif kind in ('func', 'var') and 'inline' not in words and 'static' not in words:
            others.add(name)
    return classes, others


def exported_symbols(readobj, dll):
    lines = subprocess.run([readobj, '--coff-exports', dll], check=True, stdout=subprocess.PIPE,
                           universal_newlines=True).stdout.splitlines()
    return {line.split('Name: ', 1)[1].strip() for line in lines if 'Name: ' in line}


def main():
    arguments = sys.argv[1:]
    if '--' not in arguments:
        sys.exit(__doc__)
    split = arguments.index('--')
    parser = argparse.ArgumentParser(usage=__doc__)
    parser.add_argument('--stamp')
    parser.add_argument('--readobj', required=True)
    parser.add_argument('--excluded', required=True)
    parser.add_argument('--root', required=True)
    parser.add_argument('dll')
    options = parser.parse_args(arguments[:split])

    exported = exported_symbols(options.readobj, options.dll)
    classes, others = declared_symbols(arguments[split + 1:], options.root)
    if len(classes) < 100 or len(others) < 100:
        sys.exit('check-windows-exports.py: only {} classes and {} functions and constants found in the headers'.format(
            len(classes), len(others)))
    with open(options.excluded, encoding='utf-8') as file:
        excluded = {line.strip().split('=', 1)[1] for line in file if '=' in line}

    missing = sorted((classes | others) - exported)
    foreign = sorted(exported & excluded)
    for title, names in (('declared in a public header, but not exported', missing),
                         ('exported, but a symbol of a library of the system', foreign)):
        for name in names:
            print('{}: error: {}: {}'.format(options.dll, title, name), file=sys.stderr)
    if missing or foreign:
        sys.exit(1)
    print('{}: {} exports, all {} classes and {} functions and constants of the public headers among them'.format(
        os.path.basename(options.dll), len(exported), len(classes), len(others)))
    if options.stamp:
        with open(options.stamp, 'w', encoding='utf-8'):
            pass


main()
