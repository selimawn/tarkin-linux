#!/usr/bin/env python3
"""Patch MediaTek MT8189 SCP firmware (scp.img 9a0dfa3) to fix the 256 KiB
single-core HEVC INIT buffer overrun in h265_init_instance_ctx().

Root cause (docs/HEVC-AV1-HW.md & docs/HEVC-SINGLE-CORE-BRINGUP.md):
  h265_dec_srv_param at 0x0073d6b8 has size 0x221398 (ends at 0x0095ea50).
  h265_init_instance_ctx() places inst at 0x0074d2e8 (0x2558), buf1 at
  0x0074f840 (0x20f210, ends at 0x0095ea50), and buf2 at 0x0095ea80 (0x3fff0),
  causing vdec_h265_init_rom() to memset 256 KiB over VP9/H.264/venc globals
  and fault on the RISC-V PMP/PMA ceiling at __dram_end (0x0098b000).

Fix (18 bytes written across 4 fields, 13 non-identical bytes, zero relinking):
  mtk_scp.c already allocates MAX_CODE_SIZE = 5 MiB (SCP vaddr 0x00700000 ..
  0x00c00000) inside the 41 MiB scp@50000000 reserved-memory region.
  1. Extend PH[9].p_memsz from 0x0028a494 to 0x00300000 (ends at 0x00a00000).
  2. Raise RC_PMA[5].addr (file 0x28e38) and RC_PMP[6].addr (file 0x28ed4)
     from 0x0098b000 to 0x00a00000.
  3. Replace `c.add a2, a1; andi a2, a2, -64` (6 bytes at vaddr 0x007086b4,
     file 0x346b4) with `lui a2, 0x990; c.nop`, placing buf2 (0x3fff0 bytes)
     cleanly at 0x00990000 .. 0x009cfff0.
"""
import hashlib
import struct
import sys

ORIG_SHA256 = "7b1d56bfe34db620be411e72a56b5bdc981e88fce5664b73a5d270ae9d821f23"
NEW_DRAM_END = 0x00A00000
NEW_PH9_MEMSZ = NEW_DRAM_END - 0x00700000  # 0x00300000
NEW_BUF2_ADDR = 0x00990000                 # buf2: 0x00990000..0x009cfff0


def patch_firmware(data: bytes) -> bytes:
    sha = hashlib.sha256(data).hexdigest()
    if sha != ORIG_SHA256:
        raise ValueError(f"unexpected input scp.img sha256: {sha} (expected {ORIG_SHA256})")

    buf = bytearray(data)

    # 1. PH[9] (DRAM PT_LOAD) p_memsz at e_phoff + 9 * e_phentsize + 20
    e_phoff, _, _, _, e_phentsize, e_phnum = struct.unpack_from("<IIIHHH", buf, 28)
    assert e_phnum >= 10
    ph9_off = e_phoff + 9 * e_phentsize
    p_type, p_off, p_vaddr, p_paddr, p_filesz, p_memsz = struct.unpack_from("<6I", buf, ph9_off)
    assert (p_type, p_vaddr, p_paddr, p_memsz) == (1, 0x00700000, 0x50000000, 0x0028A494)
    struct.pack_into("<I", buf, ph9_off + 20, NEW_PH9_MEMSZ)

    # 2. RC_PMA[5].addr (file 0x28e38) and RC_PMP[6].addr (file 0x28ed4)
    for off in (0x28E38, 0x28ED4):
        cur = struct.unpack_from("<I", buf, off)[0]
        assert cur == 0x0098B000, f"expected 0x0098b000 at 0x{off:x}, got 0x{cur:08x}"
        struct.pack_into("<I", buf, off, NEW_DRAM_END)

    # 3. h265_init_instance_ctx + 0x16 (vaddr 0x007086b4 -> file 0x346b4)
    code_off = 0x2C000 + 0x86B4
    orig_insns = bytes(buf[code_off : code_off + 6])
    assert orig_insns == bytes.fromhex("2e96137606fc"), f"unexpected bytes: {orig_insns.hex()}"
    # lui a2 (x12), 0x990 -> (0x990 << 12) | (12 << 7) | 0x37 = 0x00990637; c.nop -> 0x0001
    lui_a2 = (NEW_BUF2_ADDR & 0xFFFFF000) | (12 << 7) | 0x37
    buf[code_off : code_off + 6] = struct.pack("<IH", lui_a2, 0x0001)

    return bytes(buf)


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(f"Usage: {sys.argv[0]} <input-scp.img> <output-scp-hevc.img>")
    inp, outp = sys.argv[1], sys.argv[2]
    with open(inp, "rb") as f:
        raw = f.read()
    patched = patch_firmware(raw)
    diffs = sum(1 for a, b in zip(raw, patched) if a != b)
    with open(outp, "wb") as f:
        f.write(patched)
    print(f"patched {outp}: {len(patched)} bytes ({diffs} bytes changed), sha256={hashlib.sha256(patched).hexdigest()}")


if __name__ == "__main__":
    main()
