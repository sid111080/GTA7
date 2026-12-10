#!/usr/bin/env python3
"""Раскрашивает police.obj под «Highway Patrol» (фото игрока, Dodge Polara
1969): чёрный кузов + белые двери/крыша + красные маячки + жёлтый номер.

Модель высокополигональная (33k вершин) с пересекающимися оболочками —
перекраска целых материалов не годится: тёмная краска покрывает и двери,
и капот. Поэтому грани тёмных («кузовных») материалов режутся по
положению центроида грани:
  * двери (|x|>0.68, 0.42<y<0.96, -1.05<z<0.95)  -> livery_white;
  * крыша (y>1.02)                                -> livery_white;
  * остальное                                     -> прежний материал.
Хром/бамперы (Kd>0.07) не трогаются. Внутренние оболочки (|x|<0.68)
остаются тёмными — сквозь стёкла виден тёмный салон.

Дополнительно добавляется геометрия: два красных колпака-маячка (капот/
стойка) и жёлтая табличка номера на переднем бампере (по фото).

Запуск:  python3 tool/process_police_livery.py
Оригиналы: tool/backup/police.obj, tool/backup/police.mtl
"""
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'police.obj')
MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'police.mtl')

BODY_KD_MAX = 0.07  # материалы темнее — «кузовная» краска


def parse_mtl(path):
    kd = {}
    cur = None
    for line in open(path):
        if line.startswith('newmtl '):
            cur = line.split(' ', 1)[1].strip()
        elif line.startswith('Kd ') and cur:
            q = line.split()
            kd[cur] = (float(q[1]), float(q[2]), float(q[3]))
    return kd


def box(cx, cy, cz, sx, sy, sz):
    """Возвращает (8 вершин, 12 треугольников CCW наружу)."""
    hx, hy, hz = sx / 2, sy / 2, sz / 2
    vs = [
        (cx - hx, cy - hy, cz - hz), (cx + hx, cy - hy, cz - hz),
        (cx + hx, cy - hy, cz + hz), (cx - hx, cy - hy, cz + hz),
        (cx - hx, cy + hy, cz - hz), (cx + hx, cy + hy, cz - hz),
        (cx + hx, cy + hy, cz + hz), (cx - hx, cy + hy, cz + hz),
    ]
    tris = [
        (0, 3, 2), (0, 2, 1),  # низ
        (4, 5, 6), (4, 6, 7),  # верх
        (3, 7, 6), (3, 6, 2),  # перед (+Z)
        (0, 1, 5), (0, 5, 4),  # зад (-Z)
        (1, 2, 6), (1, 6, 5),  # право (+X)
        (0, 4, 7), (0, 7, 3),  # лево (-X)
    ]
    return vs, tris


def main():
    kd = parse_mtl(MTL)
    body_mats = {m for m, c in kd.items() if max(c) < BODY_KD_MAX}
    print('кузовные материалы:', sorted(m[:8] for m in body_mats))

    # Идемпотентность: повторный запуск ничего не удваивает.
    mtl_text = open(MTL).read()
    if 'livery_white' in mtl_text:
        raise SystemExit('ливрея уже применена — восстанови originals из '
                         'tool/backup/ и запусти снова')

    lines = open(OBJ).read().split('\n')
    header = []          # все строки без граней (v/vt/vn/mtllib/комменты)
    pos = []             # позиции вершин (для центроидов граней)
    groups = {}          # материал -> список строк f
    order = []           # порядок материалов как в файле
    cur = None
    for line in lines:
        if line.startswith('v '):
            q = line.split()
            pos.append((float(q[1]), float(q[2]), float(q[3])))
            header.append(line)
        elif line.startswith('f '):
            groups.setdefault(cur, []).append(line)
            if cur not in order:
                order.append(cur)
        elif line.startswith('usemtl '):
            cur = line.split(' ', 1)[1].strip()
        else:
            header.append(line)

    # --- перекраска дверей/крыши -------------------------------------------
    stats = {'door': 0, 'roof': 0}
    new_groups = {m: [] for m in order}
    for mat in order:
        for f in groups.get(mat, []):
            idx = [int(t.split('/')[0]) - 1 for t in f.split()[1:4]]
            cx = (pos[idx[0]][0] + pos[idx[1]][0] + pos[idx[2]][0]) / 3
            cy = (pos[idx[0]][1] + pos[idx[1]][1] + pos[idx[2]][1]) / 3
            cz = (pos[idx[0]][2] + pos[idx[1]][2] + pos[idx[2]][2]) / 3
            out = mat
            if mat in body_mats:
                if abs(cx) > 0.68 and 0.42 < cy < 0.96 and -1.05 < cz < 0.95:
                    out = 'livery_white'
                    stats['door'] += 1
                elif cy > 1.02:
                    out = 'livery_white'
                    stats['roof'] += 1
            if out not in order:
                order.append(out)
            new_groups.setdefault(out, []).append(f)

    # --- геометрия: маячки и номер (по фото) --------------------------------
    add_groups = {'beacon_red': [], 'plate_yellow': []}
    boxes = [
        ('beacon_red', 0.42, 0.99, 1.28, 0.13, 0.11, 0.13),  # капот
        ('beacon_red', 0.58, 1.12, 1.02, 0.12, 0.12, 0.12),  # стойка
        ('plate_yellow', 0.0, 0.52, 2.09, 0.38, 0.20, 0.04),  # номер
    ]
    off = len(pos)
    for mat, cx, cy, cz, sx, sy, sz in boxes:
        vs, tris = box(cx, cy, cz, sx, sy, sz)
        for v in vs:
            header.append('v %.5f %.5f %.5f' % v)
        for a, b, c in tris:
            add_groups[mat].append(
                'f %d %d %d' % (off + a + 1, off + b + 1, off + c + 1),
            )
        off += 8
    order += ['beacon_red', 'plate_yellow']

    # --- запись --------------------------------------------------------------
    out_lines = list(header)
    for mat in order:
        fs = new_groups.get(mat, []) + add_groups.get(mat, [])
        if fs:
            out_lines.append('usemtl ' + mat)
            out_lines += fs
    open(OBJ, 'w').write('\n'.join(out_lines) + '\n')

    with open(MTL, 'a') as f:
        f.write(
            '\n# Ливрея «Highway Patrol» (tool/process_police_livery.py):\n'
            'newmtl livery_white\nKd 0.62 0.62 0.60\n'
            'newmtl beacon_red\nKd 0.55 0.03 0.03\n'
            'newmtl plate_yellow\nKd 0.55 0.42 0.04\n',
        )
    print(f'двери: {stats["door"]} граней, крыша: {stats["roof"]} граней '
          f'-> livery_white')
    print('добавлено граней (маячки+номер): '
          f'{len(add_groups["beacon_red"]) + len(add_groups["plate_yellow"])}')
    print(f'-> {OBJ}\n-> {MTL}')


if __name__ == '__main__':
    main()
