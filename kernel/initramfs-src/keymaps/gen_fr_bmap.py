#!/usr/bin/env python3
"""Generate AZERTY fr.bmap for busybox loadkmap from the kernel defkeymap.c_shipped."""
import re, struct, sys
from pathlib import Path

def main():
    src = Path(sys.argv[1] if len(sys.argv) > 1 else
               "/workspace/tarkin-audit/kernel-build/src/linux/drivers/tty/vt/defkeymap.c_shipped")
    if not src.is_file():
        sys.exit(f"defkeymap introuvable: {src}")
    text = src.read_text()
    maps = {}
    for name, body in re.findall(r"unsigned short (\w+)\[NR_KEYS\] = \{([^}]+)\};", text):
        maps[name] = [int(x, 0) for x in re.findall(r"0x[0-9a-fA-F]+", body)]

    KT_LATIN, KT_LETTER = 0, 11
    def K(t, v): return ((t & 0xff) << 8) | (v & 0xff)
    def L(ch): return K(KT_LETTER, ch if isinstance(ch, int) else ord(ch))
    def C(ch): return K(KT_LATIN, ch if isinstance(ch, int) else ord(ch))

    EACUTE, EGRAVE, CCEDIL, AGRAVE, UGRAVE = 0xe9, 0xe8, 0xe7, 0xe0, 0xf9
    DEGREE, TWOSUP, STERLING, SECTION, MU = 0xb0, 0xb2, 0xa3, 0xa7, 0xb5
    EURO, DIAERESIS = 0xa4, 0xa8

    fr = {
        2: (C('&'), C('1'), C('1')),
        3: (C(EACUTE), C('2'), C('~')),
        4: (C('"'), C('3'), C('#')),
        5: (C("'"), C('4'), C('{')),
        6: (C('('), C('5'), C('[')),
        7: (C('-'), C('6'), C('|')),
        8: (C(EGRAVE), C('7'), C('`')),
        9: (C('_'), C('8'), C('\\')),
        10: (C(CCEDIL), C('9'), C('^')),
        11: (C(AGRAVE), C('0'), C('@')),
        12: (C(')'), C(DEGREE), C(']')),
        13: (C('='), C('+'), C('}')),
        16: (L('a'), L('A'), None),
        17: (L('z'), L('Z'), None),
        18: (L('e'), L('E'), C(EURO)),
        19: (L('r'), L('R'), None),
        20: (L('t'), L('T'), None),
        21: (L('y'), L('Y'), None),
        22: (L('u'), L('U'), None),
        23: (L('i'), L('I'), None),
        24: (L('o'), L('O'), None),
        25: (L('p'), L('P'), None),
        26: (C('^'), C(DIAERESIS), None),
        27: (C('$'), C(STERLING), C(EURO)),
        30: (L('q'), L('Q'), None),
        31: (L('s'), L('S'), None),
        32: (L('d'), L('D'), None),
        33: (L('f'), L('F'), None),
        34: (L('g'), L('G'), None),
        35: (L('h'), L('H'), None),
        36: (L('j'), L('J'), None),
        37: (L('k'), L('K'), None),
        38: (L('l'), L('L'), None),
        39: (L('m'), L('M'), None),
        40: (C(UGRAVE), C('%'), None),
        41: (C(TWOSUP), C('~'), None),
        43: (C('*'), C(MU), None),
        44: (L('w'), L('W'), None),
        45: (L('x'), L('X'), None),
        46: (L('c'), L('C'), None),
        47: (L('v'), L('V'), None),
        48: (L('b'), L('B'), None),
        49: (L('n'), L('N'), None),
        50: (C(','), C('?'), None),
        51: (C(';'), C('.'), None),
        52: (C(':'), C('/'), None),
        53: (C('!'), C(SECTION), None),
        86: (C('<'), C('>'), None),
    }
    plain, shift, altgr = maps['plain_map'][:], maps['shift_map'][:], maps['altgr_map'][:]
    for kc, (p, s, a) in fr.items():
        if p is not None: plain[kc] = p
        if s is not None: shift[kc] = s
        if a is not None: altgr[kc] = a
    tables = {
        0: plain, 1: shift, 2: altgr,
        4: maps['ctrl_map'], 5: maps['shift_ctrl_map'],
        8: maps['alt_map'], 12: maps['ctrl_alt_map'],
    }
    outdir = Path(__file__).resolve().parent

    def write_bmap(path, nkeys):
        flags = bytearray(256)
        chunks = []
        for idx in sorted(tables):
            flags[idx] = 1
            vals = tables[idx][:nkeys] + [0xf200] * max(0, nkeys - len(tables[idx]))
            chunks.append(struct.pack('<' + 'H' * nkeys, *vals[:nkeys]))
        path.write_bytes(b'bkeymap' + bytes(flags) + b''.join(chunks))

    write_bmap(outdir / 'fr.bmap', 128)
    write_bmap(outdir / 'fr-nrkeys256.bmap', 256)
    print('wrote', outdir / 'fr.bmap', outdir / 'fr-nrkeys256.bmap')

if __name__ == '__main__':
    main()
