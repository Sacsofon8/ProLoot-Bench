# ProLoot Bench

Игровой 3D-бенчмарк видеокарт от [ProLoot](https://pro-loot.store): пролёт камеры по вечернему промышленному городу
на движке [Godot 4](https://godotengine.org) — Vulkan, Direct3D 12 и Metal, с режимом трассировки лучей на Vulkan.

- Сцена собирается в Blender из модульных фасадов и предметов [Poly Haven](https://polyhaven.com) (CC0).
- Ассеты не хранятся в репозитории: `python tools/fetch_assets.py` скачивает их по `assets/manifest.json`.
- Результат: средний FPS, 1% и 0.1% low, график FPS, баллы — в JSON (`--out`).

```
ProLootBench.exe --rendering-driver vulkan -- --preset high --out result.json
```
