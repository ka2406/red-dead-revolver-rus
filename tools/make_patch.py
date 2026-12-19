"""Build rdr-rus.patch: block-level (2048 B) diff of the English Xbox files -> Russian files.
Format (little endian):
  b'RDRRUS' u16 version, u32 nfiles
  per file: u16 n + utf8 path (relative to the port folder, '/' separators)
            u8 flags (1 = optional), u64 base_size, 20 B base_sha1, u64 tgt_size, 20 B tgt_sha1,
            u64 clen, clen bytes raw-deflate of ops
  ops: u8 0 = COPY  u32 src_block u32 n   (n blocks from the base file)
       u8 1 = DATA  u32 n then n*2048 bytes
       u8 2 = END
"""
import sys, os, struct, hashlib, zlib, json
B = 2048
def sha(b): return hashlib.sha1(b).digest()
def blocks(d):
    return [d[i:i + B].ljust(B, b'\0') for i in range(0, len(d), B)]
def diff(base, tgt):
    idx = {}
    for i, blk in enumerate(blocks(base)):
        idx.setdefault(hashlib.blake2b(blk, digest_size=16).digest(), i)
    ops = []
    for j, blk in enumerate(blocks(tgt)):
        i = idx.get(hashlib.blake2b(blk, digest_size=16).digest())
        if i is not None and base[i * B:i * B + B].ljust(B, b'\0') == blk:
            if ops and ops[-1][0] == 0 and ops[-1][1] + ops[-1][2] == i: ops[-1][2] += 1
            else: ops.append([0, i, 1])
        else:
            if ops and ops[-1][0] == 1: ops[-1][1].append(blk)
            else: ops.append([1, [blk]])
    out = bytearray()
    for op in ops:
        if op[0] == 0: out += struct.pack('<BII', 0, op[1], op[2])
        else: out += struct.pack('<BI', 1, len(op[1])) + b''.join(op[1])
    out += b'\x02'
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    return c.compress(bytes(out)) + c.flush()
plan = json.load(open(sys.argv[1], encoding='utf-8-sig'))   # [[path, base_file, target_file, optional], ...]
out = bytearray(b'RDRRUS' + struct.pack('<HI', 1, len(plan)))
for path, bf, tf, opt in plan:
    base = open(bf, 'rb').read(); tgt = open(tf, 'rb').read()
    comp = diff(base, tgt)
    p = path.encode()
    out += struct.pack('<H', len(p)) + p + struct.pack('<BQ', 1 if opt else 0, len(base)) + sha(base)
    out += struct.pack('<Q', len(tgt)) + sha(tgt) + struct.pack('<Q', len(comp)) + comp
    print(f'{path}: {len(tgt) >> 10} KB -> patch {len(comp) >> 10} KB', flush=True)
open(sys.argv[2], 'wb').write(out)
print('TOTAL', len(out) >> 10, 'KB')

