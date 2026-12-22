# reference of the firmware's overlay reader: .art -> 270x360 ARGB4444, stride 512
import sys,struct
def conv(path):
    d=open(path,'rb').read()
    for i in range(d[7]):
        w,h,lay,role,bits,fl,pe,_,po,ps,yo,ys=struct.unpack_from('<HHBBBBHHIIII',d,64+48*i)
        if (w,h)==(916,720): break
    pal=[d[po+4*k:po+4*k+4] for k in range(pe)]
    p4=[((a+8)//17)<<12|((r+8)//17)<<8|((g+8)//17)<<4|((b+8)//17) for r,g,b,a in pal]
    out=[0]*(512*360); row=[0]*w; o=yo
    for y in range(h):
        n=struct.unpack_from('<H',d,o)[0]; v=int.from_bytes(d[o+2:o+2+(n+7)//8],'little'); p=0;x=0
        def rd(k):
            nonlocal p
            r=(v>>p)&((1<<k)-1); p+=k; return r
        while x<w:
            c=rd(8)
            if c<128:
                for _ in range(c+1): row[x]=rd(bits); x+=1
            elif c<192:
                q=rd(bits)
                for _ in range((c&63)+1): row[x]=q; x+=1
            else: x+=(c&63)+1
        o+=(2+(n+7)//8+7)&~7
        if y&1==0:
            for c in range(270): out[(y//2)*512+c]=p4[row[188+2*c]]
    return out
if __name__=='__main__':
    import array; array.array('H',conv(sys.argv[1])).tofile(open(sys.argv[2],'wb'))
