#!/usr/bin/env python3
"""po2mo.py - compile a gettext .po file to .mo (like msgfmt, no fuzzy).

Used by install-kde-translations.ps1 when gettext's msgfmt is not around.
Usage: python po2mo.py input.po output.mo
"""
import ast
import struct
import sys


def parse(path):
    entries = {}
    cur = {}
    key = None
    fuzzy = False

    def flush():
        nonlocal cur, fuzzy
        if "msgid" in cur and not fuzzy:
            msgid = cur["msgid"]
            if "msgctxt" in cur:
                msgid = cur["msgctxt"] + "\x04" + msgid
            if "msgid_plural" in cur:
                msgid += "\x00" + cur["msgid_plural"]
                n = 0
                strs = []
                while f"msgstr[{n}]" in cur:
                    strs.append(cur[f"msgstr[{n}]"])
                    n += 1
                msgstr = "\x00".join(strs)
            else:
                msgstr = cur.get("msgstr", "")
            if msgstr.replace("\x00", ""):
                entries[msgid] = msgstr
        cur = {}
        fuzzy = False

    with open(path, encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line:
                flush()
                key = None
                continue
            if line.startswith("#~"):
                continue
            if line.startswith("#,"):
                if "fuzzy" in line:
                    fuzzy = True
                continue
            if line.startswith("#"):
                continue
            if line.startswith('"'):
                if key:
                    cur[key] += ast.literal_eval(line)
                continue
            word, _, rest = line.partition(" ")
            if word in ("msgctxt", "msgid") and "msgid" in cur and word != "msgid_plural":
                if word == "msgctxt" or "msgctxt" not in cur or "msgstr" in cur or "msgstr[0]" in cur:
                    flush()
            key = word
            cur[key] = ast.literal_eval(rest)
    flush()
    return entries


def write_mo(entries, path):
    keys = sorted(entries)
    ids = b""
    strs = b""
    offsets = []
    for k in keys:
        kb = k.encode("utf-8")
        vb = entries[k].encode("utf-8")
        offsets.append((len(ids), len(kb), len(strs), len(vb)))
        ids += kb + b"\x00"
        strs += vb + b"\x00"
    n = len(keys)
    keystart = 7 * 4 + 16 * n
    valuestart = keystart + len(ids)
    koffsets = []
    voffsets = []
    for o1, l1, o2, l2 in offsets:
        koffsets += [l1, o1 + keystart]
        voffsets += [l2, o2 + valuestart]
    out = struct.pack("Iiiiiii", 0x950412DE, 0, n, 7 * 4, 7 * 4 + n * 8, 0, 0)
    out += struct.pack(f"{len(koffsets)}i", *koffsets)
    out += struct.pack(f"{len(voffsets)}i", *voffsets)
    out += ids + strs
    with open(path, "wb") as f:
        f.write(out)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    write_mo(parse(sys.argv[1]), sys.argv[2])
