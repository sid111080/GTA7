#!/usr/bin/env python3
"""Запекает текстуры ZIL_emergency в цвета граней (как Москвич/полиция/UAZ).

Источник: assets/models/ZIL_emergency/ZIL_emergency.obj + model.mtl
(6 PNG-карт). Нормализация та же, что у traffic/emergency.obj: y += 1.95
(низ на y=0), x/z без изменений — морда +Z.

Запуск:  uv run --with pillow python3 tool/bake_zil_textures.py
Результат: assets/models/traffic/emergency.obj + emergency.mtl
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC_DIR = os.path.join(ROOT, 'assets', 'models', 'ZIL_emergency')
SRC = os.path.join(SRC_DIR, 'ZIL_emergency.obj')
MTL = os.path.join(SRC_DIR, 'model.mtl')
OUT_OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'emergency.obj')
OUT_MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'emergency.mtl')
Y_SHIFT = 1.95
PALETTE = 256

# Двери (материал d2db…) в модели — несколько крупных граней на всю панель,
# поэтому при запекании «один цвет на грань» окно и трафарет «518» схлопывались
# в сплошную красную дверь. Для этой текстуры грани режутся на под-треугольники
# (midpoint-субдивизия), пока UV-габарит не станет меньше TOL — тогда
# запечатлеваются и тёмное окно, и белая цифра, и ручка.
# Для бортов (2b2158a0: красная полоса + надпись «АВАРИЙНАЯ ТЕХНИЧЕСКАЯ
# СЛУЖБА» + тёмные окна) нужна более мелкая сетка — тонкие буквы.
SUBDIV_TOL = {'d2db584e': 0.012, '2b2158a0': 0.009}
SUBDIV_MAXD = {'d2db584e': 6, '2b2158a0': 4}


def subdivide(vi, uv, depth, out, verts, vkey, vlist, tol, maxd, checker):
    """Midpoint-субдивизия треугольника; листья несут цвет-сэмпл.

    Середины рёбер — геометрические (среднее координат вершин), с дедупом
    по координате (общие рёберные середины дают один индекс — без щелей).
    При мелком UV-габарите или равномерном участке текстуры (checker)
    треугольник добавляется в out как лист — ровные жёлтые борта не режем,
    иначе из них получаются сотни тысяч одинаковых граней.
    """
    us = [p[0] for p in uv]
    vs = [p[1] for p in uv]
    diag = max(max(us) - min(us), max(vs) - min(vs))
    if diag <= tol or depth >= maxd or checker(uv):
        out.append((vi, uv))
        return

    def mid(a, b, ua, ub):
        pa, pb = verts[a], verts[b]
        p = ((pa[0] + pb[0]) / 2, (pa[1] + pb[1]) / 2, (pa[2] + pb[2]) / 2)
        k = (round(p[0], 5), round(p[1], 5), round(p[2], 5))
        if k not in vkey:
            vkey[k] = len(vlist)
            vlist.append(p)
        return vkey[k], ((ua[0] + ub[0]) / 2, (ua[1] + ub[1]) / 2)

    m01 = mid(vi[0], vi[1], uv[0], uv[1])
    m12 = mid(vi[1], vi[2], uv[1], uv[2])
    m20 = mid(vi[2], vi[0], uv[2], uv[0])
    subdivide((vi[0], m01[0], m20[0]), (uv[0], m01[1], m20[1]), depth + 1,
              out, verts, vkey, vlist, tol, maxd, checker)
    subdivide((m01[0], vi[1], m12[0]), (m01[1], uv[1], m12[1]), depth + 1,
              out, verts, vkey, vlist, tol, maxd, checker)
    subdivide((m20[0], m12[0], vi[2]), (m20[1], m12[1], uv[2]), depth + 1,
              out, verts, vkey, vlist, tol, maxd, checker)
    subdivide((m01[0], m12[0], m20[0]), (m01[1], m12[1], m20[1]), depth + 1,
              out, verts, vkey, vlist, tol, maxd, checker)


def main():
    from PIL import Image
    import collections

    # материал -> PNG
    mats = {}
    cur = None
    for line in open(MTL):
        if line.startswith('newmtl'):
            cur = line.split()[1]
        elif line.startswith('map_Kd') and cur:
            mats[cur] = line.split(' ', 1)[1].strip()

    imgs = {}
    for m, tex in mats.items():
        p = os.path.join(SRC_DIR, tex)
        if not os.path.exists(p):
            continue
        im = Image.open(p).convert('RGB')
        small = im.resize((min(512, im.width), min(512, im.height)))
        # уменьшенная копия (256px) для чека uniformности: даунскейл
        # усредняет шум/грязь, а полосы/буквы/окна остаются различимы
        blur = im.resize((256, 256))
        w, h = im.size
        imgs[m] = (im.tobytes(), w, h, small, blur.tobytes())

    # Палитра: каждая текстура квантуется отдельно на своём крупном
    # превью (общая монтага 160px мыли красные двери/капот в тёмные
    # тона соседних текстур), цвета объединяются и дедуплицируются.
    seen = set()
    pal = []
    for m, (im, size, px, small, _blur) in imgs.items():
        q = small.quantize(colors=PALETTE, method=Image.MEDIANCUT).convert('RGB')
        for c in q.getdata():
            if c not in seen:
                seen.add(c)
                pal.append(c)
    print('палитра: %d цветов' % len(pal))
    # кэш цвет->имя материала: иначе 113k граней × палитра считаются минуты.
    color_cache = {}
    pdict = {c: i for i, c in enumerate(pal)}

    verts = []
    vts = []
    faces = []          # (vi, ti, mat)
    cur_m = None
    for line in open(SRC):
        if line.startswith('v '):
            q = line.split()
            verts.append((float(q[1]), float(q[2]) + Y_SHIFT, float(q[3])))
        elif line.startswith('vt '):
            q = line.split()
            vts.append((float(q[1]), float(q[2])))
        elif line.startswith('usemtl'):
            cur_m = line.split(' ', 1)[1].strip()
        elif line.startswith('f ') and cur_m:
            t = line.split()
            toks = []
            for k in (1, 2, 3):
                parts = t[k].split('/')
                vi = int(parts[0]) - 1
                ti = int(parts[1]) - 1 if len(parts) > 1 and parts[1] else 0
                toks.append((vi, ti))
            faces.append((toks, cur_m))

    print('источник: %d вершин, %d граней, текстур: %d'
          % (len(verts), len(faces), len(imgs)))

    # дедуп вершин для субдивизии: общие рёбра должны давать одинаковые
    # индексы вершин, иначе на швах будут щели. Ключ — координаты вершины.
    vkey = {}
    vlist = list(verts)
    for v in verts:
        k = (round(v[0], 5), round(v[1], 5), round(v[2], 5))
        if k not in vkey:
            vkey[k] = len(vlist)
            vlist.append(v)
    # индекс исходной вершины i -> позиция в vlist
    remap = [vkey[(round(verts[i][0], 5), round(verts[i][1], 5),
                   round(verts[i][2], 5))] for i in range(len(verts))]

    subdiv_faces = []
    plain_faces = []
    for toks, m in faces:
        # перенумерация вершин через remap (в источнике могут быть дубли)
        toks = [(remap[t[0]], t[1]) for t in toks]
        tol = next((t for p, t in SUBDIV_TOL.items() if m.startswith(p)), None)
        maxd = next((d for p, d in SUBDIV_MAXD.items() if m.startswith(p)), 0)
        if tol is not None:
            us = []
            for _, ti in toks:
                us.append(vts[ti] if ti < len(vts) else (0.0, 0.0))
            leaves = []
            buf, w, h, _, blur = imgs[m]

            snapcache = {}

            def snap(c, buf=buf, w=w, h=h):
                # ближайший цвет палитры (шум текстуры не должен считать
                # «разнообразным»: сравниваем квантованные, а не сырые)
                k = (c[0] >> 4, c[1] >> 4, c[2] >> 4)
                r = snapcache.get(k)
                if r is None:
                    r = min(pal, key=lambda cc: (cc[0] - c[0]) ** 2
                            + (cc[1] - c[1]) ** 2 + (cc[2] - c[2]) ** 2)
                    snapcache[k] = r
                return r

            def checker(uvp, buf=blur, w=256, h=256):
                # равномерен ли участок (3x3 сэмпл) — не режем ровные
                # борта; режем только полосы/буквы/окна. Сравнение со
                # СРЕДНИМ цветом (текстура загрязнённая, сравнение с
                # угловым сэмплом давало взрыв субдивизии).
                us_ = [p[0] for p in uvp]
                vs_ = [p[1] for p in uvp]
                pts = []
                for a in (0.25, 0.5, 0.75):
                    for b in (0.25, 0.5, 0.75):
                        u = (us_[0] * (1 - a) * (1 - b) + us_[1] * a * (1 - b)
                             + us_[2] * (1 - a) * b)
                        v = (vs_[0] * (1 - a) * (1 - b) + vs_[1] * a * (1 - b)
                             + vs_[2] * (1 - a) * b)
                        u = min(max(u, 0.0), 0.99999)
                        v = min(max(v, 0.0), 0.99999)
                        i0 = (int((1 - v) * h) * w + int(u * w)) * 3
                        pts.append(buf[i0:i0 + 3])
                avg = [sum(p[i] for p in pts) / 9 for i in range(3)]
                for c in pts:
                    if (abs(c[0] - avg[0]) + abs(c[1] - avg[1])
                            + abs(c[2] - avg[2]) >= 100):
                        return False
                return True

            subdivide([t[0] for t in toks], us, 0, leaves,
                      vlist, vkey, vlist, tol, maxd, checker)
            # листья ссылаются на индексы vlist; UV-центроид храним рядом
            # (ti-индексы не нужны — цвет берём из uvs)
            subdiv_faces.extend(
                ([(v, 0) for v in lv], m, lu) for lv, lu in leaves)
        else:
            plain_faces.append((toks, m, None))
    verts = vlist
    faces = subdiv_faces + plain_faces
    print('после субдивизии дверей: %d граней' % len(faces))

    def material_for(u, v, im):
        """Цвет текстурного пикселя (u,v) -> имя материала-палитры."""
        buf, w, h = im[0], im[1], im[2]
        u = min(max(u, 0.0), 0.99999)
        v = min(max(v, 0.0), 0.99999)
        x = int(u * w)
        y = int((1 - v) * h)
        i0 = (y * w + x) * 3
        c = (buf[i0], buf[i0 + 1], buf[i0 + 2])
        name = color_cache.get(c)
        if name is None:
            best = min(pal, key=lambda cc: (cc[0] - c[0]) ** 2
                       + (cc[1] - c[1]) ** 2 + (cc[2] - c[2]) ** 2)
            name = 'mat_%03d' % pdict[best]
            color_cache[c] = name
            groups.setdefault(name, ([], best))
            if name not in order:
                order.append(name)
        return name

    groups = {}
    order = []
    for toks, m, uvs in faces:
        im = imgs.get(m)
        if im is None:
            name = 'mat_plain'
        else:
            if uvs is not None:
                u = sum(p[0] for p in uvs) / 3
                v = sum(p[1] for p in uvs) / 3
            else:
                us = 0.0
                vs = 0.0
                n = 0
                for _, ti in toks:
                    if ti < len(vts):
                        us += vts[ti][0]
                        vs += vts[ti][1]
                        n += 1
                if not n:
                    name = 'mat_plain'
                    if name not in groups:
                        groups[name] = ([], (255, 255, 255))
                        order.append(name)
                    groups[name][0].append(toks)
                    continue
                u = us / n
                v = vs / n
            name = material_for(u, v, im)
        if name not in groups:
            groups[name] = ([], (255, 255, 255))
            order.append(name)
        groups[name][0].append(toks)

    with open(OUT_OBJ, 'w') as fh:
        fh.write('mtllib emergency.mtl\no zil_emergency\n')
        for (x, y, z) in verts:
            fh.write('v %.4f %.4f %.4f\n' % (x, y, z))
        for name in order:
            fh.write('usemtl %s\n' % name)
            for toks in groups[name][0]:
                fh.write('f %d %d %d\n' % (toks[0][0] + 1, toks[1][0] + 1,
                                           toks[2][0] + 1))

    with open(OUT_MTL, 'w') as fh:
        for name in order:
            r, g, b = groups[name][1]
            fh.write('newmtl %s\n' % name)
            fh.write('Kd %.4f %.4f %.4f\n' % ((r / 255) ** 2.2,
                                              (g / 255) ** 2.2,
                                              (b / 255) ** 2.2))
    print('-> %s: %d граней, %d материалов' % (OUT_OBJ, len(faces), len(order)))


if __name__ == '__main__':
    main()
