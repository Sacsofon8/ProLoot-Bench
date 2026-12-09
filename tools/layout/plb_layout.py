"""ProLoot Bench: генератор раскладки заводского квартала (по мотивам «Красного треугольника», Петербург).

Чистый Python без bpy: один и тот же код строит превью в Blender (tools/blender/plb_preview.py)
и файл assets/layout.json, по которому Godot собирает сцену (scripts/city.gd).

Координаты Blender: Z вверх, метры. Поворот — градусы вокруг Z.
Модульные фасады Poly Haven: модуль 3 × 3 м, начало координат детали — правый нижний край,
лицевая сторона смотрит в −Y. Угловая деталь: вершина угла в (−3, 0), фасад по +X, возврат по +Y.
Навесные предметы (фонари, кондиционеры, водостоки) крепятся задней стороной к плоскости y = 0 и смотрят в −Y.

Квартал: мощёный проезд вдоль X, по обе стороны сплошная стена кирпичных корпусов с проходами во дворы,
за дворами второй и третий ряд корпусов, проезд замыкает поперечный корпус с трубой котельной.
"""
import json
import math
import os
import random

MOD = 3.0
FLOOR = 3.0
HERE = os.path.dirname(os.path.abspath(__file__))
KITS = {
    "factory": "modular_factory_facade",
    "fence": "modular_chainlink_fence", "poles": "modular_electricity_poles",
    "gutter": "modular_metal_gutter",
}
PIECES = json.load(open(os.path.join(HERE, "kit_pieces.json")))

# Наборы окон заводского фасада: (первый этаж, дверь, средние этажи по очереди, верхний этаж)
STYLES = [
    ("wall_window_tall_large_01", "wall_door_recessed_large_01",
     ["wall_window_centered_large_02", "wall_window_centered_large_03"], "wall_window_centered_large_04"),
    ("wall_window_tall_large_03", "wall_door_centered_large_01",
     ["wall_window_centered_large_03"], "wall_window_centered_large_04"),
    ("wall_window_tall_large_05", "wall_door_recessed_large_01",
     ["wall_window_centered_medium_01", "wall_window_centered_medium_02"], "wall_window_centered_medium_03"),
    ("wall_window_tall_small_01", "wall_door_recessed_small_01",
     ["wall_window_tall_small_02", "wall_window_tall_small_03"], "wall_window_centered_small_01"),
]
CORNICES = ["cornice01", "cornice02"]
GARAGES = ["wall_door_garage_door_01", "wall_door_garage_door_02"]

SODIUM = (1.0, 0.6, 0.3)
COOL = (0.78, 0.88, 1.0)

STREET_HALF = 4.5        # мостовая 9 м
FRONT = 7.0              # линия фасадов: тротуары по 2.5 м
ROW1_D = 6               # глубина корпусов первого ряда, модулей (18 м)
YARD = 20.0              # ширина двора
X0, X1 = -150.0, 150.0   # длина проезда


def rot2(x, y, deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    return x * c - y * s, x * s + y * c


class Layout:
    def __init__(self):
        self.pieces = {}      # "kit/piece" -> [x, y, z, r, ...]
        self.props = {}       # asset id -> [x, y, z, r, ...]
        self.boxes = []       # {"mat", "min", "max"}
        self.lights = []      # [x, y, z, r, g, b, energy, range, shadow]
        self.cables = []      # [x0, y0, z0, x1, y1, z1, провис]
        self.chimneys = []    # [x, y, r_низ, r_верх, высота]
        self.camera = []

    def piece(self, kit, name, x, y, z, r):
        if kit in PIECES and name not in PIECES[kit]:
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

    def cable(self, a, b, sag):
        self.cables.append([round(v, 3) for v in (*a, *b)] + [sag])

    def to_json(self):
        return {"version": 2, "kits": KITS, "pieces": self.pieces, "props": self.props, "boxes": self.boxes,
                "lights": self.lights, "cables": self.cables, "chimneys": self.chimneys, "camera": self.camera}


class Frame:
    """Локальная система здания: точка (0, 0) и поворот. Переводит координаты фасада в мировые."""

    def __init__(self, ox, oy, rot):
        self.ox, self.oy, self.rot = ox, oy, rot

    def at(self, x, y):
        wx, wy = rot2(x, y, self.rot)
        return self.ox + wx, self.oy + wy

    def on_wall(self, px, py, r, dx, dy):
        """Точка на стене: (px, py, r) — начало детали фасада и её поворот, (dx, dy) — смещение в системе детали."""
        ex, ey = rot2(dx, dy, r)
        return self.at(px + ex, py + ey)


def building(L, ox, oy, rot, w, d, floors, rng, garages=True):
    """Заводской корпус w × d модулей. Возвращает словарь мест для навесных предметов:
    blank — глухие модули, doors — двери и ворота первого этажа на главном фасаде, piers — пилястры главного фасада,
    front — модули главного фасада с окнами. Место — (x, y, z, поворот) на плоскости стены в центре модуля."""
    kit = "factory"
    ground, door, uppers, top = rng.choice(STYLES)
    cornice = rng.choice(CORNICES)
    W, D = w * MOD, d * MOD
    F = Frame(ox, oy, rot)
    spots = {"blank": [], "doors": [], "piers": [], "front": []}

    def put(name, x, y, z, r):
        wx, wy = F.at(x, y)
        return L.piece(kit, name, wx, wy, z, r + rot)

    def spot(kind, x, y, z, r, cx=-1.5):
        wx, wy = F.on_wall(x, y, r, cx, 0.0)
        spots[kind].append((wx, wy, z, r + rot))

    sides = [(0, lambda k: (MOD * k, 0.0), w), (90, lambda k: (W, MOD * k), d),
             (180, lambda k: (MOD * (k - 1), D), w), (-90, lambda k: (0.0, MOD * (k - 1)), d)]
    joints = [(0, lambda k: (MOD * k, 0.0), w), (90, lambda k: (W, MOD * k), d),
              (180, lambda k: (MOD * k, D), w), (-90, lambda k: (0.0, MOD * k), d)]
    corners = [((0.0, 0.0), 0), ((W, 0.0), 90), ((W, D), 180), ((0.0, D), -90)]

    def corner_origin(v, r):
        a = math.radians(r)
        return v[0] + 3.0 * math.cos(a), v[1] + 3.0 * math.sin(a)

    # План первого этажа главного фасада: ворота 6 м занимают два модуля, между ними нет пилястры
    plan = {}
    skip_joint = set()
    k = 2
    while k < w:
        roll = rng.random()
        if garages and roll < 0.22 and k + 1 < w:
            plan[k + 1] = ("garage", rng.choice(GARAGES))
            plan[k] = ("covered", None)
            skip_joint.add(k)
            k += 2
            continue
        plan[k] = ("door", door) if roll < 0.38 else ("window", ground)
        k += 1

    for f in range(floors):
        z = f * FLOOR
        for si, (r, pos, n) in enumerate(sides):
            for k in range(2, n):
                x, y = pos(k)
                if f == 0 and si == 0:
                    kind, wall = plan[k]
                    if kind == "covered":
                        continue
                    if kind == "garage":
                        put(wall, x, y, z, r)
                        put(wall[5:], x, y, z, r)
                        put("dado_" + wall[10:], x, y, z, r)
                        spots["doors"].append((*F.on_wall(x, y, r, -3.0, 0.0), z, r + rot))
                        continue
                    if kind == "door":
                        spot("doors", x, y, z, r)
                elif f == 0:
                    wall = ground if rng.random() < 0.6 else "wall_standard_standard_01"
                elif f == floors - 1:
                    wall = top
                else:
                    wall = uppers[(f - 1) % len(uppers)]
                if si > 0 and f > 0 and rng.random() < 0.3:
                    wall = "wall_standard_standard_01"       # глухие простенки на боковых и дворовых фасадах
                if not put(wall, x, y, z, r):
                    wall = "wall_standard_standard_01"
                    put(wall, x, y, z, r)
                if wall == "wall_standard_standard_01":
                    spot("blank", x, y, z, r)
                else:
                    put(wall[5:], x, y, z, r)
                    if si == 0:
                        spot("front", x, y, z, r)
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
        for si, (r, pos, n) in enumerate(joints):
            for k in range(1, n):
                if f == 0 and si == 0 and k in skip_joint:
                    continue
                x, y = pos(k)
                put("wall_pier_standard_01", x, y, z, r)
                if f == 0:
                    put("dado_pier_pedestal_01", x, y, z, r)
                    if si == 0:
                        wx, wy = F.at(x, y)
                        spots["piers"].append((wx, wy, 0.0, r + rot))
    for course, zc in ((cornice, FLOOR), ("crown", floors * FLOOR)):
        for si, (r, pos, n) in enumerate(sides):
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
    # Крыша и тёмный объём внутри: сквозь окна видна темнота цеха, а не небо
    c = [F.at(px, py) for px, py in ((0, 0), (W, D))]
    top_z = floors * FLOOR
    L.box("roof", c[0][0], c[0][1], top_z - 0.3, c[1][0], c[1][1], top_z + 0.05)
    ci = [F.at(px, py) for px, py in ((0.9, 0.9), (W - 0.9, D - 0.9))]
    L.box("interior", ci[0][0], ci[0][1], 0.0, ci[1][0], ci[1][1], top_z - 0.3)
    # На крыше стоят только электрощиты; кондиционеры висят на стенах
    for _ in range(rng.randint(0, 2)):
        px, py = F.at(rng.uniform(3, W - 3), rng.uniform(3, D - 3))
        L.prop("utility_box_01", px, py, top_z + 0.05, rot + rng.choice((0, 90, 180, 270)))
    spots["top"] = top_z
    return spots


def decorate(L, s, rng, street_lamps=True):
    """Навесные предметы: фонари над дверями, кондиционеры на глухих стенах, водостоки по пилястрам,
    уличные фонари-кронштейны на главном фасаде."""
    for (x, y, z, r) in s["doors"]:
        if rng.random() < 0.75:
            ox, oy = rot2(0.0, -0.02, r)
            L.prop("industrial_wall_lamp", x + ox, y + oy, 3.35, r)
            lx, ly = rot2(0.0, -0.5, r)
            L.light(x + lx, y + ly, 3.1, COOL, 1.6, 9.0, False)
        if rng.random() < 0.5:
            cx, cy = rot2(rng.choice((-2.2, 2.2)), -0.7, r)
            yard_clutter(L, rng, x + cx, y + cy, 0.6)
    for (x, y, z, r) in s["blank"]:
        roll = rng.random()
        if roll < 0.22:
            ox, oy = rot2(rng.uniform(-0.6, 0.6), -0.23, r)
            L.prop("exterior_aircon_unit", x + ox, y + oy, z + rng.uniform(0.9, 1.6), r)
        elif roll < 0.3 and z < 1.0:
            ox, oy = rot2(0.0, -0.06, r)
            L.prop("power_box_01", x + ox, y + oy, 1.5, r)
    for (x, y, z, r) in s["piers"]:
        if rng.random() < 0.14:
            downpipe(L, x, y, r, s["top"])
    if street_lamps:
        for i, (x, y, z, r) in enumerate(s["front"]):
            if z == 0.0 and i % 4 == 1:
                ox, oy = rot2(0.0, -0.02, r)
                L.prop("street_lamp_02", x + ox, y + oy, 5.2, r)
                lx, ly = rot2(0.0, -0.75, r)
                L.light(x + lx, y + ly, 5.4, SODIUM, 5.0, 16.0, True)


def downpipe(L, x, y, r, top):
    """Водосточная труба по пилястре: секции по 1 м, воронка под карнизом, отвод внизу."""
    ox, oy = rot2(0.0, -0.32, r)
    px, py = x + ox, y + oy
    z = 0.25
    while z < top - 1.2:
        L.piece("gutter", "modular_metal_gutter_section", px, py, z, r)
        z += 1.0
    L.piece("gutter", "modular_metal_gutter_funnel", px, py, top - 0.6, r)
    L.piece("gutter", "modular_metal_gutter_bend", px, py, 0.3, r)


def yard_clutter(L, rng, cx, cy, rad):
    items = ["wooden_crate_01", "plastic_crate_01", "barrel_03", "Barrel_01", "trashbag", "cardboard_box_01",
             "old_tyre", "propane_tank", "metal_jerrycan", "industrial_pastic_container"]
    for _ in range(rng.randint(2, 5)):
        a = rng.choice(items)
        z = 0.12 + (0.3 if a == "old_tyre" else 0.0)
        L.prop(a, cx + rng.uniform(-rad, rad), cy + rng.uniform(-rad, rad), z, rng.uniform(0, 360))


def fence(L, x0, y0, angle, length, gate_at=None):
    """Сетчатый забор от точки (x0, y0) в направлении angle: стойки через 1.95 м, полотна между ними."""
    n = max(1, int(length / 1.95))
    for i in range(n + 1):
        px, py = rot2(1.95 * i, 0.0, angle)
        name = "modular_chainlink_fence_end_01" if i in (0, n) else "modular_chainlink_fence_post"
        L.piece("fence", name, x0 + px, y0 + py, 0.0, angle)
        if i < n:
            qx, qy = rot2(1.95 * (i + 1), 0.0, angle)
            if gate_at is not None and i == gate_at:
                L.piece("fence", "modular_chainlink_fence_door_frame", x0 + px, y0 + py, 0.0, angle)
            else:
                L.piece("fence", "modular_chainlink_fence_double", x0 + qx, y0 + qy, 0.0, angle)


def pole(L, x, y):
    """Деревянная опора 7 м с траверсой поперёк проезда. Возвращает точки крепления проводов."""
    L.piece("poles", "pole_large", x, y, 0.0, 0)
    L.piece("poles", "connection_large_01", x, y, 6.75, 90)
    L.piece("poles", "cap", x, y, 7.0, 0)
    return [(x, y - 0.5, 6.92), (x, y + 0.5, 6.92)]


def row(L, rng, x_from, x_to, y_front, side, d_range, fl_range, gaps=(), garages=True, lamps=True):
    """Сплошной ряд корпусов от x_from до x_to с фасадом по линии y_front. side = +1: фасад смотрит в −Y,
    side = −1: в +Y. gaps — проходы (x_начало, x_конец)."""
    segs = []
    x = x_from
    for g0, g1 in sorted(gaps):
        segs.append((x, g0))
        x = g1
    segs.append((x, x_to))
    prev = None
    for s0, s1 in segs:
        x = s0
        while s1 - x >= 4 * MOD - 0.01:
            left = int((s1 - x + 0.01) // MOD)
            w = rng.randint(6, 14)
            if left - w < 5:
                w = left
            d = rng.randint(*d_range)
            floors = rng.randint(*fl_range)
            if prev is not None and floors == prev:
                floors = floors + 1 if floors < fl_range[1] else floors - 1
            prev = floors
            if side > 0:
                sp = building(L, x, y_front, 0, w, d, floors, rng, garages)
            else:
                sp = building(L, x + w * MOD, y_front, 180, w, d, floors, rng, garages)
            decorate(L, sp, rng, street_lamps=lamps)
            x += w * MOD


def city(seed=11):
    rng = random.Random(seed)
    L = Layout()
    # Земля: мокрая брусчатка проезда, бетонные тротуары, гравий и бетон во дворах
    L.box("ground", X0 - 120, -170, -0.3, X1 + 120, 170, -0.02)
    L.box("cobble", X0 - 30, -STREET_HALF, -0.1, X1 + 30, STREET_HALF, 0.0)
    for sgn in (1, -1):
        L.box("sidewalk", X0 - 30, sgn * (STREET_HALF + 0.25), 0.0, X1, sgn * FRONT, 0.12)
        L.box("curb", X0 - 30, sgn * STREET_HALF, 0.0, X1, sgn * (STREET_HALF + 0.25), 0.15)

    y_back1 = FRONT + ROW1_D * MOD             # тыл первого ряда
    y_row2 = y_back1 + YARD                    # фасад второго ряда, смотрит во двор
    north_gaps = [(-63.0, -57.0), (37.0, 43.0)]
    south_gaps = [(-23.0, -17.0), (87.0, 93.0)]

    # Первый ряд — главный проезд
    row(L, rng, X0, X1, FRONT, +1, (ROW1_D, ROW1_D), (3, 5), north_gaps)
    row(L, rng, X0, X1, -FRONT, -1, (ROW1_D, ROW1_D), (3, 5), south_gaps)
    # Второй ряд — фасадами во двор и выше; третий — силуэт на горизонте
    row(L, rng, X0, X1, y_row2, +1, (6, 8), (4, 6), lamps=False)
    row(L, rng, X0, X1, -y_row2, -1, (6, 8), (4, 6), lamps=False)
    y_row3 = y_row2 + 8 * MOD + 14
    row(L, rng, X0 - 30, X1 + 30, y_row3, +1, (6, 8), (5, 7), garages=False, lamps=False)
    row(L, rng, X0 - 30, X1 + 30, -y_row3, -1, (6, 8), (5, 7), garages=False, lamps=False)

    # Проезды во двор: гравий; на южной стороне ворота с сеткой
    for g0, g1 in north_gaps:
        L.box("yard", g0, FRONT, -0.05, g1, y_back1, 0.0)
    for g0, g1 in south_gaps:
        L.box("yard", g0, -y_back1, -0.05, g1, -FRONT, 0.0)
        fence(L, g0 + 0.1, -FRONT - 0.5, 0, (g1 - g0) - 0.2, gate_at=1)
    # Дворы: гравий, мусор, машины под чехлом, стеллажи, прожекторы
    for sgn in (1, -1):
        y0, y1 = sgn * y_back1, sgn * y_row2
        L.box("yard", X0, min(y0, y1), -0.05, X1, max(y0, y1), 0.0)
        x = X0 + 10
        while x < X1 - 10:
            ym = (y0 + y1) / 2 + rng.uniform(-5, 5)
            roll = rng.random()
            if roll < 0.35:
                yard_clutter(L, rng, x, ym, 2.2)
            elif roll < 0.55:
                L.prop("covered_car", x, ym, 0.0, rng.choice((0, 180)) + rng.uniform(-8, 8))
            elif roll < 0.65:
                L.prop("worn_metal_rack", x, ym, 0.0, rng.uniform(0, 360))
            elif roll < 0.72:
                L.prop("portable_generator", x, ym, 0.0, rng.uniform(0, 360))
            elif roll < 0.8:
                for j in range(rng.randint(3, 6)):
                    L.prop("concrete_road_barrier", x + j * 1.6, ym, 0.0, 0)
            x += rng.uniform(9, 16)
        for fx in (-100, -20, 60, 120):
            L.prop("flood_lights", fx, sgn * (y_back1 + 1.5), 0.0, 0 if sgn > 0 else 180)
            L.light(fx, sgn * (y_back1 + 3.0), 2.2, COOL, 6.0, 22.0, True)
        fence(L, -40, sgn * (y_back1 + YARD * 0.85), 0, 30, gate_at=5)

    # Поперечные корпуса замыкают проезд; за восточным — труба котельной, ещё одна во дворе
    w_end = 16
    decorate(L, building(L, X1, w_end * MOD / 2, -90, w_end, 7, 5, rng), rng)
    decorate(L, building(L, X0, -w_end * MOD / 2, 90, w_end, 7, 4, rng), rng)
    # торцы дворов тоже закрыты корпусами, чтобы в конце двора не было пустоты
    for sgn in (1, -1):
        y_a, y_b = sgn * y_back1, sgn * y_row2
        lo = min(y_a, y_b)
        decorate(L, building(L, X1, lo + 7 * MOD, -90, 7, 6, 4, rng, garages=False), rng, street_lamps=False)
        decorate(L, building(L, X0, lo, 90, 7, 6, 4, rng, garages=False), rng, street_lamps=False)
    L.chimneys.append([X1 + 32, 6.0, 2.6, 1.5, 58.0])
    L.chimneys.append([-70.0, y_row2 + 12, 2.0, 1.2, 44.0])

    # Опоры вдоль южного тротуара; провода вдоль проезда и через него к стенам северных корпусов
    tops = []
    for x in range(int(X0) + 8, int(X1) - 4, 24):
        tops.append(pole(L, float(x), -FRONT + 1.0))
    for a, b in zip(tops, tops[1:]):
        L.cable(a[0], b[0], 0.55)
        L.cable(a[1], b[1], 0.55)
    for i, t in enumerate(tops):
        if i % 2 == 1:
            x, y, z = t[1]
            L.cable(t[1], (x + rng.uniform(-6, 6), FRONT - 0.05, rng.uniform(7.5, 10.0)), 0.8)
    for _ in range(10):
        L.prop("water_manhole_cover", rng.uniform(X0, X1), rng.uniform(-2.5, 2.5), 0.01, 0)

    # Маршрут камеры: проезд, поворот во двор, двор, обратно на улицу, к котельной и вверх вдоль трубы
    pts = [(-138, 0.5, 1.7, -110, 0.0, 2.0), (-110, -1.2, 1.8, -80, 0.5, 2.2), (-80, 1.0, 2.0, -62, 6.0, 2.4),
           (-64, 3.5, 2.2, -60, 20.0, 2.8), (-60, 14.0, 2.6, -55, 34.0, 3.2), (-52, 33.0, 3.2, -20, 36.0, 3.5),
           (-10, 36.0, 3.8, 30, 34.0, 4.0), (30, 34.0, 4.2, 40, 15.0, 3.5), (40, 18.0, 3.4, 44, 0.0, 3.0),
           (46, 2.0, 2.6, 90, 0.0, 3.0), (90, -0.5, 2.4, 130, 0.0, 5.0), (122, 0.0, 3.5, 182, 6.0, 30.0),
           (138, -1.0, 8.0, 182, 6.0, 52.0)]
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
    print(f"{out}: {n} деталей, {len(data['pieces'])} видов; {p} предметов; {len(data['lights'])} источников света;"
          f" {len(data['cables'])} проводов; {os.path.getsize(out) // 1024} КБ")
