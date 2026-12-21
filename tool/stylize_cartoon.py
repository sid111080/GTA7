#!/usr/bin/env python3
"""Мультяшная стилизация текстур внутри GLB по референсам assets/style/.

Референсы (assets/style/): насыщенные цвета (sat 0.3–0.55), тёплая палитра
(крем #f7ecc6, терракота #d8924f, бирюза #55b4d3), сильные контуры, плоские
цветовые пятна. Пайплайн для каждой текстуры:
  1. лёгкое сглаживание ( gaussian radius 0.7 ) — убрать шум/фото-детали;
  2. насыщенность ×SAT и квантование S до S_BANDS уровней;
  3. целлашоудинг: квантование светоты V до V_BANDS уровней со смешением
     ORIGINAL_MIX с оригиналом (мягкие полосы вместо жёстких);
  4. «чернила»: градиент светоты → порог по перцентилю → размытие маски →
     затемнение цвета до INK_STRENGTH (запечённые контуры панелей/деталей);
  5. тёплый грейд WARM (r/g/b множители).
Alpha-канал не трогается. Оригиналы GLB — в tool/glb_style_backup/<путь>
(копируются один раз; повторный запуск на уже стилизованном файле
пропускается, если бэкап уже есть).

Запуск:  venv/bin/python3 tool/stylize_cartoon.py [--preview]
"""
import io, json, os, shutil, struct, sys
import numpy as np
from PIL import Image, ImageFilter

ROOT = 'assets'
BACKUP = 'tool/glb_style_backup'

# --- параметры (подобраны по метрикам assets/style/) -----------------------
# Уровень «мультяшности» v2 (+50% к первому проходу 20 дек):
SAT = 1.55            # повышение насыщенности (было 1.30)
S_BANDS = 8           # квантование насыщенности (было 10)
V_BANDS = 5           # целлашоудинг: уровней светлоты (было 6)
ORIGINAL_MIX = 0.22   # сколько оригинальной светлоты оставить (было 0.35)
INK_STRENGTH = 0.62   # глубина «чернил» на контурах (было 0.45)
INK_PERCENTILE = 80   # порог края: линий больше (было 86)
WARM = (1.030, 1.000, 0.970)  # тёплый грейд
LIFT = 1.08           # подъём яркости (компенсирует более глубокие чернила)
SMOOTH = 0.9          # радиус сглаживания — плоскости ещё чище (было 0.7)
MIN_DIM = 64          # меньше — не трогать (мелкие иконки/маски)

TARGETS = [
    'assets/models/traffic/mustang.glb',
    'assets/models/traffic/volga24.glb',
    'assets/models/traffic/vaz2101_green.glb',
    'assets/models/traffic/vaz2107.glb',
    'assets/models/traffic/uaz452_police.glb',
    'assets/MIA/MIA.glb',
    'assets/Eva Navarro 3D Animated Model/EVA_RUN.glb',
    'assets/girl/girl.glb',
    'assets/man2/man2.glb',
    'assets/Man/man_animation.glb',
    'assets/palm/palm.glb',
    'assets/house1/house1.glb',
    # 20 дек 2026: инопланетное растение вместо пальм вдоль дорог
    # (assets/alien_plant/, tool/build_alien_plant_glb.py).
    'assets/alien_plant/alien_plant.glb',
]


# --- HSV --------------------------------------------------------------------
def rgb_to_hsv(a):
    mx = a.max(-1); mn = a.min(-1); df = mx - mn
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    h = np.zeros_like(mx)
    m = df > 1e-8
    i = (mx == r) & m; h[i] = ((g - b)[i] / df[i]) % 6
    i = (mx == g) & m; h[i] = (b - r)[i] / df[i] + 2
    i = (mx == b) & m; h[i] = (r - g)[i] / df[i] + 4
    h /= 6.0
    s = np.where(mx > 1e-8, df / np.maximum(mx, 1e-8), 0.0)
    return h, s, mx


def hsv_to_rgb(h, s, v):
    hf = h * 6.0
    i = np.floor(hf).astype(np.int32) % 6
    f = hf - np.floor(hf)
    p = v * (1 - s); q = v * (1 - f * s); t = v * (1 - (1 - f) * s)
    out = np.zeros(h.shape + (3,), dtype=np.float32)
    for k, (rr, gg, bb) in enumerate([(v, t, p), (q, v, p), (p, v, t),
                                      (p, q, v), (t, p, v), (v, p, q)]):
        m = (i == k)
        out[m, 0] = rr[m]; out[m, 1] = gg[m]; out[m, 2] = bb[m]
    return out


def stylize_img(img):
    """img: PIL Image (RGB/RGBA/LA/P...) -> PIL Image того же рода."""
    has_alpha = 'A' in img.getbands()
    rgb = img.convert('RGBA') if has_alpha else img.convert('RGB')
    arr = np.asarray(rgb).astype(np.float32) / 255.0
    alpha = arr[..., 3].copy() if has_alpha else None
    c = arr[..., :3]

    # 1. сглаживание через PIL (по RGB-каналам)
    pil = Image.fromarray((c * 255).astype(np.uint8), 'RGB')
    pil = pil.filter(ImageFilter.GaussianBlur(SMOOTH))
    c = np.asarray(pil).astype(np.float32) / 255.0

    h, s, v = rgb_to_hsv(c)
    # 2. насыщенность
    s = np.clip(s * SAT, 0, 1)
    s = np.round(s * S_BANDS) / S_BANDS
    # 3. целлашоудинг светлоты
    vq = (np.floor(v * V_BANDS) + 0.5) / V_BANDS
    v = (1 - ORIGINAL_MIX) * vq + ORIGINAL_MIX * v

    c2 = hsv_to_rgb(h, s, v)

    # 4. «чернила» по градиенту светоты исходной (сглаженной) картинки
    lum = 0.299 * c[..., 0] + 0.587 * c[..., 1] + 0.114 * c[..., 2]
    gy, gx = np.gradient(lum)
    mag = np.sqrt(gx * gx + gy * gy)
    t = np.percentile(mag, INK_PERCENTILE)
    mask = np.clip((mag - t) / max(t, 1e-6), 0, 1)
    mimg = Image.fromarray((mask * 255).astype(np.uint8), 'L')
    mimg = mimg.filter(ImageFilter.GaussianBlur(1.0))
    mask = np.asarray(mimg).astype(np.float32) / 255.0
    c2 *= (1.0 - INK_STRENGTH * mask)[..., None]

    # 5. тёплый грейд + подъём яркости
    c2 *= np.array(WARM, dtype=np.float32)
    c2 *= LIFT

    out = np.clip(c2, 0, 1)
    if alpha is not None:
        out = np.dstack([out, alpha[..., None]])
        return Image.fromarray((out * 255).astype(np.uint8), 'RGBA')
    return Image.fromarray((out * 255).astype(np.uint8), 'RGB')


def encode(img, mime):
    buf = io.BytesIO()
    if mime == 'image/png':
        img.save(buf, 'PNG', optimize=True)
    else:
        if img.mode == 'RGBA':
            # JPEG без альфы: склеиваем на белый (в GLB такой быть не должен,
            # но подстрахуемся)
            bg = Image.new('RGB', img.size, (255, 255, 255))
            bg.paste(img, mask=img.split()[3])
            img = bg
        img.save(buf, 'JPEG', quality=88)
    return buf.getvalue()


def stylize_glb(p, preview_rows=None, name=''):
    with open(p, 'rb') as f:
        d = f.read()
    if d[:4] != b'glTF':
        print('  не GLB:', p); return False
    jlen, = struct.unpack('<I', d[12:16])
    g = json.loads(d[20:20 + jlen])
    bin0 = 28 + jlen
    imgs = g.get('images', [])
    if not any('bufferView' in im for im in imgs):
        print('  нет изображений:', p); return False

    bpath = os.path.join(BACKUP, p)
    if not os.path.exists(bpath):
        os.makedirs(os.path.dirname(bpath), exist_ok=True)
        shutil.copy2(p, bpath)
    elif os.path.exists(bpath) and '--force' not in sys.argv:
        print(f'  уже стилизован (бэкап есть), пропуск: {p}')
        return False

    new_img = {}
    n_done = 0
    for k, im in enumerate(imgs):
        if 'bufferView' not in im:
            continue
        bv = g['bufferViews'][im['bufferView']]
        raw = d[bin0 + bv['byteOffset']: bin0 + bv['byteOffset'] + bv['byteLength']]
        try:
            img = Image.open(io.BytesIO(raw)); img.load()
        except Exception as e:
            print('  skip image', k, e); continue
        w, h = img.size
        if max(w, h) < MIN_DIM:
            continue
        st = stylize_img(img)
        new_img[k] = encode(st, im.get('mimeType', 'image/jpeg'))
        n_done += 1
        if preview_rows is not None and len(preview_rows) < 4:
            preview_rows.append((name, k, img, st))
    if not new_img:
        print('  нечего менять:', p); return False

    outbin = bytearray()
    newbvs = []
    img_bvs = {im['bufferView'] for im in imgs if 'bufferView' in im}
    for i, bv in enumerate(g['bufferViews']):
        while len(outbin) % 4:
            outbin.append(0)
        off = len(outbin)
        if i in img_bvs:
            k = next((kk for kk, im in enumerate(imgs) if im.get('bufferView') == i), None)
            data = new_img.get(k) or d[bin0 + bv['byteOffset']: bin0 + bv['byteOffset'] + bv['byteLength']]
        else:
            data = d[bin0 + bv['byteOffset']: bin0 + bv['byteOffset'] + bv['byteLength']]
        outbin += data
        nb = dict(bv); nb['byteOffset'] = off; nb['byteLength'] = len(data)
        newbvs.append(nb)
    g['bufferViews'] = newbvs
    for im in imgs:
        if 'bufferView' in im:
            im['byteLength'] = newbvs[im['bufferView']]['byteLength']
    if g.get('buffers'):
        g['buffers'][0]['byteLength'] = len(outbin)
    # примечание: у части GLB (кастомные билдеры) ключа 'buffers' нет —
    # bufferViews ссылаются на неявный буфер, длина BIN чанка пишется явно.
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
    print(f'  {p}: стилизовано {n_done} текстур, {total/1e6:.1f} МБ')
    return True


def main():
    preview = '--preview' in sys.argv
    preview_rows = [] if preview else None
    n = 0
    for p in TARGETS:
        if not os.path.exists(p):
            print('нет файла:', p); continue
        if stylize_glb(p, preview_rows, name=os.path.basename(p)):
            n += 1
    print(f'готово: {n} GLB')
    if preview and preview_rows:
        # контактный лист: до/после
        cell = 220
        rows = []
        for name, k, before, after in preview_rows:
            b = before.convert('RGB').copy(); b.thumbnail((cell, cell))
            a = after.convert('RGB').copy();  a.thumbnail((cell, cell))
            row = Image.new('RGB', (cell * 2 + 6, cell), (30, 30, 30))
            row.paste(b, (0, 0)); row.paste(a, (cell + 6, 0))
            rows.append(row)
        sheet = Image.new('RGB', (rows[0].width, sum(r.height for r in rows) + 4 * len(rows)), (30, 30, 30))
        y = 0
        for r in rows:
            sheet.paste(r, (0, y)); y += r.height + 4
        sheet.save('tool/style_preview.png')
        print('превью: tool/style_preview.png (слева было, справа стало)')


if __name__ == '__main__':
    main()
