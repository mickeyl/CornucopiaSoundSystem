import os, re, sys, struct, collections, json
from multiprocessing import Pool

def load(cfg):
    players = []
    name = None
    for line in open(cfg, 'rb').read().decode('latin-1').splitlines():
        t = line.split()
        if not t: continue
        if len(t) == 1 and not re.fullmatch(r'[0-9A-Fa-f]{2}|\?\?|END|AND', t[0]):
            name = t[0]; continue
        if not all(re.fullmatch(r'[0-9A-Fa-f]{2}|\?\?|END|AND', x) for x in t):
            name = line.strip(); continue
        pat = b''
        for x in t:
            if x == 'END': break
            if x == 'AND': pat += b'.*?'
            elif x == '??': pat += b'.'
            else: pat += re.escape(bytes([int(x, 16)]))
        players.append((name, re.compile(pat, re.S)))
    return players

P = None
def init(cfg):
    global P
    P = load(cfg)

def scan(path):
    d = open(path, 'rb').read()
    magic = d[:4]
    if magic not in (b'PSID', b'RSID'): return None
    ver, doff, load_, init_, play, songs, start, speed = struct.unpack('>HHHHHHHI', d[4:22])
    flags = struct.unpack('>H', d[0x76:0x78])[0] if ver >= 2 else 0
    sid2 = d[0x7a] if ver >= 3 else 0
    clock = (flags >> 2) & 3
    mask = (1 << min(songs, 32)) - 1
    easy = magic == b'PSID' and (speed & mask) == 0 and clock in (1, 3) and sid2 == 0 and play != 0 and not (flags & 1)
    body = d[doff:]
    hits = []
    for name, rx in P:
        if name in hits: continue
        if rx.search(body): hits.append(name)
    return (path, magic.decode(), easy, hits)

if __name__ == '__main__':
    cfg, root, out = sys.argv[1:4]
    files = [os.path.join(d, f) for d, _, fs in os.walk(root) for f in fs if f.lower().endswith('.sid')]
    with Pool(initializer=init, initargs=(cfg,)) as pool:
        res = [r for r in pool.imap_unordered(scan, files, chunksize=200) if r]
    json.dump(res, open(out, 'w'))
    print('scanned', len(res))
