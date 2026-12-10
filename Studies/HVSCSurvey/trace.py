import os, sys, struct, json, random, collections
from multiprocessing import Pool
from py65.devices.mpu6502 import MPU

EXITS = {0xEA31, 0xEA81, 0xEA7E, 0xFEBC}
FRAMES = 1500

def parse(path):
    d = open(path, 'rb').read()
    if d[:4] not in (b'PSID', b'RSID'): return None
    ver, doff, load, init, play, songs, start, speed = struct.unpack('>HHHHHHHI', d[4:22])
    flags = struct.unpack('>H', d[0x76:0x78])[0] if ver >= 2 else 0
    sid2 = d[0x7a] if ver >= 3 else 0
    body = d[doff:]
    if load == 0:
        load = body[0] | body[1] << 8
        body = body[2:]
    if init == 0: init = load
    return dict(magic=d[:4].decode(), load=load, init=init, play=play, songs=songs, start=max(1, start), speed=speed, flags=flags, sid2=sid2, body=body)

def call(mpu, mem, addr, a, limit, sent):
    mpu.sp = 0xFF
    mem[0x1FF] = (sent - 1) >> 8; mem[0x1FE] = (sent - 1) & 0xFF; mpu.sp = 0xFD
    mpu.pc = addr; mpu.a = a; mpu.x = 0; mpu.y = 0; mpu.p = 0x24
    step = mpu.step
    for _ in range(limit):
        pc = mpu.pc
        if pc == sent or pc in EXITS: return True
        step()
    return False

def setup(t):
    mem = [0] * 0x10000
    body = t['body'][:0x10000 - t['load']]
    mem[t['load']:t['load'] + len(body)] = list(body)
    mem[1] = 0x37
    mem[0xDC04] = 0x25; mem[0xDC05] = 0x40
    end = t['load'] + len(body)
    sent = 0x0334 if not (t['load'] <= 0x0334 < end) else 0xCFF0 if not (t['load'] <= 0xCFF0 < end) else 0x02A7
    mpu = MPU(memory=mem)
    return mpu, mem, sent

def cia(path):
    t = parse(path)
    mpu, mem, sent = setup(t)
    if not call(mpu, mem, t['init'], t['start'] - 1, 2_000_000, sent): return (path, None)
    latch = mem[0xDC04] | mem[0xDC05] << 8
    return (path, 19656 / (latch + 1))

def pwclass(seq):
    d = [b - a for a, b in zip(seq, seq[1:])]
    nz = [x for x in d if x]
    if not nz: return 'const'
    mags = collections.Counter(abs(x) for x in nz)
    dom, cnt = mags.most_common(1)[0]
    rev = sum(1 for a, b in zip(nz, nz[1:]) if (a > 0) != (b > 0))
    first = next(i for i, x in enumerate(d) if x)
    last = max(i for i, x in enumerate(d) if x)
    holes = sum(1 for x in d[first:last + 1] if x == 0)
    if len(nz) - cnt <= rev + 1 and holes <= 0.1 * (last - first + 1):
        return 'tri_up' if nz[0] > 0 else 'tri_down'
    return 'other'

def linclass(seq):
    d = [b - a for a, b in zip(seq, seq[1:])]
    nz = [x for x in d if x]
    if not nz: return 'const'
    if any((a > 0) != (b > 0) for a, b in zip(nz, nz[1:])): return 'other'
    mags = collections.Counter(abs(x) for x in nz)
    if len(nz) - mags.most_common(1)[0][1] > 2: return 'other'
    first = next(i for i, x in enumerate(d) if x)
    last = max(i for i, x in enumerate(d) if x)
    if sum(1 for x in d[first:last + 1] if x == 0) > 0.1 * (last - first + 1): return 'other'
    return 'linear'

def trace(path):
    t = parse(path)
    mpu, mem, sent = setup(t)
    if not call(mpu, mem, t['init'], t['start'] - 1, 3_000_000, sent): return (path, None)
    regs = []
    for f in range(FRAMES):
        if not call(mpu, mem, t['play'], 0, 60_000, sent): return (path, None)
        regs.append(mem[0xD400:0xD419])
    r = collections.Counter()
    onsets_all = []
    routed_onsets = []
    for v in range(3):
        b = v * 7
        ctrl = [x[b + 4] for x in regs]; pw = [(x[b + 2] | x[b + 3] << 8) & 0xFFF for x in regs]
        ad = [x[b + 5] for x in regs]; sr = [x[b + 6] for x in regs]
        on = [i for i in range(FRAMES) if ctrl[i] & 1 and (i == 0 or not ctrl[i - 1] & 1)]
        onsets_all += on
        routed_onsets += [i for i in on if regs[i][0x17] & (1 << v)]
        if any(c & 8 for i, c in enumerate(ctrl) if c & 1): r['testbit_while_gated_frames'] += 1
        prev = None
        for i, o in enumerate(on):
            e = on[i + 1] if i + 1 < len(on) else FRAMES
            g = o
            while g < e and ctrl[g] & 1: g += 1
            if g - o < 2: continue
            r['notes'] += 1
            if any((ad[k], sr[k]) != (ad[k - 1], sr[k - 1]) for k in range(o + 2, g)): r['notes_adsr_midnote'] += 1
            ch = [k for k in range(o + 1, g) if (ctrl[k] & 0xFE) != (ctrl[k - 1] & 0xFE)]
            steps = (ch[-1] - o + 1) if ch else 1
            if steps > 32: r['notes_wave_gt32'] += 1
            if steps > 1: r['notes_wave_program'] += 1
            if any(ctrl[k] & 0x40 for k in range(o, g)):
                c = pwclass(pw[o:g])
                r['pulse_notes'] += 1; r['pulse_' + c] += 1
                if c != 'const' and prev is not None and prev[1] == (ad[o + 1], sr[o + 1]):
                    r['pulse_moving_pairs'] += 1
                    if abs(pw[o] - prev[0]) > 64: r['pulse_start_differs'] += 1
                prev = (pw[o], (ad[o + 1], sr[o + 1])) if c != 'const' else None
    if r['notes'] < 20: return (path, 'silent')
    cut = [x[0x16] << 3 | x[0x15] & 7 for x in regs]
    filt = [bool(x[0x17] & 7 and x[0x18] & 0x70) for x in regs]
    if sum(filt) > 25:
        r['filter_used'] = 1
        ro = sorted(set(routed_onsets)) + [FRAMES]
        iv = collections.Counter()
        for a, b2 in zip(ro, ro[1:]):
            if b2 - a < 3: continue
            iv[linclass(cut[a:b2])] += 1
            if any((regs[k][0x18] & 0x70, regs[k][0x17] >> 4) != (regs[k - 1][0x18] & 0x70, regs[k - 1][0x17] >> 4) for k in range(a + 2, b2)): iv['modechange'] += 1
        tot = iv['const'] + iv['linear'] + iv['other']
        if tot:
            if iv['other'] == 0 and iv['linear'] == 0: r['filter_static'] = 1
            elif iv['other'] <= 0.1 * tot: r['filter_linear_ok'] = 1
            else: r['filter_arbitrary'] = 1
            if iv['modechange'] > 0.1 * tot: r['filter_mode_res_midnote'] = 1
    vols = [x[0x18] & 15 for x in regs[50:]]
    if len(set(vols)) > 2: r['volume_modulated'] = 1
    ons = sorted(onsets_all)
    best = 1
    for k in range(2, 17):
        c = collections.Counter(o % k for o in ons)
        if c.most_common(1)[0][1] >= 0.95 * len(ons): best = k
    groove = False
    if best == 1:
        for a in range(2, 11):
            for b2 in range(2, 11):
                if a == b2: continue
                p = a + b2
                for off in range(p):
                    if sum(1 for o in ons if (o - off) % p in (0, a)) >= 0.95 * len(ons): groove = True
    r['grid_const'] = int(best > 1); r['grid_groove'] = int(best == 1 and groove); r['grid_none'] = int(best == 1 and not groove)
    return (path, dict(r))

if __name__ == '__main__':
    mode, lst, out = sys.argv[1:4]
    files = json.load(open(lst))
    with Pool() as pool:
        res = list(pool.imap_unordered(cia if mode == 'cia' else trace, files, chunksize=4))
    json.dump(res, open(out, 'w'))
    print('done', len(res))
