#!/usr/bin/env python3
"""汇总场景引擎及其依赖的许可证，写入 App 资源。用法：scene-engine-notices.py <工作目录> <输出文件> <cargo>"""
import os, pathlib, subprocess, sys

work, output, cargo = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
src = work / 'src'
wm = src / 'WallpaperMachine'
sections = [('WallpaperMachine v1.23.0 (GPL-3.0-only) https://github.com/MMFoundation/WallpaperMachine', [wm / 'LICENSE'])]
for name, files in {
    'FreeType': [wm/'ThirdParty/freetype/LICENSE.TXT', *sorted((wm/'ThirdParty/freetype/docs').glob('FTL.TXT'))],
    'HarfBuzz': [wm/'ThirdParty/harfbuzz/LICENSE'], 'msdfgen': [wm/'ThirdParty/msdfgen/LICENSE'],
    'miniaudio': [wm/'ThirdParty/miniaudio/LICENSE'], 'stb_vorbis': [wm/'ThirdParty/stb_vorbis/LICENSE'],
    'naga': [wm/'ThirdParty/naga/LICENSE.MIT'], 'QuickJS-ng v0.18.0': [src/'quickjs/LICENSE'],
    'nlohmann/json v3.12.0': [src/'json/LICENSE.MIT'], 'argparse v3.2': [src/'argparse/LICENSE'],
    'LZ4 v1.10.0': [src/'lz4/lib/LICENSE'], 'Brotli v1.2.0': [src/'brotli/LICENSE'], 'libpng v1.6.59': [src/'libpng/LICENSE'],
}.items():
    sections.append((name, files))
stb = (wm/'ThirdParty/stb_image/stb_image.h').read_text(errors='replace')
stb_license = stb[stb.rindex('This software is available under 2 licenses'):].rstrip().removesuffix('*/')

tree = subprocess.run([cargo, 'tree', '--locked', '--offline', '-p', 'wm-shader', '--features', 'ffi', '-e', 'normal',
    '--target', 'aarch64-apple-darwin', '--prefix', 'none', '--format', '{p}|{l}'],
    cwd=wm/'Renderer', check=True, capture_output=True, text=True).stdout
crates = set()
for line in tree.splitlines():
    package, license_name = line.removesuffix(' (*)').split('|')
    name, version = package.split()[:2]
    if '(/' not in package:  # 仓库里自带的包已在上面列出
        crates.add((name, version.lstrip('v'), license_name))
registry = pathlib.Path(os.environ['CARGO_HOME']) / 'registry/src'
missing = []
for name, version, license_name in sorted(crates):
    root = next(registry.glob(f'*/{name}-{version}'))
    files = sorted(p for p in root.iterdir() if p.is_file() and p.name.upper().startswith(('LICENSE', 'COPYING', 'NOTICE', 'UNLICENSE')))
    if not files: missing.append(f'{name} {version} ({license_name})')
    sections.append((f'{name} {version} ({license_name}) https://crates.io/crates/{name}/{version}', files))

text = ['Scena 的原生场景引擎 libScenaSceneEngine.dylib 由以下开源组件构成。\n']
for title, files in sections:
    text.append('=' * 78 + f'\n{title}\n' + '=' * 78 + '\n')
    text += [f.read_text(errors='replace').rstrip() + '\n' for f in files]
text.append('=' * 78 + '\nstb_image\n' + '=' * 78 + '\n' + stb_license + '\n')
output.parent.mkdir(parents=True, exist_ok=True)
output.write_text('\n'.join(text))
print(f'{len(sections) + 1} components; without a license file: {missing or "none"}')
