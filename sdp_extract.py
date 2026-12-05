#!/usr/bin/env python3
"""Extract selected files from a rapid .sdp package.  usage: sdp_extract.py <datadir> <md5> <outdir> <path>..."""
import gzip, os, struct, sys
datadir, md5, outdir, *wanted = sys.argv[1:]
wanted = {w.lower() for w in wanted}
data = gzip.open(os.path.join(datadir, "packages", md5 + ".sdp")).read()
i = 0
while i < len(data):
    n = data[i]; i += 1
    name = data[i:i+n].decode(); i += n
    fmd5 = data[i:i+16].hex(); i += 16 + 4
    size = struct.unpack(">I", data[i:i+4])[0]; i += 4
    if not wanted or name.lower() in wanted:
        src = os.path.join(datadir, "pool", fmd5[:2], fmd5[2:] + ".gz")
        dst = os.path.join(outdir, name)
        os.makedirs(os.path.dirname(dst) or ".", exist_ok=True)
        with gzip.open(src) as f, open(dst, "wb") as o:
            o.write(f.read())
        print(name, size)
