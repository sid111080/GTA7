#!/usr/bin/env python3
"""Обработка скачанных 3D-моделей машин для игры.

Из исходников в assets/models/*_obj/ делает чистые копии в assets/models/traffic/:
- масштабирует в метры, ставит на землю (низ модели y=0), центрирует по X/Z;
- у модели Vaz отрезает одну из двух машин (файл содержит две рядом);
- переписывает MTL: вместо белого Kd + map_Kd (парсер flame_3d текстуры не
  грузит) ставит цвет, оценённый по соответствующей текстуре (исключая фон);
- роли материалов (стёкла/колёса/рама) красятся фиксированно по именам объектов.
"""
import math
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic')


# ---------------------------------------------------------------- PNG -> цвет
def png_decode(path):
    d = open(path, 'rb').read()
    pos, idat, w, h, ct = 8, b'', 0, 0, 0
    while pos < len(d):
        ln = struct.unpack('>I', d[pos:pos + 4])[0]
        typ = d[pos + 4:pos + 8]
        data = d[pos + 8:pos + 8 + ln]
        if typ == b'IHDR':
            w, h, _, ct = struct.unpack('>IIBB', data[:10])
        elif typ == b'IDAT':
            idat += data
        elif typ == b'IEND':
            break
        pos += 12 + ln
    raw = zlib.decompress(idat)
    ch = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ct]
    stride = w * ch
    out = []
    prev = bytearray(stride)
    i = 0
    for _ in range(h):
        f = raw[i]
        i += 1
        line = bytearray(raw[i:i + stride])
        i += stride
        if f == 1:
            for x in range(ch, stride):
                line[x] = (line[x] + line[x - ch]) & 255
        elif f == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif f == 3:
            for x in range(stride):
                a = line[x - ch] if x >= ch else 0
                line[x] = (line[x] + ((a + prev[x]) >> 1)) & 255
        elif f == 4:
            for x in range(stride):
                a = line[x - ch] if x >= ch else 0
                b = prev[x]
                c = prev[x - ch] if x >= ch else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        out.append(bytes(line))
        prev = line
    return w, h, ch, out


def texture_color(path):
    """Доминантный цвет текстуры: мода квантованных корзин по её пикселям.

    Среднее по «не-фоновым» пикселям ломало ливреи: у полицейской раскраски
    фон текстуры и есть белый кузов, поэтому усреднение отдавало чёрно-серую
    графику. Мода возвращает базовый цвет дизайна (кузов), а средняя по её
    корзине сглаживает шум пикселей.
    """
    w, h, ch, rows = png_decode(path)
    if ch < 3:
        return None
    # Квантование 4 бита на канал; прозрачные пиксели не участвуют.
    freq = {}
    for row in rows:
        for x in range(0, len(row), ch * 131 or 1):
            if ch == 4 and row[x + 3] < 128:
                continue
            q = (row[x] >> 4, row[x + 1] >> 4, row[x + 2] >> 4)
            freq[q] = freq.get(q, 0) + 1
    if not freq:
        return None
    top = max(freq, key=freq.get)
    rs = gs = bs = n = 0
    for row in rows:
        for x in range(0, len(row), ch * 131 or 1):
            if ch == 4 and row[x + 3] < 128:
                continue
            q = (row[x] >> 4, row[x + 1] >> 4, row[x + 2] >> 4)
            if q != top:
                continue
            rs += row[x]
            gs += row[x + 1]
            bs += row[x + 2]
            n += 1
    if n < 50:  # не нашли объект — общий средний
        rs = gs = bs = n = 0
        for row in rows:
            for x in range(0, len(row), ch * 131 or 1):
                rs += row[x]
                gs += row[x + 1]
                bs += row[x + 2]
                n += 1
    return (rs // n, gs // n, bs // n)


def srgb_to_linear(c):
    return round((c / 255.0) ** 2.2, 4)


# ---------------------------------------------------------------- OBJ
def load_obj(path):
    verts, normals = [], []
    faces = []  # (mat, [v_idx], [vn_idx], obj_name)
    cur_mat = '__default__'
    cur_obj = None
    for line in open(path, errors='ignore'):
        if line.startswith('v '):
            q = line.split()
            if len(q) >= 4:
                verts.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('vn '):
            q = line.split()
            if len(q) >= 4:
                normals.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('o '):
            cur_obj = line[2:].strip()
        elif line.startswith('usemtl '):
            cur_mat = line.split(None, 1)[1].strip()
        elif line.startswith('f '):
            vs, vns = [], []
            for tok in line.split()[1:]:
                p = tok.split('/')
                vs.append(int(p[0]) - 1)
                if len(p) > 2 and p[2]:
                    vns.append(int(p[2]) - 1)
                else:
                    vns.append(-1)
            faces.append((cur_mat, vs, vns, cur_obj))
    return verts, normals, faces


def material_objects(path):
    """material -> множество имён объектов, где он используется."""
    cur = None
    matobj = {}
    for line in open(path, errors='ignore'):
        if line.startswith('o '):
            cur = line[2:].strip()
        elif line.startswith('usemtl '):
            matobj.setdefault(line.split(None, 1)[1].strip(), set()).add(cur or '?')
    return matobj


GLASS = (40, 52, 64)      # стёкла — тёмный сине-серый
TIRE = (16, 16, 16)       # резина
FRAME = (58, 58, 60)      # рама/салон — тёмно-серый
CHROME = (150, 152, 156)  # хром


def parse_mtl_textures(path):
    """material -> файл map_Kd (если указан)."""
    result = {}
    cur = None
    for line in open(path, errors='ignore'):
        if line.startswith('newmtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('map_Kd ') and cur:
            result[cur] = line.split(None, 1)[1].strip()
    return result


def material_color(mat, obj_names, tex_dir, tex_cache, mat_tex):
    """Цвет материала: роль по именам объектов/текстуры, иначе — оценка."""
    names = ' '.join(obj_names).lower()
    # Имя текстуры материала — дополнительный признак роли.
    tex_name = mat_tex.get(mat, mat).lower()
    names = names + ' ' + tex_name
    if 'glass' in names or 'stekl' in names or 'wind' in names or 'okno' in names:
        return GLASS
    if 'wheel' in names or 'rezina' in names or 'shina' in names or 'tire' in names:
        return TIRE
    if 'hrom' in names or 'chrome' in names or 'disk' in names:
        return CHROME
    if 'frame' in names or 'interior' in names or 'saloon' in names or 'inside' in names:
        return FRAME
    # Кузов и прочее — цвет из текстуры материала.
    if mat in tex_cache:
        return tex_cache[mat]
    png = None
    candidates = []
    if mat in mat_tex:
        candidates.append(mat_tex[mat])
    candidates += [f'{mat}.png', f'{mat}#1.png', f'{mat}#2.png']
    for cand in candidates:
        p = os.path.join(tex_dir, cand)
        if os.path.exists(p):
            png = p
            break
    col = texture_color(png) if png else None
    tex_cache[mat] = col or (120, 120, 120)
    return tex_cache[mat]


def auto_scale(verts):
    """Единицы измерения по габариту: >1000 — мм, >100 — см, иначе метры."""
    m = 0.0
    for p in verts:
        for c in p:
            if abs(c) > m:
                m = abs(c)
    if m >= 1000:
        return 0.001
    if m >= 100:
        return 0.01
    return 1.0


def process(name, src_dir, obj_file, mtl_file, scale=1.0, flip_y180=False,
            keep_x_sign=None, unit='auto', drop_objects=(), yaw_deg=0.0):
    """Готовит одну модель: трансформ + чистый OBJ/MTL в traffic/."""
    obj_path = os.path.join(src_dir, obj_file)
    mtl_path = os.path.join(src_dir, mtl_file)
    verts, normals, faces = load_obj(obj_path)
    matobj = material_objects(obj_path)

    # Отсечение дублей/мусора по именам объектов (для VOLGA: два слоя меша).
    if drop_objects:
        faces = [f for f in faces if f[3] not in drop_objects]

    if unit == 'auto':
        scale *= auto_scale(verts)

    # Отсечение (для Vaz: одна из двух машин).
    if keep_x_sign is not None:
        keep_v = set()
        for f in faces:
            if all(keep_x_sign * verts[i][0] > 0 for i in f[1]):
                keep_v.update(f[1])
        remap = {old: new for new, old in enumerate(sorted(keep_v))}
        verts = [verts[i] for i in sorted(keep_v)]
        faces = [
            (m, [remap[i] for i in vs], vns, o)
            for (m, vs, vns, o) in faces
            if all(i in remap for i in vs)
        ]

    # Трансформ: масштаб, доворот вокруг Y (yaw_deg), поворот 180° вокруг Y,
    # центрирование X/Z, низ на 0.
    ca, sa = math.cos(math.radians(yaw_deg)), math.sin(math.radians(yaw_deg))
    tv = []
    for (x, y, z) in verts:
        x *= scale
        y *= scale
        z *= scale
        if yaw_deg:
            x, z = x * ca + z * sa, -x * sa + z * ca
        if flip_y180:
            x, z = -x, -z
        tv.append((x, y, z))
    mnx = min(p[0] for p in tv)
    mxx = max(p[0] for p in tv)
    mny = min(p[1] for p in tv)
    mnz = min(p[2] for p in tv)
    mxz = max(p[2] for p in tv)
    cx, cz = (mnx + mxx) / 2, (mnz + mxz) / 2
    tv = [(x - cx, y - mny, z - cz) for (x, y, z) in tv]

    tn = []
    for (nx, ny, nz) in normals:
        if yaw_deg:
            nx, nz = nx * ca + nz * sa, -nx * sa + nz * ca
        if flip_y180:
            nx, nz = -nx, -nz
        tn.append((nx, ny, nz))

    # Цвета материалов.
    tex_cache = {}
    colors = {}
    mat_tex = parse_mtl_textures(mtl_path)
    for mat in {f[0] for f in faces}:
        colors[mat] = material_color(
            mat, matobj.get(mat, ()), src_dir, tex_cache, mat_tex)

    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, f'{name}.obj'), 'w') as fo:
        fo.write(f'mtllib {name}.mtl\n')
        for (x, y, z) in tv:
            fo.write(f'v {x:.5f} {y:.5f} {z:.5f}\n')
        for (nx, ny, nz) in tn:
            fo.write(f'vn {nx:.4f} {ny:.4f} {nz:.4f}\n')
        by_mat = {}
        for (m, vs, vns, _o) in faces:
            by_mat.setdefault(m, []).append((vs, vns))
        for m, fl in by_mat.items():
            fo.write(f'usemtl {m}\n')
            for vs, vns in fl:
                if len(vs) != 3:
                    continue
                toks = []
                for k in range(3):
                    toks.append(f'{vs[k] + 1}//{vns[k] + 1}' if vns[k] >= 0
                                else f'{vs[k] + 1}')
                fo.write('f ' + ' '.join(toks) + '\n')

    with open(os.path.join(OUT, f'{name}.mtl'), 'w') as fm:
        for m, (r, g, b) in colors.items():
            fm.write(f'newmtl {m}\n')
            fm.write(f'Kd {srgb_to_linear(r)} {srgb_to_linear(g)} '
                     f'{srgb_to_linear(b)}\n')
        print(f'{name}: verts={len(tv)} faces={sum(len(f) for f in by_mat.values())} '
              f'mats={len(colors)}')
        seen = {}
        for m, c in colors.items():
            seen.setdefault(c, []).append(m[:14])
        for c, ms in seen.items():
            print(f'   sRGB{c}: {len(ms)} мат., напр. {ms[0]}')


# Каталог скачанных моделей: имя в traffic/ -> папка-источник.
# Единицы измерения определяются автоматически по габариту (мм/см/м).
CATALOG = [
    # VAZ_2101: в источнике две машины рядом (vazold x>0, vaznew x<0) — берём vaznew.
    ('vaz2101', 'VAZ_2101', 'model.obj', 'model.mtl', {'keep_x_sign': -1}),
    ('alphard', 'Toyota Alphard', 'model.obj', 'model.mtl', {}),
    ('firetruck', 'ZIL_FIRE', 'model.obj', 'model.mtl', {}),
    ('kabrio', 'Kabrio', 'model.obj', 'model.mtl', {}),
    # VOLGA исключена: источник — два меша 20×20×10 м (фон + перекошенный кузов),
    # узнаваемого кузова в них нет; ждём нормальный исходник.
    ('skyline', 'Nissan Skyline ER34 326 Power', 'model.obj', 'model.mtl', {}),
    # Police: кузов повёрнут в источнике на -128.2° в плоскости X-Z (морда
    # смотрит на (-x,-z)); доворот на 141.8° ставит морду в +Z.
    ('police', 'Dodge polarao 1969 police car', 'model.obj', 'model.mtl',
     {'yaw_deg': 141.8}),
    # Mustang исключён: источник — сцена с распахнутыми дверями/антеннами и
    # interior-узлами, кузов «кривой»; вместо него процедурная модель по
    # фото-референсу (tool/gen_car_models.dart, fileName 'mustang').
]

if __name__ == '__main__':
    import sys
    m = os.path.join(ROOT, 'assets', 'models')
    only = sys.argv[1:] or None
    # Старые источники уже переработаны в traffic/ — повторяем только каталог.
    for name, folder, obj_file, mtl_file, kwargs in CATALOG:
        if only and name not in only:
            continue
        src = os.path.join(m, folder)
        if not os.path.exists(os.path.join(src, obj_file)):
            print(f'{name}: источник отсутствует, пропуск')
            continue
        process(name, src, obj_file, mtl_file, **kwargs)