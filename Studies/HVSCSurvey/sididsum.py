import json, sys, re, collections
res = json.load(open(sys.argv[1]))
n = len(res)
first = collections.Counter(); fam = collections.Counter(); famEasy = collections.Counter()
none = 0; multi = 0
def family(name):
    f = name.split('/')[0]
    f = re.sub(r'[_ ]?[Vv]?\d+(\.[\dxX]+)*[a-z]?$', '', f)
    f = re.sub(r'_V\d.*$', '', f)
    return f
easyN = sum(1 for r in res if r[2])
for path, magic, easy, hits in res:
    if not hits: none += 1; continue
    if len(hits) > 1: multi += 1
    first[hits[0]] += 1
    fs = {family(h) for h in hits}
    f = family(hits[0])
    fam[f] += 1
    if easy: famEasy[f] += 1
print('files', n, 'unidentified', none, f'{100*none/n:.1f}%', 'multi-hit', multi, 'header-easy', easyN)
cum = 0
print('--- top families (first hit), count, share, cumulative, share that is header-easy')
for f, c in fam.most_common(40):
    cum += c
    print(f'{f:32s} {c:6d} {100*c/n:5.1f}% cum {100*cum/n:5.1f}%  easy {100*famEasy[f]/c:4.0f}%')
print('families', len(fam))
# keyword counts across all hits
kw = collections.Counter()
for path, magic, easy, hits in res:
    s = ' '.join(hits).lower()
    for k in ['digi', 'sample', 'multispeed', 'goattracker', 'sidwizard', 'sid-wizard', 'cheesecutter', 'sidfactory', 'sid_factory', 'dmc', 'jch', 'newplayer', 'future_composer', 'soundmonitor', 'music_assembler', 'laxity', 'hubbard', 'galway', 'sidduzz', 'defmon', 'voicetracker', 'electrosound', 'basic', 'compute']:
        if k in s: kw[k] += 1
print('--- keyword hits'); 
for k, c in kw.most_common(): print(f'{k:20s} {c:6d} {100*c/n:5.1f}%')
