#!/usr/bin/env python3
"""Sets or removes Sea Power's Steam launch option in every Steam user's localconfig.vdf.

    python3 launch_option.py set|unset [-NonInteractive] <steam root> [<steam root> ...]

Steam keeps the option in userdata/<id>/config/localconfig.vdf under
UserLocalConfigStore > Software > Valve > Steam > apps > 1286220 > LaunchOptions.
Steam rewrites that file when it closes, so rig.sh only calls this while Steam is not running.
A copy of each file goes next to it as localconfig.vdf.rig-bak before the first change.
"""
import glob
import os
import shutil
import sys

APPID = "1286220"
OPTION = 'WINEDLLOVERRIDES="winhttp=n,b" %command%'


def tokens(text):
    """Quoted strings, { and }; everything else is skipped. Strings stay raw (escapes as written), so a
    file goes back out byte for byte apart from the one value this script writes."""
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            yield ("s", text[i + 1:j])
            i = j + 1
        elif c in "{}":
            yield (c, c)
            i += 1
        elif text.startswith("//", i):
            nl = text.find("\n", i)
            i = n if nl == -1 else nl
        else:
            i += 1


def parse(text):
    """VDF into nested lists of [key, value] pairs, so order and case stay as Steam wrote them."""
    stack, cur, key = [], [], None
    for kind, val in tokens(text):
        if kind == "s":
            if key is None:
                key = val
            else:
                cur.append([key, val])
                key = None
        elif kind == "{":
            child = []
            cur.append([key, child])
            stack.append(cur)
            cur, key = child, None
        else:
            cur = stack.pop()
    return cur


def dump(node, depth=0):
    lines = []
    for k, v in node:
        tab = "\t" * depth
        if isinstance(v, list):
            lines.append(f'{tab}"{k}"')
            lines.append(tab + "{")
            lines.extend(dump(v, depth + 1))
            lines.append(tab + "}")
        else:
            lines.append(f'{tab}"{k}"\t\t"{v}"')
    return lines


def child(node, name, create):
    for pair in node:
        if pair[0].lower() == name.lower() and isinstance(pair[1], list):
            return pair[1]
    if not create:
        return None
    new = []
    node.append([name, new])
    return new


def change(path, mode):
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        root = parse(f.read())
    node = root
    for name in ("UserLocalConfigStore", "Software", "Valve", "Steam", "apps", APPID):
        node = child(node, name, create=(mode == "set"))
        if node is None:
            return "no entry, nothing to remove"
    node[:] = [p for p in node if p[0].lower() != "launchoptions"]
    if mode == "set":
        # the one value written here, escaped the way Steam writes it
        node.append(["LaunchOptions", OPTION.replace("\\", "\\\\").replace('"', '\\"')])
    bak = path + ".rig-bak"
    if not os.path.exists(bak):
        shutil.copy2(path, bak)
    with open(path, "w", encoding="utf-8", errors="surrogateescape", newline="\n") as f:
        f.write("\n".join(dump(root)) + "\n")
    return "set" if mode == "set" else "removed"


def main():
    args = sys.argv[1:]
    unattended = "-NonInteractive" in args
    if unattended:
        args.remove("-NonInteractive")
    if len(args) < 2 or args[0] not in ("set", "unset"):
        sys.exit(__doc__)

    def targets():
        return sorted(os.path.realpath(path) for root in args[1:] for path in
                      glob.glob(os.path.join(glob.escape(root), "userdata", "*", "config", "localconfig.vdf")))

    paths = targets()
    if not paths:
        sys.exit("no localconfig.vdf found: start Steam once and sign in first")
    if not unattended:
        print(f"{args[0]} Sea Power's launch option in:", *paths, sep="\n")
        if input("Proceed? [y/N] ").lower() not in ("y", "yes"):
            sys.exit("Cancelled. No changes made.")
        if paths != targets():
            sys.exit("Steam account files changed. Review and retry.")
    for path in paths:
        print(f"{path}: {change(path, args[0])}")


if __name__ == "__main__":
    main()
