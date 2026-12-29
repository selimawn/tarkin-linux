#!/usr/bin/env python3
"""Generate the FIT source (.its) for the Tarkin USB installer and internal Linux payloads.

Structure mirrors the official ChromeOS R156 Tarkin FIT (tarkin-sku-map.json):
 - one kernel image (arm64 Image, LZ4 frame, independent blocks: the only formats
   depthcharge src/boot/fit.c accepts are none/lzma/lz4),
 - one base DTB + Tarkin DTBOs, uncompressed (depthcharge applies the overlays itself
   with dt_apply_overlay(), in the order listed in each config's 'fdt' property),
 - one uncompressed-in-FIT ramdisk (fit.c refuses ramdisk compression != none; the
   payload itself is a gzip cpio which the kernel unpacks, CONFIG_RD_GZIP=y),
 - the 21 official Tarkin configurations with their exact google,tarkin-skuN lists,
 - a fallback 'conf-generic' (compatible google,tarkin, base + kb-cm1406) set as default.
"""
import json,sys
from pathlib import Path
skumap,kernel,ramdisk,dtdir,out=sys.argv[1:6]
m=json.load(open(skumap))
files=[]
for c in m['configs']:
    for f in c['fdt']:
        if f not in files: files.append(f)
GENERIC=['mt8189-skywalker-tarkin.dtb','mt8189-skywalker-tarkin-kb-cm1406.dtbo']
for f in GENERIC: assert f in files
base=[f for f in files if f.endswith('.dtb')]; ovl=[f for f in files if f.endswith('.dtbo')]
assert base==['mt8189-skywalker-tarkin.dtb'],base
node={}
L=['/dts-v1/;','/ {','\tdescription = "Tarkin Linux boot image";','\t#address-cells = <1>;','\timages {']
L+=['\t\tkernel {','\t\t\tdescription = "Tarkin Linux ARM64 kernel";',f'\t\t\tdata = /incbin/("{kernel}");',
    '\t\t\ttype = "kernel_noload";','\t\t\tarch = "arm64";','\t\t\tos = "linux";','\t\t\tcompression = "lz4";','\t\t\tload = <0>;','\t\t\tentry = <0>;','\t\t};']
L+=['\t\tramdisk-1 {','\t\t\tdescription = "Tarkin early userspace (gzip cpio)";',f'\t\t\tdata = /incbin/("{ramdisk}");',
    '\t\t\ttype = "ramdisk";','\t\t\tarch = "arm64";','\t\t\tos = "linux";','\t\t\tcompression = "none";','\t\t\tload = <0>;','\t\t\tentry = <0>;','\t\t};']
for i,f in enumerate(base,1):
    node[f]=f'fdt-{i}'
for i,f in enumerate(ovl,1):
    node[f]=f'fdto-{i}'
for f in base+ovl:
    L+=[f'\t\t{node[f]} {{',f'\t\t\tdescription = "{f}";',f'\t\t\tdata = /incbin/("{dtdir}/{f}");','\t\t\ttype = "flat_dt";','\t\t\tarch = "arm64";','\t\t\tcompression = "none";','\t\t};']
L+=['\t};','\tconfigurations {','\t\tdefault = "conf-generic";']
def conf(name,desc,compat,fdts):
    return [f'\t\t{name} {{',f'\t\t\tdescription = "{desc}";','\t\t\tcompatible = '+', '.join(f'"{c}"' for c in compat)+';',
            '\t\t\tkernel = "kernel";','\t\t\tramdisk = "ramdisk-1";','\t\t\tfdt = '+', '.join(f'"{node[f]}"' for f in fdts)+';','\t\t};']
for i,c in enumerate(m['configs'],1):
    L+=conf(f'conf-{i}',c['description'],c['compatible'],c['fdt'])
L+=conf('conf-generic','Generic Tarkin fallback (no SKU match): base + kb-cm1406 (TARKIN-FUTR = CM1406 per Google recovery catalog)',['google,tarkin'],GENERIC)
L+=['\t};','};','']
Path(out).write_text('\n'.join(L))
print(f'{len(m["configs"])+1} configurations, {len(base)} dtb, {len(ovl)} dtbo')
