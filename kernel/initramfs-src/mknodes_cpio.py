import sys
def ent(name,mode,maj=0,mino=0,ino=1):
    n=name.encode()+b'\0'
    h='070701'+''.join('%08X'%v for v in (ino,mode,0,0,1,0,0,0,0,maj,mino,len(n),0))
    b=h.encode()+n; b+=b'\0'*((4-len(b)%4)%4); return b
o=ent('dev',0o040755,ino=1)+ent('dev/console',0o020600,5,1,ino=2)+ent('dev/null',0o020666,1,3,ino=3)
o+=ent('TRAILER!!!',0,ino=0); o+=b'\0'*((512-len(o)%512)%512); sys.stdout.buffer.write(o)
