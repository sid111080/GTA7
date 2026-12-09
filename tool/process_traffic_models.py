#!/usr/bin/env python3
"""Обработка скачанных 3D-моделей машин для игры.

Из исходников в assets/models/*_obj/ делает чистые копии в assets/models/traffic/:
- масштабирует в метры, ставит на землю (низ модели y=0), центрирует по X/Z;
- у модели Vaz отрезает одну из двух машин (файл содержит две рядом);
- переписывает MTL: вместо белого Kd + map_Kd (парсер flame_3d текстуры не
  грузит) ставит цвет, оценённый по соответствующей текстуре (исключая фон);
- роли материалов (стёкла/колёса/рама) красятся фиксированно по именам объектов.
"""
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
    """Средний цвет объекта на текстуре, исключая однотонный фон."""
    w, h, ch, rows = png_decode(path)
    if ch < 3:
        return None
    # Квантование 4 бита на канал + поиск фона (модального цвета).
    freq = {}
    for row in rows:
        for x in range(0, len(row), ch * 131 or 1):
            q = (row[x] >> 4, row[x + 1] >> 4, row[x + 2] >> 4)
            freq[q] = freq.get(q, 0) + 1
    bg = max(freq, key=freq.get)
    rs = gs = bs = n = 0
    for row in rows:
        for x in range(0, len(row), ch * 131 or 1):
            r, g, b = row[x], row[x + 1], row[x + 2]
            q = (r >> 4, g >> 4, b >> 4)
            if abs(q[0] - bg[0]) + abs(q[1] - bg[1]) + abs(q[2] - bg[2]) < 2:
                continue  # фон
            rs += r
            gs += g
            bs += b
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
    faces = []  # (mat, [v_idx], [vn_idx])
    cur_mat = '__default__'
    for line in open(path, errors='ignore'):
        if line.startswith('v '):
            q = line.split()
            if len(q) >= 4:
                verts.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('vn '):
            q = line.split()
            if len(q) >= 4:
                normals.append((float(q[1]), float(q[2]), float(q[3])))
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
            faces.append((cur_mat, vs, vns))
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


def process(name, src_dir, obj_file, mtl_file, scale=1.0, flip_y180=False,
            keep_x_sign=None):
    """Готовит одну модель: трансформ + чистый OBJ/MTL в traffic/."""
    obj_path = os.path.join(src_dir, obj_file)
    mtl_path = os.path.join(src_dir, mtl_file)
    verts, normals, faces = load_obj(obj_path)
    matobj = material_objects(obj_path)

    # Отсечение (для Vaz: одна из двух машин).
    if keep_x_sign is not None:
        keep_v = set()
        for f in faces:
            if all(keep_x_sign * verts[i][0] > 0 for i in f[1]):
                keep_v.update(f[1])
        remap = {old: new for new, old in enumerate(sorted(keep_v))}
        verts = [verts[i] for i in sorted(keep_v)]
        faces = [
            (m, [remap[i] for i in vs], vns)
            for (m, vs, vns) in faces
            if all(i in remap for i in vs)
        ]

    # Трансформ: масштаб, поворот 180° вокруг Y, центрирование X/Z, низ на 0.
    tv = []
    for (x, y, z) in verts:
        x *= scale
        y *= scale
        z *= scale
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
        for (m, vs, vns) in faces:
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


if __name__ == '__main__':
    m = os.path.join(ROOT, 'assets', 'models')
    process('emergency', os.path.join(m, '0b933eef12db4bed8b4ed51636325284_obj'),
            'model.obj', 'model.mtl')
    process('tanker', os.path.join(m, '1e6333018b6747c799da78d277b2f6a6_obj'),
            'model.obj', 'model.mtl')
    # Vaz: две машины рядом; берём левую (x<0, «vaznew»), масштаб см->м, морда -Z.
    process('vaz', os.path.join(m, '651f672a390f4fddb974d06c3e12a493_obj'),
            'model.obj', 'model.mtl', scale=0.01, flip_y180=True, keep_x_sign=-1)
    process('i3tuno', os.path.join(m, 'I3TUNOBCET4LVL4FY9PR315NM_obj'),
            'I3TUNOBCET4LVL4FY9PR315NM.obj', 'I3TUNOBCET4LVL4FY9PR315NM.mtl')