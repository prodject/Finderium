#!/bin/bash
# Build the static GitHub Pages site without a package manager or image duplication.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$ROOT" <<'PY'
import shutil, sys
from pathlib import Path
root = Path(sys.argv[1])
output = root / '_site'
if output.exists():
    shutil.rmtree(output)
(output / 'assets').mkdir(parents=True)
for name in ['index.html', 'styles.css', 'site.js']:
    shutil.copyfile(root / 'website' / name, output / name)
for name in ['Themes.png', 'Chromium.png', 'Chromium-dual.png', 'Combine-themes.png']:
    shutil.copyfile(root / 'Illustration' / name, output / 'assets' / name)
shutil.copytree(root / 'Illustration/theme', output / 'assets/theme')
shutil.copyfile(root / 'icon/icon.png', output / 'assets/icon.png')
(output / '.nojekyll').touch()
print(f'Built: {output}')
PY
