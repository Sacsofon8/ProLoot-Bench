"""ProLoot Bench: генератор раскладки города.

Чистый Python без bpy: один и тот же код строит превью в Blender (tools/blender/plb_preview.py)
и файл assets/layout.json, по которому Godot собирает сцену (scripts/city.gd).

Координаты Blender: Z вверх, метры. Поворот — градусы вокруг Z.
Модульные фасады Poly Haven: модуль 3 × 3 м, начало координат детали — правый нижний край,
лицевая сторона смотрит в −Y. Угловая деталь: вершина угла в (−3, 0), фасад по +X, возврат по +Y.
"""
import json
import math
import os
import random

MOD = 3.0
FLOOR = 3.0
HERE = os.path.dirname(os.path.abspath(__file__))
KITS = {"factory": "modular_factory_facade", "apartments": "modular_urban_apartments_facade"}
PIECES = json.load(open(os.path.join(HERE, "kit_pieces.json")))

# Наборы окон: (первый этаж, дверь, средние этажи по очереди, верхний этаж)
STYLES = {
    "factory": [
        ("wall_window_tall_large_01", "wall_door_recessed_large_01",
         ["wall_window_centered_large_02", "wall_window_centered_large_03"], "wall_window_centered_large_04"),
        ("wall_window_tall_large_03", "wall_door_centered_large_01",
         ["wall_window_centered_medium_01", "wall_window_centered_medium_02"], "wall_window_centered_medium_03"),
        ("wall_window_tall_small_01", "wall_door_recessed_small_01",
         ["wall_window_tall_small_02", "wall_window_tall_small_03"], "wall_window_centered_small_01"),
        ("wall_window_centered_double_01", "wall_door_centered_small_01",
         ["wall_window_centered_double_02"], "wall_window_centered_double_03"),
    ],
    "apartments": [
        ("wall_window_centered_large_01", "wall_door_centered_large_01",
         ["wall_window_centered_double_01", "wall_window_centered_double_02"], "wall_window_centered_double_03"),
        ("wall_window_offset_small_01", "wall_door_offset_small_01",
         ["wall_window_offset_small_02", "wall_window_offset_small_03"], "wall_window_offset_small_04"),
        ("wall_window_centered_large_02", "wall_door_window_small_01",
         ["wall_window_centered_small_01", "wall_window_centered_small_02"], "wall_window_centered_small_03"),
    ],
}
CORNICE = {"factory": ["cornice01", "cornice02"], "apartments": ["cornice"]}


def rot2(x, y, deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    return x * c - y * s, x * s + y * c


class Layout:
    def __init__(self):
        self.pieces = {}      # "kit/piece" -> [x, y, z, r, ...]
        self.props = {}       # asset id -> [x, y, z, r, ...]
        self.boxes = []       # {"mat", "min": [..], "max": [..]} — крыши, дороги, бордюры
        self.lights = []      # [x, y, z, r, g, b, energy, range, shadow]
        self.emissive = []    # окна со светом: [kit/piece index]
        self.camera = []

    def piece(self, kit, name, x, y, z, r):
        if name not in PIECES[kit]:
            return False
        self.pieces.setdefault(f"{kit}/{name}", []).extend(
            [round(x, 3), round(y, 3), round(z, 3), int(round(r)) % 360])
        return True

    def prop(self, asset, x, y, z, r):
        self.props.setdefault(asset, []).extend([round(x, 3), round(y, 3), round(z, 3), round(r, 1) % 360])

    def box(self, mat, x0, y0, z0, x1, y1, z1):
        self.boxes.append({"mat": mat, "min": [round(min(x0, x1), 3), round(min(y0, y1), 3), round(min(z0, z1), 3)],
                           "max": [round(max(x0, x1), 3), round(max(y0, y1), 3), round(max(z0, z1), 3)]})

    def light(self, x, y, z, color, energy, rng, shadow):
        self.lights.append([round(x, 2), round(y, 2), round(z, 2), *color, energy, rng, 1 if shadow else 0])

    def to_json(self):
        return {"version": 1, "kits": KITS, "pieces": self.pieces, "props": self.props, "boxes": self.boxes,
                "lights": self.lights, "camera": self.camera}


def building(L, kit, ox, oy, rot, w, d, floors, rng):
    """Здание w × d модулей. (ox, oy) — мировая точка локального (0, 0); фасад (локальная сторона y=0) смотрит в −Y,
    повёрнутый на rot. Возвращает мировой прямоугольник."""
    ground, door, uppers, top = rng.choice(STYLES[kit])
    cornice = rng.choice(CORNICE[kit])
    W, D = w * MOD, d * MOD

    def put(name, x, y, z, r):
        wx, wy = rot2(x, y, rot)
        return L.piece(kit, name, ox + wx, oy + wy, z, r + rot)

    sides = [(0, lambda k: (MOD * k, 0.0), w), (90, lambda k: (W, MOD * k), d),
             (180, lambda k: (MOD * (k - 1), D), w), (-90, lambda k: (0.0, MOD * (k - 1)), d)]
    joints = [(0, lambda k: (MOD * k, 0.0), w), (90, lambda k: (W, MOD * k), d),
              (180, lambda k: (MOD * k, D), w), (-90, lambda k: (0.0, MOD * k), d)]
    corners = [((0.0, 0.0), 0), ((W, 0.0), 90), ((W, D), 180), ((0.0, D), -90)]

    def corner_origin(v, r):
        a = math.radians(r)
        return v[0] + 3.0 * math.cos(a), v[1] + 3.0 * math.sin(a)

    door_k = rng.randint(2, max(2, w - 1))
    for f in range(floors):
        z = f * FLOOR
        for si, (r, pos, n) in enumerate(sides):
            for k in range(2, n):
                x, y = pos(k)
                if f == 0:
                    wall = door if si == 0 and k == door_k else ground
                elif f == floors - 1:
                    wall = top
                else:
                    wall = uppers[(f - 1) % len(uppers)]
                if si > 0 and f > 0 and rng.random() < 0.18:
                    wall = "wall_standard_standard_01"          # глухие простенки на боковых и задних фасадах
                if not put(wall, x, y, z, r):
                    put("wall_standard_standard_01", x, y, z, r)
                    continue
                put(wall[5:], x, y, z, r)                        # окно или дверь в проёме
                if f == 0:
                    dado = "dado_" + wall[5:] if wall.startswith("wall_door") else "dado_standard_standard_01"
                    if not put(dado, x, y, z, r):
                        put("dado_standard_standard_01", x, y, z, r)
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
    for course, zc in ((cornice, FLOOR), ("crown", floors * FLOOR)):
        if course != "crown" and floors < 3:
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
    # крыша и перекрытие, чтобы сквозь окна не было видно неба
    c = [rot2(px, py, rot) for px, py in ((0, 0), (W, D))]
    x0, y0 = ox + c[0][0], oy + c[0][1]
    x1, y1 = ox + c[1][0], oy + c[1][1]
    top_z = floors * FLOOR
    L.box("roof", x0, y0, top_z - 0.3, x1, y1, top_z + 0.05)
    L.box("interior", x0, y0, 0.0, x1, y1, 0.02)
    # кондиционеры и вытяжки на крыше
    for _ in range(rng.randint(1, 3)):
        px, py = rng.uniform(2, W - 2), rng.uniform(2, D - 2)
        wx, wy = rot2(px, py, rot)
        L.prop("exterior_aircon_unit", ox + wx, oy + wy, top_z + 0.35, rng.choice((0, 90, 180, 270)))
    return min(x0, x1), min(y0, y1), max(x0, x1), max(y0, y1)


def street_furniture(L, rng, x0, x1, y_curb, side):
    """Тротуар вдоль улицы: фонари, гидранты, урны, машины у бордюра. side = +1 (север) или −1 (юг)."""
    facing = 180 if side > 0 else 0
    x = x0 + 4
    while x < x1 - 4:
        L.prop("street_lamp_01", x, y_curb + side * 0.8, 0.15, facing)
        L.light(x, y_curb + side * 0.8, 3.7, (1.0, 0.72, 0.42), 6.0, 16.0, True)
        x += 18
    x = x0 + 9
    while x < x1 - 6:
        roll = rng.random()
        yy = y_curb + side * rng.uniform(1.6, 2.6)
        if roll < 0.25:
            L.prop("metal_trash_can", x, yy, 0.15, facing)
        elif roll < 0.4:
            L.prop("fire_hydrant", x, y_curb + side * 0.6, 0.15, facing)
        elif roll < 0.55:
            L.prop("utility_box_01", x, yy, 0.15, facing)
        elif roll < 0.65:
            L.prop("korean_public_payphone_01", x, yy, 0.15, facing)
        x += rng.uniform(6, 12)
    x = x0 + 6
    while x < x1 - 6:
        if rng.random() < 0.55:
            L.prop("covered_car", x, y_curb - side * 1.3, 0.0, 90 + rng.uniform(-2, 2))
        x += rng.uniform(5.5, 9)
    for _ in range(rng.randint(1, 3)):
        L.prop("water_manhole_cover", rng.uniform(x0, x1), y_curb - side * rng.uniform(2.5, 4), 0.02, 0)


def yard_clutter(L, rng, cx, cy, r):
    """Кучка ящиков, бочек и мусора у здания."""
    items = ["wooden_crate_01", "plastic_crate_01", "barrel_03", "Barrel_01", "trashbag", "cardboard_box_01",
             "old_tyre", "propane_tank", "metal_jerrycan", "industrial_pastic_container", "portable_generator"]
    for _ in range(rng.randint(3, 7)):
        a = rng.choice(items)
        z = 0.15 + (0.3 if a == "old_tyre" else 0.0)
        L.prop(a, cx + rng.uniform(-r, r), cy + rng.uniform(-r * 0.5, r * 0.5), z, rng.uniform(0, 360))


def city(seed=7):
    rng = random.Random(seed)
    L = Layout()
    half_road, walk = 5.0, 3.5          # проезжая часть 10 м, тротуары по 3.5 м
    curb = half_road
    front = half_road + walk
    x_min, x_max = -132.0, 132.0
    cross = [-66.0, 0.0, 66.0]          # поперечные улицы
    # дороги и тротуары
    L.box("asphalt", x_min - 40, -half_road, -0.1, x_max + 40, half_road, 0.0)
    for cx in cross:
        L.box("asphalt", cx - half_road, -140, -0.1, cx + half_road, -half_road, 0.0)
        L.box("asphalt", cx - half_road, half_road, -0.1, cx + half_road, 140, 0.0)
    L.box("ground", x_min - 200, -260, -0.2, x_max + 200, 260, -0.1)
    blocks = []
    edges = [x_min] + cross + [x_max]
    for i in range(len(edges) - 1):
        bx0 = edges[i] + (half_road if i > 0 else 0)
        bx1 = edges[i + 1] - (half_road if i < len(edges) - 2 else 0)
        blocks.append((bx0, bx1))
    for side in (1, -1):
        for bx0, bx1 in blocks:
            L.box("sidewalk", bx0, side * curb, 0.0, bx1, side * front, 0.15)
            street_furniture(L, rng, bx0, bx1, side * curb, side)
            # первый ряд: фасады по линии застройки
            x = bx0 + 1.0
            while True:
                w = rng.randint(4, 8)
                if x + w * MOD > bx1 - 1.0:
                    break
                d = rng.randint(4, 7)
                kit = "apartments" if rng.random() < 0.45 else "factory"
                floors = rng.randint(4, 7) if kit == "apartments" else rng.randint(2, 5)
                if side > 0:
                    building(L, kit, x, front, 0, w, d, floors, rng)
                else:
                    building(L, kit, x + w * MOD, -front, 180, w, d, floors, rng)
                if kit == "factory" and rng.random() < 0.6:
                    yard_clutter(L, rng, x + w * MOD + 1.5, side * (front + 1.5), 1.4)
                x += w * MOD + rng.choice((0.0, 0.0, 3.0, 6.0))
            # задние ряды: силуэт выше и плотнее, чтобы за городом не было видно горизонта панорамы
            for row, (y_off, fl) in enumerate(((24.0, (6, 10)), (48.0, (7, 12)), (72.0, (8, 14)), (96.0, (9, 16)))):
                x = bx0 + rng.uniform(0, 4)
                while True:
                    w = rng.randint(5, 9)
                    if x + w * MOD > bx1:
                        break
                    d = rng.randint(4, 6)
                    floors = rng.randint(*fl)
                    kit = "apartments" if rng.random() < 0.7 else "factory"
                    y = side * (front + y_off)
                    if side > 0:
                        building(L, kit, x, y, 0, w, d, floors, rng)
                    else:
                        building(L, kit, x + w * MOD, y, 180, w, d, floors, rng)
                    x += w * MOD + rng.uniform(2, 6)
    # кольцо высоких домов по краям города с востока и запада
    for side_x in (-1, 1):
        for row in range(3):
            y = -120.0
            while y < 120.0:
                w = rng.randint(5, 8)
                floors = rng.randint(10, 18)
                ox = side_x * (x_max + 12 + row * 24)
                building(L, "apartments", ox, y, 90 if side_x > 0 else -90, w, 5, floors, rng)
                y += w * MOD + rng.uniform(3, 8)
    # стройплощадка у перекрёстка: ограждения и прожекторы
    for i in range(6):
        L.prop("concrete_road_barrier", 20 + i * 1.6, -half_road + 0.6, 0.0, 0)
    L.prop("flood_lights", 30, -half_road - 1.2, 0.15, 180)
    L.light(30, -half_road - 1.0, 2.2, (0.85, 0.92, 1.0), 10.0, 22.0, True)
    # маршрут камеры: проезд по главной улице, поворот на перекрёстке и подъём
    pts = [(-120, -1.5, 1.8, -90, 0, 2), (-90, 1.5, 2.2, -60, 2, 3), (-60, -2.0, 2.5, -30, -1, 4),
           (-30, 2.0, 3.5, 0, 3, 6), (-6, 0.0, 6.0, 0, 30, 10), (0, 24, 10.0, 0, 60, 14),
           (0, 52, 22.0, 5, 90, 40), (2, 92, 62.0, 40, 60, 20), (45, 60, 70.0, 90, 0, 10),
           (85, 18, 40.0, 120, 0, 4), (104, 0, 8.0, 130, 0, 3), (126, -2, 3.0, 150, 0, 2)]
    L.camera = [list(map(float, p)) for p in pts]
    return L


if __name__ == "__main__":
    import sys
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "..", "assets", "layout.json")
    data = city().to_json()
    with open(out, "w") as f:
        json.dump(data, f, separators=(",", ":"))
    n = sum(len(v) // 4 for v in data["pieces"].values())
    p = sum(len(v) // 4 for v in data["props"].values())
    print(f"{out}: {n} деталей фасадов, {len(data['pieces'])} видов; {p} предметов; {len(data['lights'])} источников света;"
          f" {os.path.getsize(out) // 1024} КБ")
