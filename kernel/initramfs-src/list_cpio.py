import sys,gzip
d=open(sys.argv[1],'rb').read()
if d[:2]==b'\x1f\x8b': d=gzip.decompress(d)
i=0;arch=0
while i<len(d):
    if d[i:i+6]!=b'070701':
        i+=1; continue
    f=[int(d[i+6+8*k:i+14+8*k],16) for k in range(13)]
    ns=f[11]; name=d[i+110:i+110+ns-1].decode(); j=i+110+ns; j+=(-j)%4
    sz=f[6]; mode=f[1]
    if name=='TRAILER!!!': arch+=1; print('-- end archive',arch)
    else:
        extra=''
        if mode&0o170000==0o120000: extra=' -> '+d[j:j+sz].decode()
        print('%06o %8d %s%s%s'%(mode,sz,name,extra,(' dev %d:%d'%(f[9],f[10])) if mode&0o170000==0o020000 else ''))
    j+=sz; j+=(-j)%4; i=j
