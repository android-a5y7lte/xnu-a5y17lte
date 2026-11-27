import sys, time, mmap
mb=int(sys.argv[1]); secs=int(sys.argv[2])
b=[]
for i in range(mb):
    m=mmap.mmap(-1,1<<20); m.write(b"x"*(1<<20)); b.append(m)
print("hogging %d MB"%mb, flush=True)
time.sleep(secs)
