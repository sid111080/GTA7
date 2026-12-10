#!/usr/bin/env python3
"""Запекает текстуры UAZ в цвета граней (как Москвич и полиция).

Источник: assets/models/UAZ/UAZ.obj (морда -X, длина 2.4 юнита) +
0C1SOA0WK7J2U0V9COU99QCTO.mtl с map_Kd (uaz_body/glass_smoky/uaz_int/
uaz_tire). Нормализация та же, что в tool/process_uaz.py: S=4.0/2.4,
низ y=-0.6 -> 0, морда -X -> +Z в игре.

Цвет каждой грани — по её UV в текстуре материала (палитра 192, Kd в
линейном пространстве: шейдер flame_3d в конце применяет pow(c,1/2.2));
textured-пайплайн flame не используется.

Запуск: uv run --with pillow python3 tool/bake_uaz_textures.py
"""
import os

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'UAZ')
OUT_OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'uaz_baked.obj')
OUT_MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'uaz_baked.mtl')

S = 4.0 / 2.4
Y0 = 0.6
# Палитра per-текстура (как в bake_zil_textures): общая монтага 192 цветов
# мыли оливковый кузов UAZ в тёмно-бурый — каждая текстура квантуется
# отдельно на своём превью, цвета объединяются и дедуплицируются.
PALETTE = 256

# Кузов в референсе светлее текстуры (освещенный рендер): поднимаем
# яркость сэмплов uaz_body, иначе в игре UAZ получается тёмно-бурым.
BODY_BRIGHT = 1.7


def main():
    tex = {}
    cur = None
    for line in open(os.path.join(DIR, '0C1SOA0WK7J2U0V9COU99QCTO.mtl')):
        if line.startswith('newmtl'):
            cur = line.split()[1]
        elif line.startswith('map_Kd') and cur:
            tex[cur] = line.split(' ', 1)[1].strip()
    imgs = {}
    for m, f in tex.items():
        p = os.path.join(DIR, f)
        if os.path.exists(p):
            im = Image.open(p).convert('RGB')
            imgs[m] = (im, im.size, im.load())
    # Точные цвета без квантования: палитра mediancut уводила светлый
    # оливковый кузов в тёмные тона (палитру строили тёмные пиксели
    # текстуры). UAZ pequeno (7665 граней) — по материалу на цвет хватает.

    verts = []
    uvs = []
    faces = []   # (vi, ti, mat)
    cur = None
    for line in open(os.path.join(DIR, 'UAZ.obj')):
        if line.startswith('v '):
            qq = line.split()
            x, y_, z = float(qq[1]), float(qq[2]), float(qq[3])
            verts.append((z * S, (y_ + Y0) * S, -x * S))
        elif line.startswith('vt '):
            qq = line.split()
            uvs.append((float(qq[1]), float(qq[2])))
        elif line.startswith('usemtl'):
            cur = line.split(' ', 1)[1].strip()
        elif line.startswith('f ') and cur:
            vi, ti = [], []
            for t in line.split()[1:4]:
                p = t.split('/')
                vi.append(int(p[0]) - 1)
                ti.append(int(p[1]) - 1 if len(p) > 1 and p[1] else 0)
            faces.append((vi, ti, cur))

    M_TIRE = 'Model001_Material004'
    groups = {}
    order = []
    mat_color = {}
    M_GLASS = 'Model001_Material002'
    GLASS_FLAT = (56, 55, 58)  # тёмно-дымчатый, как средний glass_smoky
    for vi, ti, m in faces:
        if m == M_GLASS:
            # стёкла — однотонные (по игроку): сэмпл glass_smoky даёт
            # шум/артефакты, поэтому один фиксированный цвет на все грани
            name = 'glass_flat'
            mat_color[name] = GLASS_FLAT
            if name not in groups:
                groups[name] = []
                order.append(name)
            groups[name].append(vi)
            continue
        if m == M_TIRE:
            # покрышки: тёмно-серые с протектором/грязью (как в референсе),
            # а не плоский чёрный — сэмпл из uaz_tire.png затемнён x0.45
            if m in imgs:
                im, size, px = imgs[m]
                u = sum(uvs[t][0] for t in ti) / 3
                v = sum(uvs[t][1] for t in ti) / 3
                r, g, b = px[min(size[0] - 1, max(0, int(u * size[0]))),
                             min(size[1] - 1, max(0, int((1 - v) * (size[1] - 1))))]
                c = (int(r * 0.45), int(g * 0.45), int(b * 0.45))
            else:
                c = (20, 20, 20)
            name = 'mat_%03d_%03d_%03d' % c
            mat_color[name] = c
            if name not in groups:
                groups[name] = []
                order.append(name)
            groups[name].append(vi)
            continue
        if m in imgs:
            im, size, px = imgs[m]
            u = sum(uvs[t][0] for t in ti) / 3
            v = sum(uvs[t][1] for t in ti) / 3
            r, g, b = px[min(size[0] - 1, max(0, int(u * size[0]))),
                         min(size[1] - 1, max(0, int((1 - v) * (size[1] - 1))))]
            if m == 'Model001_Material001':  # кузов
                r = min(255, int(r * BODY_BRIGHT))
                g = min(255, int(g * BODY_BRIGHT))
                b = min(255, int(b * BODY_BRIGHT))
        else:
            r = g = b = 128
        name = 'mat_%03d_%03d_%03d' % (r, g, b)
        mat_color[name] = (r, g, b)
        if name not in groups:
            groups[name] = []
            order.append(name)
        groups[name].append(vi)

    with open(OUT_OBJ, 'w') as fh:
        fh.write('mtllib uaz_baked.mtl\no uaz\n')
        for (x, y_, z) in verts:
            fh.write('v %.5f %.5f %.5f\n' % (x, y_, z))
        for name in order:
            fh.write('usemtl %s\n' % name)
            for (a, b, c) in groups[name]:
                fh.write('f %d %d %d\n' % (a + 1, b + 1, c + 1))
    with open(OUT_MTL, 'w') as fh:
        for name in order:
            if name == 'tire_black':
                fh.write('newmtl %s\nKd 0.0100 0.0100 0.0100\n' % name)
                continue
            r, g, b = mat_color[name]
            fh.write('newmtl %s\nKd %.4f %.4f %.4f\n'
                     % (name, (r / 255) ** 2.2, (g / 255) ** 2.2,
                        (b / 255) ** 2.2))
    print('-> %s: %d граней, %d материалов' % (OUT_OBJ, len(faces), len(order)))


if __name__ == '__main__':
    main()
