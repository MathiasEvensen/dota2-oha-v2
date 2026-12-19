#!/usr/bin/env bash
# Syntax-check every Lua file under bots/ with LuaJIT (Dota bots run Lua 5.1 semantics).
set -u
cd "$(dirname "$0")/../bots" || exit 1
LUA=${LUA:-luajit}
fail=0
while IFS= read -r -d '' f; do
  if ! out=$("$LUA" -b "$f" /dev/null 2>&1); then
    echo "FAIL $f: $out"; fail=$((fail+1))
  fi
done < <(find . -name '*.lua' -print0)
echo "syntax failures: $fail"
[ "$fail" -eq 0 ]
