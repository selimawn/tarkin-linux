#!/usr/bin/env python3
"""Set a fixed GPT disk GUID in both GPT headers of an image FILE and recompute header CRC32 (reproducible builds)."""
import sys,struct,uuid,zlib,os
p,g=sys.argv[1],uuid.UUID(sys.argv[2]); assert not p.startswith('/dev/')
n=os.path.getsize(p)//512
with open(p,'r+b') as f:
    for lba in (1,n-1):
        f.seek(lba*512); h=bytearray(f.read(512)); assert h[:8]==b'EFI PART'
        hs=struct.unpack_from('<I',h,12)[0]; h[56:72]=g.bytes_le; struct.pack_into('<I',h,16,0)
        struct.pack_into('<I',h,16,zlib.crc32(bytes(h[:hs]))&0xffffffff); f.seek(lba*512); f.write(h)
