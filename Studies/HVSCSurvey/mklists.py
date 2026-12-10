import json, sys, random, struct
res = json.load(open(sys.argv[1]))
random.seed(64)
easy = [r[0] for r in res if r[2]]
json.dump(random.sample(easy, 1200), open(sys.argv[2], 'w'))
cia = []
for r in res:
    if r[1] != 'PSID' or r[2]: continue
    d = open(r[0], 'rb').read(0x7c)
    ver, doff, load, init, play, songs, start, speed = struct.unpack('>HHHHHHHI', d[4:22])
    s = max(1, start) - 1
    if play != 0 and (speed >> min(s, 31)) & 1: cia.append(r[0])
json.dump(cia, open(sys.argv[3], 'w'))
print(len(easy), len(cia))
