#!/usr/bin/env python3
"""Обработка моделей персонажей для игры.

Из исходников в `assets/Eva Navarro 3D Animated Model/` и `assets/Man/`
делает чистые копии в `assets/characters/`:
- масштабирует в метры (рост ~1.75 м), поворачивает так, чтобы персонаж
  смотрел в +Z (исходники смотрят в +X), центрирует по X/Z, низ на y=0;
- компенсирует перестановку UV в ObjParser flame_3d (он читает vt граней
  в порядке [0, 2, 1] — меняем местами UV 2-го и 3-го угла, чтобы после
  его перестановкиmapping был правильным);
- у EVA нормализует UV в [0, 1]: V записан отрицательным (знак снимаем),
  U может выходить за диапазон (берём дробную часть);
- переписывает MTL: Kd — средний цвет текстуры (в линейном пространстве),
  map_Kd — скопированные текстуры с префиксом eva_/man_ (имена в двух
  папках пересекаются: default-grey.jpg).

Текстуры при загрузке в игру (lib/game/world/character_model.dart) ещё
переворачиваются по строкам и переводятся sRGB -> linear.
"""
import math
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from process_traffic_models import srgb_to_linear, texture_color  # noqa: E402


def texture_avg_color(src):
    """Средний цвет текстуры; JPEG конвертируется в PNG через sips."""
    if src.lower().endswith(('.jpg', '.jpeg')):
        tmp = tempfile.NamedTemporaryFile(suffix='.png', delete=False)
        tmp.close()
        subprocess.run(['sips', '-s', 'format', 'png', src, '--out', tmp.name],
                       check=True, capture_output=True)
        try:
            return texture_color(tmp.name)
        finally:
            os.unlink(tmp.name)
    return texture_color(src)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'assets', 'characters')
SCALE = 0.7  # рост 2.5 (нормализован RigModels) -> ~1.75 м


def load_obj(path):
    """v/tt/usemtl-группы граней. Возвращает (verts, vts, faces)."""
    verts, vts = [], []
    faces = []  # (mat, [(v_idx, vt_idx) x3])
    cur = '__default__'
    for line in open(path, errors='ignore'):
        if line.startswith('usemtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('v '):
            q = line.split()
            verts.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('vt '):
            q = line.split()
            vts.append((float(q[1]), float(q[2])))
        elif line.startswith('f '):
            corners = []
            for tok in line.split()[1:]:
                p = tok.split('/')
                corners.append((int(p[0]) - 1,
                                int(p[1]) - 1 if len(p) > 1 and p[1] else -1))
            if len(corners) == 3:
                faces.append((cur, corners))
    return verts, vts, faces


def load_mtl(path):
    """material -> map_Kd (если указан)."""
    result = {}
    cur = None
    for line in open(path, errors='ignore'):
        if line.startswith('newmtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('map_Kd ') and cur:
            result[cur] = line.split(None, 1)[1].strip()
    return result


def process(name, src_dir, obj_name, mtl_name, flip_v=False):
    obj_path = os.path.join(src_dir, obj_name)
    mtl_path = os.path.join(src_dir, mtl_name)
    verts, vts, faces = load_obj(obj_path)
    mat_tex = load_mtl(mtl_path)

    # Нормализация UV.
    if flip_v:
        # EVA: V записан отрицательным — снимаем знак.
        vts = [(u, -v if v <= 0 else v) for (u, v) in vts]
    # Обрезаем V по [0, 1] (у EVA mat_4/mat_9 выбросы; текстуры там однотонные).
    vts = [(u, min(1.0, max(0.0, v))) for (u, v) in vts]
    # ФЛИП ОРИЕНТАЦИИ: модели используют v=0 = НИЗ текстуры, а flame_3d
    # сэмплирует v=0 как ПЕРВУЮ строку изображения (проверено офлайн-рендером
    # и долей кожи на вершинах лица: EVA 64.5% vs 1.5%, MAN 25.1% vs 7.3% —
    # без флипа лицо перевёрнуто).
    vts = [(u, 1.0 - v) for (u, v) in vts]
    # U заворачиваем в [0, 1) (у EVA mat_1/mat_9 U вне диапазона).
    vts = [(u - math.floor(u) if (u < 0 or u >= 1) else u, v)
           for (u, v) in vts]

    # Трансформ: масштаб, поворот -90° вокруг Y (морда +X -> +Z):
    # (x, y, z) -> (-z, y, x).
    tv = []
    for (x, y, z) in verts:
        x *= SCALE
        y *= SCALE
        z *= SCALE
        tv.append((-z, y, x))
    mnx = min(p[0] for p in tv); mxx = max(p[0] for p in tv)
    mny = min(p[1] for p in tv)
    mnz = min(p[2] for p in tv); mxz = max(p[2] for p in tv)
    cx, cz = (mnx + mxx) / 2, (mnz + mxz) / 2
    tv = [(x - cx, y - mny, z - cz) for (x, y, z) in tv]

    # Текстуры: копируем с префиксом, считаем средний цвет для Kd.
    # Копируем только текстуры материалов, реально используемых гранями
    # (в MTL бывают неиспользуемые заглушки вроде default-grey.jpg).
    used_mats = {m for (m, _) in faces}
    os.makedirs(OUT, exist_ok=True)
    colors = {}
    tex_out = {}
    for mat, tex in mat_tex.items():
        if not tex or mat not in used_mats:
            continue
        src = os.path.join(src_dir, tex)
        if not os.path.exists(src):
            print(f'  !! нет текстуры {tex} (материал {mat})')
            continue
        dst_name = f'{name}_{tex}'
        shutil.copyfile(src, os.path.join(OUT, dst_name))
        tex_out[mat] = dst_name
        col = texture_avg_color(src) or (128, 128, 128)
        colors[mat] = col

    # OBJ: v/tt/usemtl/f с компенсацией перестановки UV парсера
    # (UV 2-го и 3-го угла меняются местами).
    with open(os.path.join(OUT, f'{name}.obj'), 'w') as fo:
        fo.write(f'mtllib {name}.mtl\n')
        for (x, y, z) in tv:
            fo.write(f'v {x:.5f} {y:.5f} {z:.5f}\n')
        for (u, v) in vts:
            fo.write(f'vt {u:.6f} {v:.6f}\n')
        by_mat = {}
        for (m, corners) in faces:
            by_mat.setdefault(m, []).append(corners)
        for m, fl in by_mat.items():
            fo.write(f'usemtl {m}\n')
            for corners in fl:
                (v0, t0), (v1, t1), (v2, t2) = corners
                # Парсер flame_3d читает vt в порядке [0, 2, 1] — пишем
                # t1/t2 переставленными, чтобы после его перестановки
                # каждый угол получил свой UV.
                fo.write(f'f {v0 + 1}/{t0 + 1} {v1 + 1}/{t2 + 1} '
                         f'{v2 + 1}/{t1 + 1}\n')

    # MTL: Kd — линейный средний цвет текстуры (запасной вариант, если
    # текстура не загрузится), map_Kd — скопированное имя.
    with open(os.path.join(OUT, f'{name}.mtl'), 'w') as fm:
        for mat in by_mat:
            fm.write(f'newmtl {mat}\n')
            r, g, b = colors.get(mat, (128, 128, 128))
            fm.write(f'Kd {srgb_to_linear(r)} {srgb_to_linear(g)} '
                     f'{srgb_to_linear(b)}\n')
            if mat in tex_out:
                fm.write(f'map_Kd {tex_out[mat]}\n')
        print(f'{name}: verts={len(tv)} faces={sum(len(f) for f in by_mat.values())} '
              f'mats={len(by_mat)} tex={len(tex_out)}')


if __name__ == '__main__':
    process('eva', os.path.join(ROOT, 'assets', 'Eva Navarro 3D Animated Model'),
            'EG5YBR35P36PFPNFQL6A0YDJ0.obj', 'EG5YBR35P36PFPNFQL6A0YDJ0.mtl',
            flip_v=True)
    process('man', os.path.join(ROOT, 'assets', 'Man'),
            '7C10ZTOCDFGRSEP823Q3UN8YY.obj', '7C10ZTOCDFGRSEP823Q3UN8YY.mtl')
    process('man2', os.path.join(ROOT, 'assets', 'man2'),
            'man2.obj', '3PZWQQYWL37FWN5I0TJ6LMWBH.mtl',
            flip_v=True)
