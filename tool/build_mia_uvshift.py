"""UV-сдвиг V для Animate3D-медиiek: v -> v +/- 1 (in-place в BIN-чанке GLB).

Диагноз (см. mia_candidate_ab.png): flame_3d 0.3.2 семплирует атлас БЕЗ фliпа V
и с CLAMP (сэмплер из glTF парсер игнорирует). UV в MIA.glb экспортированы со
сдвигом V на +1 тайл (v in [1, 2]) -> при CLAMP вся модель семплилась нижнюю
строку атласа (тёмно-серую) = «серый свитер» в игре. У girl.glb аналогично
v in [-1, 0] -> верхняя строка. EVA/man2 в [0,1] — не тронуты.

Фикс: MIA v-1, girl v+1 (проверено офлайн: v-1 даёт целостную MIA — красный
жилет/джинсы/хвост, как MIA.jpg). JSON не меняется, размеры не меняются.

Запуск: venv/bin/python3 tool/build_mia_uvshift.py
"""
import json, struct, shutil, os
import numpy as np

ROOT = os.path.join(os.path.dirname(__file__), '..')
JOBS = [
    ('assets/MIA/MIA.glb',  -1.0),   # v in [1,2]  -> [0,1]
    ('assets/girl/girl.glb', +1.0),  # v in [-1,0] -> [0,1]
]

for rel, shift in JOBS:
    path = os.path.join(ROOT, rel)
    bak = path + '.bak_uvshift'
    d = bytearray(open(path, 'rb').read())
    off, json_range, bin_off = 12, None, None
    while off < len(d):
        clen, ctype = struct.unpack('<II', d[off:off+8])
        if ctype == 0x4E4F534A:
            json_range = (off + 8, clen)
        elif ctype == 0x004E4942:
            bin_off = off + 8
        off += 8 + clen
    assert json_range and bin_off, rel
    g = json.loads(d[json_range[0]:json_range[0]+json_range[1]].decode('utf-8'))

    bvs = {}
    for p in g['meshes'][0]['primitives']:
        ai = p['attributes'].get('TEXCOORD_0')
        if ai is None:
            continue
        a = g['accessors'][ai]
        bv = g['bufferViews'][a['bufferView']]
        assert a['componentType'] == 5126 and a['type'] == 'VEC2', f'{rel}: не tight VEC2 f32'
        assert bv.get('byteStride') in (None, 8), f'{rel}: stride {bv.get("byteStride")}'
        bvs[a['bufferView']] = bv

    if not os.path.exists(bak):
        shutil.copy2(path, bak)

    changed = 0
    for bi, bv in sorted(bvs.items()):
        start = bin_off + bv.get('byteOffset', 0)
        nbytes = bv['byteLength']
        assert nbytes % 8 == 0 and start + nbytes <= len(d), f'{rel}: bv{bi} вне файла'
        n = nbytes // 8
        arr = np.frombuffer(d, dtype='<f4', count=n*2, offset=start).reshape(-1, 2).copy()
        old = (arr[:, 1].min(), arr[:, 1].max())
        arr[:, 1] += shift
        d[start:start+nbytes] = arr.astype('<f4').tobytes()
        changed += 1
        print(f'{rel} bv{bi}: {n} UV, v {old[0]:.3f}..{old[1]:.3f} -> '
              f'{arr[:,1].min():.3f}..{arr[:,1].max():.3f}')
    assert changed > 0
    assert len(d) == os.path.getsize(path), 'размер файла изменился!'
    open(path, 'wb').write(d)
    print(f'OK {rel} ({len(d)} bytes), бэкап: {os.path.basename(bak)}')
