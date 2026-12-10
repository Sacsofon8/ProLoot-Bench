"""Скачивает ассеты CC0 с Poly Haven по assets/manifest.json в assets/polyhaven/.

Запуск: python tools/fetch_assets.py [папка_назначения] [manifest.json]
Уже скачанные файлы пропускаются, поэтому повторный запуск дешёвый.
"""
import json
import os
import sys
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEST = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "assets", "polyhaven")
UA = {"User-Agent": "ProLootBench/1.0 (+https://pro-loot.store)"}


def api(path):
    with urllib.request.urlopen(urllib.request.Request("https://api.polyhaven.com/" + path, headers=UA), timeout=60) as r:
        return json.loads(r.read().decode())


def download(url, path):
    if os.path.exists(path) and os.path.getsize(path) > 0:
        return 0
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".part"
    n = 0
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=180) as r, open(tmp, "wb") as f:
        while chunk := r.read(1 << 20):
            f.write(chunk)
            n += len(chunk)
    os.replace(tmp, path)
    return n


def main():
    manifest = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "assets", "manifest.json")
    with open(manifest, encoding="utf-8") as f:
        m = json.load(f)
    jobs = []
    for name, res in m["models"].items():
        g = api("files/" + name).get("gltf", {})
        r = res if res in g else ("2k" if "2k" in g else sorted(g)[0])
        e = g[r]["gltf"]
        base = os.path.join(DEST, "models", name)
        jobs.append((e["url"], os.path.join(base, os.path.basename(e["url"]))))
        for rel, inc in e.get("include", {}).items():
            jobs.append((inc["url"], os.path.join(base, *rel.split("/"))))
    for name, res in m["textures"].items():
        f = api("files/" + name)
        maps = dict(m["texture_maps"], **m.get("texture_maps_extra", {}).get(name, {}))
        for kind, fmt in maps.items():
            if kind in f and res in f[kind] and fmt in f[kind][res]:
                url = f[kind][res][fmt]["url"]
                jobs.append((url, os.path.join(DEST, "textures", name, os.path.basename(url))))
    for name, res in m["hdris"].items():
        url = api("files/" + name)["hdri"][res]["hdr"]["url"]
        jobs.append((url, os.path.join(DEST, "hdri", os.path.basename(url))))

    total = 0
    for i, (url, path) in enumerate(jobs, 1):
        total += download(url, path)
        if i % 25 == 0 or i == len(jobs):
            print(f"{i}/{len(jobs)} файлов, скачано {total / 2**20:.0f} МБ", flush=True)


if __name__ == "__main__":
    main()
