"""Reproducible single-file Windows build, including QtWebEngine and photo assets."""
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parent
assets = root.parent / 'AIChat' / 'Assets.xcassets'
command = [sys.executable, '-m', 'PyInstaller', '--noconfirm', '--clean', '--onefile', '--windowed', '--name', 'AIChat',
           '--distpath', str(root / 'dist'), '--workpath', str(root / 'build'), '--specpath', str(root)]
for folder, filename in [('MellPortrait', 'portrait.jpg'), ('MellReaction', 'reaction.jpg'), ('MellSmile', 'smile.jpg')]:
    command += ['--add-data', str(assets / (folder + '.imageset') / filename) + ';assets']
command += [str(root / 'AIChat.py')]
subprocess.run(command, cwd=root, check=True)
