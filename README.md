# Wardrobe (옷장)

Source code of **Wardrobe**, a REFramework mod for Monster Hunter Wilds.
It lets you pick installed outfit mods in game and wear them over any equipped armor.

Nexus Mods page: https://www.nexusmods.com/monsterhunterwilds/mods/5772

## What is in the release zips

The mod is released as two zips. All executable files are in **Wardrobe Runtime**, which rarely changes. **Wardrobe Main** contains only scripts and data.

**Wardrobe Main 0.9.0.zip**

| File in the zip | Source |
|---|---|
| `reframework/autorun/wardrobe.lua` | `src/wardrobe.lua` |
| `reframework/data/wardrobe/lang/*.json` | `src/lang/` |
| `reframework/wardrobe_tool/*` | `tools/` (Python scripts, HTML page, icon, data) |

**Wardrobe Runtime 1.0.zip**

| File in the zip | Source |
|---|---|
| `reframework/plugins/wardrobe_runner.dll` | `plugin/wardrobe_runner.c` (the only compiled code in this project) |
| `reframework/wardrobe_tool/Wardrobe Manager.bat` | `tools/Wardrobe Manager.bat` |
| `reframework/wardrobe_tool/python/*` | The official Python 3.14.11 embeddable package from python.org. Its files are unchanged, except that `python314.zip` is unpacked into `lib/` and `python314._pth` points to that folder. |

- `wardrobe_runner.dll` starts the bundled Python with one of the Wardrobe scripts. The list of scripts is fixed in the source.
- `Wardrobe Manager.bat` starts `tools/wardrobe_manager.py`, a small page served only on this PC (127.0.0.1).

## How to build

Needs Python 3.10 or newer. Built on Linux; the DLL is cross-compiled for Windows with Zig.

1. `pip install ziglang lupa`
2. Download `python-3.14.11-embed-amd64.zip` ("Windows embeddable package (64-bit)") from
   https://www.python.org/downloads/windows/ and put it in `vendor/`.
   (SHA-256 `52b9775fe08eb7344068fb2ea161482cd78fdccbbe921603271cd60aaaec5964`)
3. `python3 build.py release`

The results are `dist/Wardrobe Main 0.9.0.zip` and `dist/Wardrobe Runtime 1.0.zip`.

To build only the DLL: `python3 build.py dll`, which runs

```
python3 -m ziglang cc -target x86_64-windows-gnu -O2 -Wall -Wextra -shared -o wardrobe_runner.dll plugin/wardrobe_runner.c -lshell32 -lole32 -luuid
```

The DLL contains a build timestamp, so its hash differs between builds.

Comments in the code are in Korean.
