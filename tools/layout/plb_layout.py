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
        self.windows = []     # освещённые окна: [x, y, z, поворот, тон 0 — тёплый, 1 — холодный, яркость]
        self.decals = []      # [вид, x, y, z, поворот, ширина, высота, глубина, на стене 1/0]
        self.camera = []
        self.footprints = []  # корпуса: [x0, y0, x1, y1, высота]

    def covered(self, x, y, z, r, depth=0.6):
        """Точка на стене закрыта соседним корпусом: в шаге наружу от стены стоит другой корпус выше неё."""
        ox, oy = rot2(0.0, -depth, r)
        qx, qy = x + ox, y + oy
        for x0, y0, x1, y1, h in self.footprints:
            if x0 < qx < x1 and y0 < qy < y1 and z < h + 0.3:
                return True
        return False

    def cull_hidden(self):
        """Навесные предметы и окна на общих стенах соседних корпусов: убрать, иначе они торчат из соседа
        или висят над его крышей."""
        dropped = []
        for asset in ("exterior_aircon_unit", "power_box_01", "utility_box_02", "security_camera_02",
                      "industrial_wall_lamp", "industrial_caged_sconce", "street_lamp_02"):
            a = self.props.get(asset, [])
            keep = []
            for i in range(0, len(a), 4):
                if not self.covered(a[i], a[i + 1], a[i + 2] + 0.3, a[i + 3]):
                    keep.extend(a[i:i + 4])
                else:
                    dropped.append((a[i], a[i + 1], a[i + 2]))
            self.props[asset] = keep
        # свет убранных фонарей
        self.lights = [l for l in self.lights
                       if not any(math.hypot(l[0] - x, l[1] - y) < 1.2 and -0.6 < l[2] - z < 1.5 for x, y, z in dropped)]
        self.windows = [w for w in self.windows if not self.covered(w[0], w[1], w[2] + 1.5, w[3])]
        self.decals = [d for d in self.decals if not d[8] or not self.covered(d[1], d[2], d[3], d[4])]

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
        return {"version": 3, "kits": KITS, "pieces": self.pieces, "props": self.props, "boxes": self.boxes,
                "lights": self.lights, "cables": self.cables, "chimneys": self.chimneys, "windows": self.windows,
                "decals": self.decals, "camera": self.camera}

    def decal(self, kind, x, y, z, r, w, h, depth, wall):
        self.decals.append([kind, round(x, 2), round(y, 2), round(z, 2), round(r, 1) % 360,
                            round(w, 2), round(h, 2), round(depth, 2), 1 if wall else 0])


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
    spots = {"blank": [], "doors": [], "piers": [], "front": [], "win": [], "modules": [], "back": []}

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
                    if not wall.startswith("wall_door"):
                        spot("win", x, y, z, r)
                if f == floors - 1:
                    spot("modules", x, y, z, r)
                if f == 0 and si == 2:
                    spot("back", x, y, z, r)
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
    c = [F.at(px, py) for px, py in ((0.3, 0.3), (W - 0.3, D - 0.3))]   # плита внутри парапета
    top_z = floors * FLOOR
    L.box("roof", c[0][0], c[0][1], top_z - 0.3, c[1][0], c[1][1], top_z + 0.05)
    fp = [F.at(px, py) for px, py in ((0.0, 0.0), (W, D))]
    L.footprints.append([min(fp[0][0], fp[1][0]) + 0.05, min(fp[0][1], fp[1][1]) + 0.05,
                         max(fp[0][0], fp[1][0]) - 0.05, max(fp[0][1], fp[1][1]) - 0.05, top_z])
    ci = [F.at(px, py) for px, py in ((0.9, 0.9), (W - 0.9, D - 0.9))]
    L.box("interior", ci[0][0], ci[0][1], 0.0, ci[1][0], ci[1][1], top_z - 0.3)
    # На крыше стоят только электрощиты; кондиционеры висят на стенах
    for _ in range(rng.randint(0, 2)):
        px, py = F.at(rng.uniform(3, W - 3), rng.uniform(3, D - 3))
        L.prop("utility_box_01", px, py, top_z + 0.05, rot + rng.choice((0, 90, 180, 270)))
    spots["top"] = top_z
    spots["floors"] = floors
    return spots


def decorate(L, s, rng, street_lamps=True, lit=0.22, gz=0.0):
    """Навесные предметы и следы времени на фасаде: фонари над дверями, кондиционеры на глухих стенах,
    водостоки по пилястрам, кронштейновые фонари, камеры; свет в части окон; копоть, сырость и потёки."""
    # Плоскость стены — y = 0 детали; плафон бра и лампа крепятся к ней задней стенкой.
    # Между фонарями над соседними дверями не меньше 5 м, иначе они висят парами.
    lamps_at = []
    for (x, y, z, r) in s["doors"]:
        if rng.random() < 0.8 and all(math.hypot(x - a, y - b) > 5.0 for a, b in lamps_at):
            lamps_at.append((x, y))
            # карниз над первым этажом занимает 3.0…3.15 м: светильник целиком выше него, на сплошной кладке
            # под окнами второго этажа (проёмы начинаются с 3.59 м)
            lamp, oy_, lz = (("industrial_wall_lamp", -0.02, 3.4) if rng.random() < 0.6
                             else ("industrial_caged_sconce", -0.01, 3.27))
            ox, oy = rot2(0.0, oy_, r)
            L.prop(lamp, x + ox, y + oy, lz, r)
            lx, ly = rot2(0.0, -0.5, r)
            L.light(x + lx, y + ly, lz - 0.25, COOL if lamp == "industrial_wall_lamp" else (1.0, 0.78, 0.5),
                    1.8, 9.0, True)
            L.decal("rust", *rot2_add(x, y, 0.0, 0.0, r), lz - 1.0, r, 0.5, 1.6, 0.4, True)
        roll = rng.random()
        if roll < 0.45:
            cx, cy = rot2(rng.choice((-2.2, 2.2)), -0.7, r)
            yard_clutter(L, rng, x + cx, y + cy, 0.6, gz)
        elif roll < 0.6:
            cx, cy = rot2(rng.choice((-1.9, 1.9)), -0.45, r)
            L.prop(rng.choice(("hand_truck", "industrial_storage_cart", "wooden_ladder")), x + cx, y + cy, gz,
                   r + rng.uniform(-15, 15))
        L.decal("mud", *rot2_add(x, y, 0.0, -1.2, r), gz, r + rng.uniform(0, 360), 2.4, 2.4, 0.6, False)
    aircons = []
    for (x, y, z, r) in s["blank"]:
        roll = rng.random()
        if roll < 0.22 and all(math.dist((x, y, z), a) > 7.0 for a in aircons):
            aircons.append((x, y, z))
            ox, oy = rot2(rng.uniform(-0.6, 0.6), -0.23, r)
            az = z + rng.uniform(0.9, 1.6)
            L.prop("exterior_aircon_unit", x + ox, y + oy, az, r)
            L.decal("rust", x + ox, y + oy, az - 1.1, r, 0.7, 1.6, 0.5, True)
        elif roll < 0.3 and z < 1.0:
            ox, oy = rot2(0.0, -0.06, r)
            if roll < 0.26:
                L.prop("power_box_01", x + ox, y + oy, 1.5, r)
            else:
                L.prop("utility_box_02", *rot2_add(x, y, 0.0, -0.24, r), gz, r)
    # Пилястры — единственная сплошная кладка по всей высоте фасада: уличные фонари, водостоки и камеры
    # вешаем на них, а не на модули с окнами (там кронштейн висел бы перед стеклом).
    # Лицевая грань пилястры выступает на 8 см.
    used = s.setdefault("used_piers", set())
    piers = s["piers"]
    if street_lamps:
        for i in range(2, len(piers) - 1, 4):
            x, y, z, r = piers[i]
            used.add(i)
            ox, oy = rot2(0.0, -0.09, r)
            L.prop("street_lamp_02", x + ox, y + oy, 5.2, r)
            lx, ly = rot2(0.0, -0.75, r)
            L.light(x + lx, y + ly, 5.4, SODIUM, 5.0, 16.0, True)
    for i, (x, y, z, r) in enumerate(piers):
        if i in used:
            continue
        if rng.random() < 0.14:
            used.add(i)
            downpipe(L, x, y, r, s["top"])
            L.decal("streak", x, y, s["top"] * 0.5, r, 0.9, s["top"], 0.6, True)
        elif rng.random() < 0.08:
            used.add(i)
            ox, oy = rot2(0.0, -0.1, r)
            L.prop("security_camera_02", x + ox, y + oy, 4.6, r + rng.choice((-30, 30)))
    # Дворовый фасад: лампы над чёрными ходами, чтобы двор не проваливался в темноту
    for i, (x, y, z, r) in enumerate(s["back"]):
        if i % 3 == 1:
            lamp = "industrial_wall_lamp" if rng.random() < 0.5 else "industrial_caged_sconce"
            ox, oy = rot2(0.0, -0.02 if lamp == "industrial_wall_lamp" else -0.01, r)
            L.prop(lamp, x + ox, y + oy, 3.4 if lamp == "industrial_wall_lamp" else 3.27, r)
            lx, ly = rot2(0.0, -0.6, r)
            L.light(x + lx, y + ly, 3.0, (1.0, 0.8, 0.55) if i % 2 else COOL, 2.4, 12.0, True)
    # Свет в окнах: тёплые конторы и холодные цеха, часть окон тёмная
    for (x, y, z, r) in s["win"]:
        if rng.random() < lit:
            L.windows.append([round(x, 2), round(y, 2), round(z, 2), int(r) % 360,
                              0 if rng.random() < 0.55 else 1, round(rng.uniform(0.5, 1.0), 2)])
        elif rng.random() < 0.12:
            L.decal("streak", x, y, z - 0.2, r, 1.2, 2.2, 0.5, True)
    # Копоть под карнизом и сырость у цоколя
    top = s["top"]
    for (x, y, z, r) in s["modules"]:
        if rng.random() < 0.45:
            L.decal("soot", x, y, top - 1.0, r, 3.4, 2.2, 0.6, True)
        if rng.random() < 0.55:
            L.decal("damp", x, y, 0.75, r, 3.4, 1.6, 0.6, True)


def rot2_add(x, y, dx, dy, r):
    ox, oy = rot2(dx, dy, r)
    return x + ox, y + oy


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


def yard_clutter(L, rng, cx, cy, rad, gz=0.0):
    items = ["wooden_crate_01", "wooden_crate_02", "plastic_crate_01", "plastic_crate_02", "plastic_crate_03",
             "barrel_03", "Barrel_01", "Barrel_02", "trashbag", "cardboard_box_01", "old_tyre", "propane_tank",
             "metal_jerrycan", "metal_jerrycan_green", "plastic_jerrycan", "industrial_pastic_container",
             "compost_bag_02", "can_rusted", "rusted_wheel_rim_01", "rusted_wheel_rim_02", "wooden_military_crate"]
    for _ in range(rng.randint(2, 5)):
        a = rng.choice(items)
        z = gz + {"old_tyre": 0.3, "rusted_wheel_rim_01": 0.2, "rusted_wheel_rim_02": 0.17}.get(a, 0.0)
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


def row(L, rng, x_from, x_to, y_front, side, d_range, fl_range, gaps=(), garages=True, lamps=True, gz=0.0, lit=0.22):
    """Сплошной ряд корпусов от x_from до x_to с фасадом по линии y_front. side = +1: фасад смотрит в −Y,
    side = −1: в +Y. gaps — проходы (x_начало, x_конец)."""
    segs = []
    x = x_from
    for g0, g1 in sorted(gaps):
        segs.append((x, g0))
        x = g1
    segs.append((x, x_to))
    prev = None
    all_spots = []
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
            decorate(L, sp, rng, street_lamps=lamps, lit=lit, gz=gz)
            all_spots.append(sp)
            x += w * MOD
    return all_spots


def environment(L, rng, y_back1, y_row2, north_gaps, south_gaps):
    """Окружение: рельсы заводской ветки, деревья и бурьян во дворах, сорняки у стен, урны и гидранты,
    грязь, масляные пятна, листва и мусор на земле."""
    # Рельсы колеи 1520 мм вровень с мостовой посередине проезда
    for yr in (-0.76, 0.76):
        L.box("rail", X0 - 30, yr - 0.036, -0.03, X1 + 2, yr + 0.036, 0.012)
        L.box("groove", X0 - 30, yr + (0.036 if yr < 0 else -0.076), -0.04, X1 + 2,
              yr + (0.076 if yr < 0 else -0.036), -0.005)
    # Тротуары: урны, гидранты, сорняки в щелях у стен
    for sgn in (1, -1):
        x = X0 + 12
        last_hydrant = -1e9
        while x < X1 - 6:
            roll = rng.random()
            if 0.18 <= roll < 0.26 and x - last_hydrant < 45.0:
                roll = 0.3                    # гидранты не чаще чем через 45 м
            if roll < 0.18:
                L.prop("metal_trash_can", x, sgn * (FRONT - 0.45), 0.12, 0 if sgn > 0 else 180)
            elif roll < 0.26:
                L.prop("fire_hydrant", x, sgn * (STREET_HALF + 0.55), 0.12, 180 if sgn > 0 else 0)
                last_hydrant = x
            elif roll < 0.4:
                L.prop(rng.choice(("weed_plant_02", "nettle_plant", "grass_medium_02", "shrub_04")),
                       x, sgn * (FRONT - 0.18), 0.12, 0 if sgn > 0 else 180)
            x += rng.uniform(6, 13)
        # листва и бумажный мусор у бордюра, лужи сами по маске материала
        x = X0
        while x < X1:
            L.decal("leaves", x, sgn * (STREET_HALF + rng.uniform(-0.6, 0.4)), 0.0, rng.uniform(0, 360),
                    rng.uniform(1.0, 2.2), rng.uniform(0.8, 1.6), 0.5, False)
            x += rng.uniform(3, 8)
    # Масляные пятна и грязь на мостовой
    for _ in range(70):
        L.decal("oil", rng.uniform(X0, X1), rng.uniform(-3.8, 3.8), 0.0, rng.uniform(0, 360),
                rng.uniform(0.6, 1.8), rng.uniform(0.5, 1.4), 0.5, False)
    for _ in range(40):
        L.decal("mud", rng.uniform(X0, X1), rng.uniform(-4.2, 4.2), 0.0, rng.uniform(0, 360),
                rng.uniform(1.5, 3.5), rng.uniform(1.0, 2.5), 0.5, False)
    for _ in range(50):
        L.decal("litter", rng.uniform(X0, X1), rng.uniform(-6.5, 6.5), 0.1, rng.uniform(0, 360), 1.2, 1.2, 0.5, False)
    # Дворы: деревья, кусты, бурьян вдоль стен, грязь
    for sgn in (1, -1):
        lo, hi = sorted((sgn * y_back1, sgn * y_row2))
        for _ in range(9):
            L.prop("tree_small_02", rng.uniform(X0 + 8, X1 - 8), rng.uniform(lo + 3, hi - 3), 0.0, rng.uniform(0, 360))
        for _ in range(4):
            L.prop("shrub_02", rng.uniform(X0 + 8, X1 - 8), rng.choice((lo + 1.6, hi - 1.6)), 0.0, rng.choice((0, 180)))
        for _ in range(3):
            L.prop("dead_tree_trunk", rng.uniform(X0 + 8, X1 - 8), rng.uniform(lo + 4, hi - 4), 0.0, rng.uniform(0, 360))
        for y_wall, face in ((lo + 0.35, 0), (hi - 0.35, 180)):
            x = X0 + 4
            while x < X1 - 6:
                if rng.random() < 0.55:
                    L.prop(rng.choice(("grass_medium_01", "grass_medium_02", "nettle_plant", "weed_plant_02",
                                       "shrub_01", "shrub_03", "dandelion_01")), x, y_wall, 0.0, face)
                x += rng.uniform(4, 9)
        for _ in range(70):
            L.decal("mud", rng.uniform(X0, X1), rng.uniform(lo, hi), 0.0, rng.uniform(0, 360),
                    rng.uniform(2, 5), rng.uniform(1.5, 4), 0.6, False)
        for _ in range(60):
            L.decal("leaves", rng.uniform(X0, X1), rng.uniform(lo, hi), 0.0, rng.uniform(0, 360),
                    rng.uniform(1.5, 3), rng.uniform(1.2, 2.5), 0.5, False)
        for _ in range(4):
            L.prop("ladder_sectioned_01", rng.uniform(X0 + 8, X1 - 8), lo + 0.4, 0.0, 0)
        # бочки-печки, у которых грелись сторожа: огонь и дымок
        for sx in (rng.uniform(-110, -70), rng.uniform(-30, 10), rng.uniform(50, 110)):
            sy = (lo + hi) / 2 + rng.uniform(-4, 4)
            L.prop("barrel_stove", sx, sy, 0.0, rng.uniform(0, 360))
            L.light(sx, sy, 1.1, (1.0, 0.45, 0.15), 2.5, 7.0, True)
            L.prop("old_military_crate", sx + 1.4, sy + 0.6, 0.0, rng.uniform(0, 360))
    # ремонт тротуара: блоки и ограждение
    for j in range(5):
        L.prop("concrete_road_barrier_02", 66 + j * 1.6, STREET_HALF - 0.45, 0.0, 0)
    # проходы во двор: лампы на стенах арки, грязь и листья
    for g0, g1 in north_gaps:
        # стена прохода — торец корпуса слева; ряд набирается модулями по 3 м, поэтому торец может стоять
        # левее края прохода — берём его настоящее положение
        for ym in (FRONT + 5.0, FRONT + 13.0):
            walls = [f[2] + 0.05 for f in L.footprints if g0 - 3.5 < f[2] < g0 + 0.5 and f[1] < ym < f[3]]
            if not walls:
                continue
            wx = max(walls)
            L.prop("industrial_caged_sconce", wx + 0.01, ym, 3.27, 90)
            L.light(wx + 0.7, ym, 2.9, (1.0, 0.78, 0.5), 3.0, 11.0, True)
        for _ in range(5):
            L.decal("mud", rng.uniform(g0, g1), rng.uniform(FRONT, y_back1), 0.0, rng.uniform(0, 360), 2.5, 2.0, 0.6, False)


def far_city(L, rng):
    """Дальний город: простые объёмы цехов и жилых домов с огнями окон и трубы. В дымке они читаются силуэтами
    слоями, поэтому за кварталом не пустота, а продолжение промзоны."""
    def lot(x0, x1, y0, y1, hmin, hmax):
        x = x0
        while x < x1:
            w = rng.uniform(18, 60)
            d = rng.uniform(16, 40)
            y = rng.uniform(y0, y1 - d)
            h = rng.uniform(hmin, hmax)
            L.box("far", x, y, 0.0, x + w, y + d, h)
            x += w + rng.uniform(4, 25)
    for band in range(3):
        y0 = 135 + band * 110
        lot(-520, 620, y0, y0 + 90, 10 + band * 4, 30 + band * 8)
        lot(-520, 620, -y0 - 90, -y0, 10 + band * 4, 30 + band * 8)
    for band in range(3):
        x0 = 225 + band * 120
        x = x0
        y = -130.0
        while y < 130.0:
            d = rng.uniform(18, 50)
            L.box("far", x + rng.uniform(0, 30), y, 0.0, x + rng.uniform(40, 90), y + d, rng.uniform(12, 36 + band * 10))
            y += d + rng.uniform(5, 20)
        L.box("far", -x0 - rng.uniform(40, 90), -120, 0.0, -x0, 120, rng.uniform(14, 30))
    for (x, y, h) in ((330, 60, 70), (420, -90, 55), (520, 160, 80), (260, 210, 50), (-300, 230, 60), (600, 20, 90)):
        L.chimneys.append([x, y, 3.0, 1.8, h])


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
    north = row(L, rng, X0, X1, FRONT, +1, (ROW1_D, ROW1_D), (3, 5), north_gaps, gz=0.12)
    row(L, rng, X0, X1, -FRONT, -1, (ROW1_D, ROW1_D), (3, 5), south_gaps, gz=0.12)
    # Второй ряд — фасадами во двор и выше; третий — силуэт на горизонте
    row(L, rng, X0, X1, y_row2, +1, (6, 8), (4, 6), lamps=False)
    row(L, rng, X0, X1, -y_row2, -1, (6, 8), (4, 6), lamps=False)
    y_row3 = y_row2 + 8 * MOD + 14
    row(L, rng, X0 - 30, X1 + 30, y_row3, +1, (6, 8), (5, 7), garages=False, lamps=False, lit=0.3)
    row(L, rng, X0 - 30, X1 + 30, -y_row3, -1, (6, 8), (5, 7), garages=False, lamps=False, lit=0.3)

    # Проезды во двор: гравий; на южной стороне ворота с сеткой
    for g0, g1 in north_gaps:
        L.box("yard", g0, FRONT, -0.05, g1, y_back1, 0.0)
    for g0, g1 in south_gaps:
        L.box("yard", g0, -y_back1, -0.05, g1, -FRONT, 0.0)
        L.prop("large_iron_gate", g0 + 1.5, -FRONT - 0.3, 0.0, 0)
        L.prop("large_iron_gate", g0 + 4.5, -FRONT - 0.3, 0.0, 0)
    # Дворы: гравий, мусор, машины под чехлом, стеллажи, прожекторы
    for sgn in (1, -1):
        y0, y1 = sgn * y_back1, sgn * y_row2
        L.box("yard", X0, min(y0, y1), -0.05, X1, max(y0, y1), 0.0)
        x = X0 + 10
        while x < X1 - 10:
            ym = (y0 + y1) / 2 + rng.uniform(-5, 5)
            roll = rng.random()
            if roll < 0.3:
                yard_clutter(L, rng, x, ym, 2.2)
            elif roll < 0.35:
                L.prop("barrel_stove", x, ym, 0.0, rng.uniform(0, 360))
                L.light(x, ym, 1.1, (1.0, 0.45, 0.15), 2.5, 7.0, True)
                for j in range(3):
                    L.prop("wooden_crate_01", x + rng.uniform(-1.5, 1.5), ym + rng.uniform(1, 2), 0.0, rng.uniform(0, 360))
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
    # Ввод в корпус: провод через проезд к распределительной коробке на пилястре северного фасада
    free_piers = []
    for sp in north:
        for i, p in enumerate(sp["piers"]):
            if i not in sp.get("used_piers", set()) and sp["top"] >= 9.0:
                free_piers.append(p)
    for i, t in enumerate(tops):
        if i % 2 == 1 and free_piers:
            x, y, z = t[1]
            px, py, _, _ = min(free_piers, key=lambda p: abs(p[0] - x - 3.0))
            if abs(px - x) > 10.0:
                continue
            free_piers = [p for p in free_piers if abs(p[0] - px) > 0.5]
            # коробка 30 × 40 × 15 см на лицевой грани пилястры (выступ 8 см), провод входит сверху
            bz = 6.4
            L.box("jbox", px - 0.15, py - 0.23, bz - 0.2, px + 0.15, py - 0.08, bz + 0.2)
            L.box("jbox", px - 0.02, py - 0.17, bz + 0.2, px + 0.02, py - 0.13, bz + 0.32)
            L.cable(t[1], (px, py - 0.15, bz + 0.32), 0.8)
    for _ in range(10):
        L.prop("water_manhole_cover", rng.uniform(X0, X1), rng.uniform(-2.5, 2.5), 0.01, 0)

    environment(L, rng, y_back1, y_row2, north_gaps, south_gaps)
    L.cull_hidden()
    far_city(L, rng)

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
