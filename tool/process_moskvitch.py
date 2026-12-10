#!/usr/bin/env python3
"""Готовит Москвич для игры из assets/models/Moscvish/moscvish.obj.

Источник: 4411 вершина, 6149 граней, один материал Material_2864 с
текстурой кузова Tex_2.jpg. Ось длины в источнике — X (морда на -X,
по силуэту: длинное лобовое стекло спереди), высота Y, ширина Z.
Нормализация: морда +Z, длина 4.0 м (S=1.6), низ на Y=0.

Текстура не перекрашивается: spec.textured=true, кузов рендерится с
Tex_2.jpg (loadTexturedCarModel), поэтому файл копируется рядом с OBJ
в traffic/ и объявляется в pubspec.

Запуск: python3 tool/process_moskvitch.py
"""
import os
import shutil

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'assets', 'models', 'Moscvish')
OUT_DIR = os.path.join(ROOT, 'assets', 'models', 'traffic')
OUT_OBJ = os.path.join(OUT_DIR, 'moskvitch.obj')
OUT_MTL = os.path.join(OUT_DIR, 'moskvitch.mtl')

S = 4.0 / 2.5
Y0 = 0.44
MAT = 'Material_2864'


def main():
    verts = []
    header = []
    faces = []
    cur = None
    for line in open(os.path.join(SRC, 'moscvish.obj')):
        if line.startswith('v '):
            q = line.split()
            x, y, z = float(q[1]), float(q[2]), float(q[3])
            verts.append('v %.5f %.5f %.5f'
                         % (z * S, (y + Y0) * S, -x * S))
        elif line.startswith(('vt ', 'vn ', 's ', 'g ', 'o ')):
            header.append(line.rstrip('\n'))
        elif line.startswith('usemtl '):
            cur = line.split(' ', 1)[1].strip()
        elif line.startswith('f ') and cur:
            faces.append(line.rstrip('\n'))
    with open(OUT_OBJ, 'w') as fh:
        fh.write('mtllib moskvitch.mtl\no moskvitch\n')
        fh.write('\n'.join(header) + '\n')
        fh.write('\n'.join(verts) + '\n')
        fh.write('usemtl %s\n' % MAT)
        fh.write('\n'.join(faces) + '\n')
    with open(OUT_MTL, 'w') as fh:
        fh.write('newmtl %s\nKd 1 1 1\nmap_Kd Tex_2.jpg\n' % MAT)
    shutil.copy(os.path.join(SRC, 'Tex_2.jpg'),
                os.path.join(OUT_DIR, 'Tex_2.jpg'))
    print('-> %s (%d вершин, %d граней) + Tex_2.jpg' %
          (OUT_OBJ, len(verts), len(faces)))


if __name__ == '__main__':
    main()
