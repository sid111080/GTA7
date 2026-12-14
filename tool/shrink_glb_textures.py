#!/usr/bin/env python3
"""Сжатие текстур внутри GLB: всё больше MAXDIM px уменьшается до MAXDIM.

Для каждого изображения (bufferView) GLB: декодировать Pillow, если бОльшая
сторона > MAXDIM — resize LANCZOS и перекодировать (JPEG q85 / PNG optimize).
GLB пересобирается: новый bin = все буфер-вью (4-байтное выравнивание),
обновляются byteOffset/byteLength вью, byteLength картинок и буфера.
Оригиналы — в tool/glb_tex_backup/<релативный путь> (вне assets/, не едут в APK).

Запуск: venv/bin/python3 tool/shrink_glb_textures.py [MAXDIM]
"""
import glob, io, json, os, shutil, struct
from PIL import Image

MAXDIM = int(__import__('sys').argv[1]) if len(__import__('sys').argv) > 1 else 1024
ROOT = 'assets'
BACKUP = 'tool/glb_tex_backup'


def rebuild(p):
    with open(p, 'rb') as f:
        d = f.read()
    if d[:4] != b'glTF':
        return None
    jlen, = struct.unpack('<I', d[12:16])
    g = json.loads(d[20:20 + jlen])
    bin0 = 28 + jlen
    imgs = g.get('images', [])
    img_bv = {im['bufferView'] for im in imgs if 'bufferView' in im}
    if not img_bv:
        return None
    # новые байты картинок (None = оставить оригинал)
    new_img = {}
    touched = False
    for k, im in enumerate(imgs):
        if 'bufferView' not in im:
            continue
        bv = g['bufferViews'][im['bufferView']]
        raw = d[bin0 + bv['byteOffset']: bin0 + bv['byteOffset'] + bv['byteLength']]
        try:
            img = Image.open(io.BytesIO(raw))
            img.load()
        except Exception as e:
            print('  skip image', k, p, e)
            continue
        w, h = img.size
        if max(w, h) <= MAXDIM:
            continue
        s = MAXDIM / max(w, h)
        img = img.resize((max(1, round(w * s)), max(1, round(h * s))), Image.LANCZOS)
        buf = io.BytesIO()
        if im.get('mimeType') == 'image/png':
            if img.mode not in ('RGBA', 'RGB', 'P', 'LA', 'L'):
                img = img.convert('RGBA')
            img.save(buf, 'PNG', optimize=True)
        else:
            if img.mode == 'RGBA':
                img = img.convert('RGB')
            img.save(buf, 'JPEG', quality=85)
        nb = buf.getvalue()
        if len(nb) < len(raw):
            new_img[k] = nb
            touched = True
        else:
            print(f'  image {k}: пережатая не меньше оригинала ({len(nb)}>= {len(raw)}) - оставлена')
    if not touched:
        return None
    bpath = os.path.join(BACKUP, p)
    os.makedirs(os.path.dirname(bpath), exist_ok=True)
    if not os.path.exists(bpath):
        shutil.copy2(p, bpath)
    # пересборка bin
    outbin = bytearray()
    newbvs = []
    for i, bv in enumerate(g['bufferViews']):
        while len(outbin) % 4:
            outbin.append(0)
        off = len(outbin)
        if i in img_bv:
            k = next((kk for kk, im in enumerate(imgs) if im.get('bufferView') == i), None)
            data = new_img.get(k) or d[bin0 + bv['byteOffset']: bin0 + bv['byteOffset'] + bv['byteLength']]
        else:
            data = d[bin0 + bv['byteOffset']: bin0 + bv['byteOffset'] + bv['byteLength']]
        outbin += data
        nb = dict(bv)
        nb['byteOffset'] = off
        nb['byteLength'] = len(data)
        newbvs.append(nb)
    g['bufferViews'] = newbvs
    for im in imgs:
        if 'bufferView' in im:
            im['byteLength'] = newbvs[im['bufferView']]['byteLength']
    g['buffers'][0]['byteLength'] = len(outbin)
    js = json.dumps(g, separators=(',', ':')).encode()
    while len(js) % 4:
        js += b' '
    total = 12 + 8 + len(js) + 8 + len(outbin)
    with open(p, 'wb') as f:
        f.write(struct.pack('<III', 0x46546C67, 2, total))
        f.write(struct.pack('<II', len(js), 0x4E4F534A))
        f.write(js)
        f.write(struct.pack('<II', len(outbin), 0x004E4942))
        f.write(outbin)
    return total


n = ch = 0
for p in sorted(glob.glob(ROOT + '/**/*.glb', recursive=True)):
    n += 1
    r = rebuild(p)
    if r:
        ch += 1
        print(f'{p}: {r / 1e6:.1f} МБ')
print(f'пересобрано {ch} из {n} GLB (порог {MAXDIM})')
