#!/usr/bin/env python3
"""Сборка каталожного Kabrio (Mercedes-Benz 540K, assets/models/Kabrio/)
в traffic/mercedes540k.obj.

Источник — уже в метрах (длина ~4.2 м), морда смотрит в -Z (доворот 180°).
Берём внешний кузов, двери, крышу-кабриолет, стёкла, фары,ornament и
спирцованные колёса; interior и панель приборов — мимо. Окраска по фото
игрока: тёмно-бордовый (wine) кузов, хром (решётка/фары/орнамент),
тёмное стекло, красные стоп-сигналы.
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'tool'))
from process_traffic_models import load_obj  # noqa: E402

SRC = os.path.join(ROOT, 'assets', 'models', 'Kabrio')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic')

# Имена нод источника -> роль в раскраске.
KEEP = {
    'Cabriolet_Vehicle_1_Cabriolet_Vehicle_2_0': 'body',
    'Cabriolet_Vehicle_3_Cabriolet_Vehicle_3_0': 'body',
    'Cabriolet_Vehicle_1_Cabriolet_Vehicle_2_0_1': 'body',
    'Doors_LowPoly_Cabriolet_Vehicle_2_0': 'body',
    'Cabriolet_Vehicle_Roof_Cabriolet_Vehicle_1_0': 'body',  # верх = цвет кузова
    'Bird_Deco_LowPoly_Cabriolet_Vehicle_2_0': 'chrome',
    'LightBulb__Top_Cabriolet_Vehicle_1_0': 'chrome',
    'LightBulb_Bottom_Cabriolet_Vehicle_1_0': 'chrome',
    'Cb1_FrontGlasses_LightGlasses_0': 'glass',
    'CB3_Windows_GLASS_0': 'glass',
    'CB2_brakeglasses_BrakeLightGlasses_0': 'taillight',
    'Cabriolet_Vehicle_Wheels_Cabriolet_Vehicle_1_0': 'wheel',
}
# Мимо: Interior (41k), PanelGlasses, velcount* (мелочь).


def main():
    verts, normals, faces = load_obj(os.path.join(SRC, 'model.obj'))
    sel = [(m, vs, vns, o) for (m, vs, vns, o) in faces if o in KEEP]
    keep_v = sorted({i for (_m, vs, _v, _o) in sel for i in vs})
    remap = {old: new for new, old in enumerate(keep_v)}
    # Доворот 180° вокруг Y: морда из -Z в +Z.
    tv = [(-verts[i][0], verts[i][1], -verts[i][2]) for i in keep_v]
    mny = min(p[1] for p in tv)
    tv = [(x, y - mny, z) for (x, y, z) in tv]
    tn = [(-nx, ny, -nz) for (nx, ny, nz) in normals]

    by_mat = {k: [] for k in ('body', 'glass', 'chrome', 'taillight', 'wheel')}
    for (m, vs, vns, o) in sel:
        if len(vs) != 3:
            continue
        # Зеркало (доворот 180°) меняет обход треугольников — разворачиваем
        # обратный порядок, иначе в flame_3d (с отсечением задних граней)
        # кузов будет «вывернуты наизнанку».
        by_mat[KEEP[o]].append(
            ([remap[vs[1]], remap[vs[0]], remap[vs[2]]],
             [vns[1], vns[0], vns[2]]))

    lines = ['mtllib mercedes540k.mtl']
    for (x, y, z) in tv:
        lines.append(f'v {x:.5f} {y:.5f} {z:.5f}')
    for (nx, ny, nz) in tn:
        lines.append(f'vn {nx:.4f} {ny:.4f} {nz:.4f}')
    with open(os.path.join(OUT, 'mercedes540k.obj'), 'w') as fo:
        fo.write('\n'.join(lines) + '\n')
        for mat in by_mat:
            fo.write(f'usemtl {mat}\n')
            for vs, vns in by_mat[mat]:
                fo.write('f ' + ' '.join(f'{vs[k] + 1}//{vns[k] + 1}'
                                         for k in range(3)) + '\n')
    # Линейные цвета (шейдер делает pow(c, 1/2.2)).
    mtl = (
        'newmtl body\nKd 0.028 0.003 0.007\n'      # тёмный wine #38101C ^2.2
        'newmtl glass\nKd 0.007 0.016 0.032\n'
        'newmtl chrome\nKd 0.796 0.816 0.839\n'
        'newmtl taillight\nKd 0.66 0.023 0.023\n'
        'newmtl wheel\nKd 0.05 0.05 0.055\n'
    )
    with open(os.path.join(OUT, 'mercedes540k.mtl'), 'w') as fm:
        fm.write(mtl)
    print(f'kabrio->mercedes540k: faces={sum(len(v) for v in by_mat.values())}')


if __name__ == '__main__':
    main()
