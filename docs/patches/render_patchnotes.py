import json, re, sys
base = '/tmp/patches/'
heroes = {h['id']: h for h in json.load(open(base + 'heroes.json'))['result']['data']['heroes']}
abil = {}
for f in ['abilities', 'items']:
    for a in json.load(open(base + f + '.json'))['result']['data']['itemabilities']:
        abil[a['id']] = a

def clean(s):
    return re.sub(r'<[^>]+>', ' ', s or '').strip()

def notes(lst, ind=''):
    out = []
    for n in lst or []:
        line = ind + '  ' * (n.get('indent_level', 0)) + '- ' + clean(n.get('note', ''))
        if n.get('info'):
            line += '  [' + clean(n['info']) + ']'
        out.append(line)
    return out

def aname(i):
    a = abil.get(i)
    return f"{a['name']} ({a['name_english_loc']})" if a else f'ability#{i}'

for v in sys.argv[1:]:
    d = json.load(open(base + v + '.json'))
    out = [f'##### PATCH {v}']
    for g in d.get('general_notes', []) or []:
        out.append('## GENERAL: ' + str(g.get('title')))
        out += notes(g.get('generic'))
    for sec in ['items', 'neutral_items']:
        out.append(f'## {sec.upper()}')
        for it in d.get(sec, []) or []:
            if it.get('is_general_note'):
                out.append('# ' + str(it.get('title')))
                out += notes(it.get('ability_notes'), '  ')
                continue
            out.append('* ' + aname(it['ability_id']))
            out += notes(it.get('ability_notes'), '  ')
    out.append('## HEROES')
    for h in d.get('heroes', []) or []:
        hh = heroes.get(h['hero_id'], {})
        out.append('* HERO ' + hh.get('name', str(h['hero_id'])) + ' (' + hh.get('name_english_loc', '') + ')')
        out += notes(h.get('hero_notes'), '  ')
        for s in h.get('facets', []) or []:
            out.append('  facet: ' + str(s.get('title', s.get('facet', ''))))
            out += notes(s.get('notes'), '    ')
        for a in h.get('abilities', []) or []:
            out.append('  > ' + aname(a['ability_id']))
            out += notes(a.get('ability_notes'), '    ')
        out += notes(h.get('talent_notes'), '  T')
        for k in h:
            if k not in ('hero_id', 'hero_notes', 'facets', 'abilities', 'talent_notes'):
                out.append('  ??' + k + ' ' + json.dumps(h[k])[:300])
    out.append('## NEUTRAL CREEPS')
    for c in d.get('neutral_creeps', []) or []:
        out.append('* ' + json.dumps(c)[:600])
    open(base + v + '.txt', 'w').write('\n'.join(out))
    print(v, len(out))
