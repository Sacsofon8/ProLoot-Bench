"""ProLoot Bench: превью города в Blender по раскладке из plb_layout.

Запуск внутри Blender: import plb_preview; plb_preview.build(layout_dict)
Нужны plb_kit (загрузка наборов) и наборы ассетов в ASSETS.
"""
import math
import bpy
import plb_kit

BOX_COLORS = {
    "asphalt": (0.05, 0.05, 0.055, 0.85), "sidewalk": (0.32, 0.31, 0.3, 0.8), "ground": (0.12, 0.11, 0.1, 0.9),
    "roof": (0.15, 0.15, 0.16, 0.7), "interior": (0.03, 0.03, 0.03, 0.9), "cobble": (0.09, 0.085, 0.08, 0.35),
    "curb": (0.35, 0.34, 0.33, 0.8), "yard": (0.16, 0.15, 0.13, 0.95),
}


def _mat(name, rgba):
    m = bpy.data.materials.get("plb_" + name)
    if m is None:
        m = bpy.data.materials.new("plb_" + name)
        m.use_nodes = True
        b = m.node_tree.nodes.get("Principled BSDF")
        b.inputs["Base Color"].default_value = rgba[:3] + (1.0,)
        b.inputs["Roughness"].default_value = rgba[3]
    return m


def _collection(name, parent):
    c = bpy.data.collections.get(name)
    if c is None:
        c = bpy.data.collections.new(name)
        parent.children.link(c)
    for o in list(c.objects):
        bpy.data.objects.remove(o)
    return c


def build(layout, scene):
    root = _collection("PLB_City", scene.collection)
    kits = {k: plb_kit.load_kit(v) for k, v in layout["kits"].items()}
    missing = []
    for key, arr in layout["pieces"].items():
        kit, name = key.split("/", 1)
        src = kits[kit].get(name)
        if src is None:
            missing.append(key)
            continue
        for i in range(0, len(arr), 4):
            o = bpy.data.objects.new(name, src.data)
            o.location = arr[i:i + 3]
            o.rotation_euler = (0, 0, math.radians(arr[i + 3]))
            root.objects.link(o)
    for asset, arr in layout["props"].items():
        col = bpy.data.collections.get("prop_" + asset)
        if col is None:
            missing.append(asset)
            continue
        for i in range(0, len(arr), 4):
            o = bpy.data.objects.new(asset, None)
            o.instance_type = "COLLECTION"
            o.instance_collection = col
            o.location = arr[i:i + 3]
            o.rotation_euler = (0, 0, math.radians(arr[i + 3]))
            root.objects.link(o)
    for b in layout["boxes"]:
        mn, mx = b["min"], b["max"]
        me = bpy.data.meshes.new("box")
        x0, y0, z0 = mn
        x1, y1, z1 = mx
        v = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
        f = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
        me.from_pydata(v, [], f)
        me.materials.append(_mat(b["mat"], BOX_COLORS.get(b["mat"], (0.2, 0.2, 0.2, 0.8))))
        o = bpy.data.objects.new("box_" + b["mat"], me)
        root.objects.link(o)
    for l in layout["lights"]:
        ld = bpy.data.lights.new("lamp", "POINT")
        ld.color = l[3:6]
        ld.energy = l[6] * 60.0
        ld.shadow_soft_size = 0.15
        o = bpy.data.objects.new("lamp", ld)
        o.location = l[0:3]
        root.objects.link(o)
    for c in layout.get("chimneys", []):
        x, y, r0, r1, h = c
        me = bpy.data.meshes.new("chimney")
        n = 24
        v = [(x + r0 * math.cos(2 * math.pi * i / n), y + r0 * math.sin(2 * math.pi * i / n), 0) for i in range(n)]
        v += [(x + r1 * math.cos(2 * math.pi * i / n), y + r1 * math.sin(2 * math.pi * i / n), h) for i in range(n)]
        f = [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
        me.from_pydata(v, [], f)
        me.materials.append(_mat("chimney", (0.35, 0.14, 0.09, 0.85)))
        o = bpy.data.objects.new("chimney", me)
        root.objects.link(o)
    for c in layout.get("cables", []):
        cu = bpy.data.curves.new("cable", "CURVE")
        cu.dimensions = "3D"
        cu.bevel_depth = 0.012
        sp = cu.splines.new("POLY")
        a, b, sag = c[0:3], c[3:6], c[6]
        sp.points.add(15)
        for i in range(16):
            t = i / 15
            p = [a[k] + (b[k] - a[k]) * t for k in range(3)]
            p[2] -= sag * 4 * t * (1 - t)
            sp.points[i].co = (*p, 1)
        o = bpy.data.objects.new("cable", cu)
        o.data.materials.append(_mat("cable", (0.02, 0.02, 0.02, 0.6)))
        root.objects.link(o)
    return {"objects": len(root.objects), "missing": missing[:20]}


def camera_at(scene, idx, layout, lens=24):
    p = layout["camera"][idx]
    cam = bpy.data.objects.get("PLB_Cam")
    if cam is None:
        cam = bpy.data.objects.new("PLB_Cam", bpy.data.cameras.new("PLB_Cam"))
        scene.collection.objects.link(cam)
    cam.location = p[0:3]
    cam.data.lens = lens
    dx, dy, dz = p[3] - p[0], p[4] - p[1], p[5] - p[2]
    cam.rotation_euler = (math.atan2(math.hypot(dx, dy), -dz), 0, math.atan2(dy, dx) - math.pi / 2)
    scene.camera = cam
    return cam
