#!/usr/bin/env python3
"""One-off (idempotent) migration: lowercase every file/dir under bots/ and every
Lua string literal that is a module path, so the scripts load identically on
case-sensitive (Linux) and case-insensitive (Windows/macOS) filesystems.

Usage: python3 tools/lowercase_paths.py [--git]
"""
import os, re, subprocess, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'bots')
ROOT = os.path.normpath(ROOT)
USE_GIT = '--git' in sys.argv

DIRS = r'(botslib|funclib|fretbots|customize|buff|ts_libs|game)'
# A path-like literal: no whitespace, contains a known top-level dir as a path segment
PATH_RE = re.compile(r'^(?:bots[./]|/|game/)?[\w./-]*$')
SEG_RE = re.compile(r'(?:^|[./])' + DIRS + r'(?:[./]|$)', re.I)
LIT_RE = re.compile(r'''(?<!\\)(['"])((?:(?!\1)[^\\\n]|\\.)*)\1''')


def rename_tree():
    for dirpath, dirnames, filenames in os.walk(ROOT, topdown=False):
        for name in filenames + dirnames:
            low = name.lower()
            if name == low:
                continue
            src, dst = os.path.join(dirpath, name), os.path.join(dirpath, low)
            if os.path.exists(dst):
                print('COLLISION', src)
                continue
            if USE_GIT:
                subprocess.check_call(['git', 'mv', src, dst])
            else:
                os.rename(src, dst)


def fix_literal(m):
    q, inner = m.group(1), m.group(2)
    if inner != inner.lower() and PATH_RE.match(inner) and SEG_RE.search(inner) and ('/' in inner or '.' in inner):
        return q + inner.lower() + q
    return m.group(0)


def patch_sources():
    changed = 0
    for dirpath, _, filenames in os.walk(ROOT):
        for fn in filenames:
            if not fn.endswith('.lua'):
                continue
            p = os.path.join(dirpath, fn)
            with open(p, encoding='utf-8', errors='surrogateescape') as f:
                src = f.read()
            new = LIT_RE.sub(fix_literal, src)
            if new != src:
                with open(p, 'w', encoding='utf-8', errors='surrogateescape') as f:
                    f.write(new)
                changed += 1
    print('patched', changed, 'files')


if __name__ == '__main__':
    rename_tree()
    patch_sources()
