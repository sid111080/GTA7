#!/usr/bin/env python3
"""Запекает текстуру Tex_2.jpg в цвета граней traffic/moskvitch.obj.

Проблема: textured-пайплайн flame (albedoTexture поверх Surface) в игре
давал чёрный кузов Москвича. Решение: текстура выбирается по UV каждой
грани и квантуется в палитру (PIL quantize); каждая грань получает
материал с Kd = цвет палитры (в линейном пространстве, т.к. шейдер
flame_3d в конце применяет pow(c, 1/2.2)). Визуально — как референс
assets/models/Moscvish/moscvish.jpg, но без текстурного загрузчика.

Нормализация та же, что в tool/process_moskvitch.py: морда +Z, длина
4.0 м (S=1.6), низ на Y=0.

Запуск: uv run --with pillow python3 tool/bake_moskvitch_texture.py
"""
import os

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'assets', 'models', 'Moscvish')
OUT_OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'moskvitch.obj')
OUT_MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'moskvitch.mtl')

S = 4.0 / 2.5
Y0 = 0.44
PALETTE = 128


def main():
    im = Image.open(os.path.join(SRC, 'Tex_2.jpg')).convert('RGB')
    pal_img = im.quantize(colors=PALETTE, method=Image.MEDIANCUT)
    palette = pal_img.getpalette()[:PALETTE * 3]
    pal = [tuple(palette[i * 3:i * 3 + 3]) for i in range(PALETTE)]

    verts = []
    uvs = []
    faces = []   # (v_indices, vt_indices)
    for line in open(os.path.join(SRC, 'moscvish.obj')):
        if line.startswith('v '):
            q = line.split()
            x, y, z = float(q[1]), float(q[2]), float(q[3])
            # поворот на +90° вокруг Y: морда источника (+X по проверке
            # фар/решётки на рендерах) -> +Z в игре, без зеркалирования.
            verts.append((-z * S, (y + Y0) * S, x * S))
        elif line.startswith('vt '):
            q = line.split()
            uvs.append((float(q[1]), float(q[2])))
        elif line.startswith('f '):
            vi, ti = [], []
            for t in line.split()[1:4]:
                p = t.split('/')
                vi.append(int(p[0]) - 1)
                ti.append(int(p[1]) - 1 if len(p) > 1 and p[1] else 0)
            faces.append((vi, ti))

    W, H = im.size
    px = im.load()
    groups = {}
    order = []
    for vi, ti in faces:
        u = sum(uvs[t][0] for t in ti) / 3
        v = sum(uvs[t][1] for t in ti) / 3
        r, g, b = px[min(W - 1, max(0, int(u * W))),
                     min(H - 1, max(0, int((1 - v) * (H - 1))))]
        best = min(range(PALETTE),
                   key=lambda i: (pal[i][0] - r) ** 2
                   + (pal[i][1] - g) ** 2 + (pal[i][2] - b) ** 2)
        name = 'mat_%03d' % best
        if name not in groups:
            groups[name] = []
            order.append(name)
        groups[name].append(vi)

    with open(OUT_OBJ, 'w') as fh:
        fh.write('mtllib moskvitch.mtl\no moskvitch\n')
        for (x, y, z) in verts:
            fh.write('v %.5f %.5f %.5f\n' % (x, y, z))
        for name in order:
            fh.write('usemtl %s\n' % name)
            for (a, b, c) in groups[name]:
                fh.write('f %d %d %d\n' % (a + 1, b + 1, c + 1))
    with open(OUT_MTL, 'w') as fh:
        for name in order:
            r, g, b = pal[int(name[4:])]
            fh.write('newmtl %s\nKd %.4f %.4f %.4f\n'
                     % (name, (r / 255) ** 2.2, (g / 255) ** 2.2,
                        (b / 255) ** 2.2))
    print('-> %s: %d граней, %d материалов палитры' %
          (OUT_OBJ, len(faces), len(order)))


if __name__ == '__main__':
    main()
