"""ProLoot Bench: сборка зданий из модульных фасадов Poly Haven в Blender.

Наборы modular_factory_facade и modular_urban_apartments_facade устроены одинаково:
модуль стены 3 × 3 м, начало координат — правый нижний край модуля, наружу — −Y.
Угловые детали занимают по одному модулю на двух сторонах.
"""
import math
import os
import glob
import bpy

ASSETS = r"D:\ProLootBench\assets\models"
MOD = 3.0          # ширина модуля, м
FLOOR = 3.0        # высота этажа, м


def _kit_collection(name):
    root = bpy.data.collections.get("PLB_Kits") or bpy.data.collections.new("PLB_Kits")
    if root.name not in bpy.context.scene.collection.children:
        bpy.context.scene.collection.children.link(root)
    root.hide_render = True
    root.hide_viewport = True
    col = bpy.data.collections.get("kit_" + name)
    return root, col


def load_kit(name):
    """Импортирует набор один раз; возвращает {имя детали: объект}."""
    root, col = _kit_collection(name)
    if col is None:
        col = bpy.data.collections.new("kit_" + name)
        root.children.link(col)
        f = glob.glob(os.path.join(ASSETS, name, "*.gltf"))[0]
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=f)
        for o in set(bpy.data.objects) - before:
            for c in list(o.users_collection):
                c.objects.unlink(o)
            col.objects.link(o)
            o["plb_piece"] = o.name.split(".")[0]
    return {o["plb_piece"]: o for o in col.objects if o.type == "MESH" and "plb_piece" in o}


def place(kit, piece, target, x, y, z, rot_deg, parent=None):
    src = kit.get(piece)
    if src is None:
        return None
    o = bpy.data.objects.new(piece, src.data)          # связанная копия: геометрия общая
    o.location = (x, y, z)
    o.rotation_euler = (0.0, 0.0, math.radians(rot_deg))
    o["plb_kit"] = src.users_collection[0].name[4:]
    o["plb_piece"] = piece
    target.objects.link(o)
    if parent is not None:
        o.parent = parent
    return o


def building(kit, target, ox, oy, oz, rot, w, d, floors, style, rng):
    """Прямоугольное здание w × d модулей и floors этажей. Возвращает корневой объект."""
    root = bpy.data.objects.new(f"bld_{style}_{w}x{d}x{floors}", None)
    root.location = (ox, oy, oz)
    root.rotation_euler = (0, 0, math.radians(rot))
    target.objects.link(root)
    W, D = w * MOD, d * MOD
    sides = [  # (поворот, функция позиции модуля k, число модулей)
        (0, lambda k: (MOD * k, 0.0), w),
        (180, lambda k: (MOD * (k - 1), D), w),
        (90, lambda k: (W, MOD * k), d),
        (-90, lambda k: (0.0, MOD * (k - 1)), d),
    ]
    joints = [
        (0, lambda k: (MOD * k, 0.0), w), (180, lambda k: (MOD * k, D), w),
        (90, lambda k: (W, MOD * k), d), (-90, lambda k: (0.0, MOD * k), d),
    ]
    # Угловая деталь: вершина угла лежит в локальной точке (−3, 0), фасад идёт по +X, возврат по +Y.
    # corners: (вершина угла, поворот); деталь ставится в V − R·(−3, 0), угловой пилон — в саму вершину.
    corners = [((0.0, 0.0), 0), ((W, 0.0), 90), ((W, D), 180), ((0.0, D), -90)]

    def corner_origin(v, r):
        a = math.radians(r)
        return v[0] + 3.0 * math.cos(a), v[1] + 3.0 * math.sin(a)

    def put(piece, x, y, z, r):
        return place(kit, piece, target, x, y, z, r, root)

    upper = style["upper"]
    for f in range(floors):
        z = f * FLOOR
        for si, (r, pos, n) in enumerate(sides):
            for k in range(2, n):
                x, y = pos(k)
                if f == 0:
                    wall = style["door"] if si == 0 and k == (n + 1) // 2 else style["ground"]
                else:
                    wall = upper[min(f - 1, len(upper) - 1)] if f < floors - 1 else style["top"]
                put(wall, x, y, z, r)
                put(wall.replace("wall_", "", 1), x, y, z, r)          # окно или дверь в проёме
                if f == 0:
                    put("dado_" + wall[5:] if wall.startswith("wall_door") else "dado_standard_standard_01", x, y, z, r)
        for v, r in corners:
            x, y = corner_origin(v, r)
            put("wall_standard_corner_large_01", x, y, z, r)
            put("wall_pier_corner_01", v[0], v[1], z, r)
            if f == 0:
                put("dado_standard_corner_large_01", x, y, z, r)
                put("dado_pier_corner_01", v[0], v[1], z, r)
        for r, pos, n in joints:
            for k in range(1, n):
                x, y = pos(k)
                put("wall_pier_standard_01", x, y, z, r)
                if f == 0:
                    put("dado_pier_pedestal_01", x, y, z, r)
    # Пояс над первым этажом и венец по верху
    for course, zc in ((style["cornice"], FLOOR), ("crown", floors * FLOOR)):
        if course is None or (course != "crown" and floors < 2):
            continue
        for r, pos, n in sides:
            for k in range(2, n):
                x, y = pos(k)
                put(f"{course}_standard_standard_01", x, y, zc, r)
        for v, r in corners:
            x, y = corner_origin(v, r)
            put(f"{course}_standard_corner_large_01", x, y, zc, r)
            put(f"{course}_pier_corner_01", v[0], v[1], zc, r)
        for r, pos, n in joints:
            for k in range(1, n):
                x, y = pos(k)
                put(f"{course}_pier_pedestal_01" if course == "crown" else f"{course}_pier_standard_01", x, y, zc, r)
    # Плоская крыша
    me = bpy.data.meshes.new("roof")
    me.from_pydata([(0, 0, 0), (W, 0, 0), (W, D, 0), (0, D, 0)], [], [(0, 1, 2, 3)])
    roof = bpy.data.objects.new("roof", me)
    roof.location = (0, 0, floors * FLOOR - 0.05)
    roof["plb_material"] = "roof"
    target.objects.link(roof)
    roof.parent = root
    return root


FACTORY = {
    "ground": "wall_window_tall_large_01", "door": "wall_door_recessed_large_01",
    "upper": ["wall_window_centered_large_02", "wall_window_centered_large_03"], "top": "wall_window_centered_large_04",
    "cornice": "cornice01",
}
