import os, struct, sys, collections
root = sys.argv[1]
c = collections.Counter()
n = 0
for d, _, fs in os.walk(root):
    for f in fs:
        if not f.lower().endswith('.sid'): continue
        with open(os.path.join(d, f), 'rb') as fh: h = fh.read(0x7c)
        magic = h[:4]
        if magic not in (b'PSID', b'RSID'): c['bad'] += 1; continue
        n += 1
        ver, doff, load, init, play, songs, start, speed = struct.unpack('>HHHHHHHI', h[4:22])
        flags = struct.unpack('>H', h[0x76:0x78])[0] if ver >= 2 else 0
        sid2 = h[0x7a] if ver >= 3 else 0
        sid3 = h[0x7b] if ver >= 4 else 0
        clock = (flags >> 2) & 3
        model = (flags >> 4) & 3
        c['magic:' + magic.decode()] += 1
        c['clock:' + ['unknown', 'PAL', 'NTSC', 'both'][clock]] += 1
        c['model:' + ['unknown', '6581', '8580', 'both'][model]] += 1
        multi = sid2 != 0
        if multi: c['multiSID'] += 1
        if sid3: c['3SID'] += 1
        if flags & 1: c['MUS/Compute'] += 1
        if flags & 2 and magic == b'PSID': c['PSID specific (not C64 compatible)'] += 1
        mask = (1 << min(songs, 32)) - 1
        anyCIA = (speed & mask) != 0
        allVBI = (speed & mask) == 0
        if magic == b'PSID':
            c['PSID speed any CIA' if anyCIA else 'PSID speed all VBI'] += 1
            if play == 0: c['PSID play=0 (installs own IRQ)'] += 1
        easy = magic == b'PSID' and allVBI and clock in (1, 3) and not multi and play != 0 and not (flags & 1)
        if easy: c['HEADER-EASY: PSID, VBI, PAL/both, 1 SID, play!=0'] += 1
        easy2 = magic == b'PSID' and clock in (1, 3) and not multi and not (flags & 1)
        if easy2: c['PSID, PAL/both, 1 SID (any speed flag)'] += 1
        c['subtunes'] += songs
print('files', n)
for k, v in sorted(c.items()): print(f'{k:55s} {v:7d} {100*v/n:5.1f}%')
