"""Markdown and notebook diagrams rendered locally (no model HTML execution)."""
import base64
import html
import math
import re
import shlex

from PySide6.QtCore import QByteArray
from PySide6.QtGui import QColor, QImage, QPainter, QTextDocument, QFont, QFontMetrics
from PySide6.QtSvg import QSvgRenderer


def svg_image(svg, width=620, height=280):
    renderer = QSvgRenderer(QByteArray(svg.encode('utf-8')))
    image = QImage(width, height, QImage.Format.Format_ARGB32)
    image.fill(QColor('white'))
    painter = QPainter(image)
    renderer.render(painter)
    painter.end()
    from PySide6.QtCore import QBuffer, QIODevice
    buffer = QBuffer()
    buffer.open(QIODevice.OpenModeFlag.WriteOnly)
    image.save(buffer, 'PNG')
    return 'data:image/png;base64,' + bytes(buffer.data().toBase64()).decode()


def diagram(code, kind):
    shapes = []
    width, height = 620, 280
    if kind in ('scheme', 'diagram'):
        steps = [x.strip() for x in re.split(r'->|→|\n', code) if x.strip()]
        height = max(80, len(steps) * 70)
        for i, step in enumerate(steps):
            y = i * 70 + 10
            shapes.append(f'<rect x="70" y="{y}" width="480" height="42" rx="8" fill="#f5f6f8" stroke="#d45a16"/>')
            shapes.append(f'<text x="310" y="{y+27}" text-anchor="middle">{html.escape(step)}</text>')
            if i + 1 < len(steps):
                shapes.append(f'<path d="M310 {y+42} v24 m-5 -7 l5 7 5 -7"/>')
    else:
        for raw in code.splitlines():
            try:
                tokens = shlex.split(raw)
                if not tokens:
                    continue
                command = tokens.pop(0).lower()
                if command == 'base':
                    shapes.append(f'<text x="310" y="145" text-anchor="middle" font-size="20">{html.escape(" ".join(tokens))}</text>')
                    continue
                nums = []
                while tokens:
                    try:
                        value = float(tokens[0])
                    except ValueError:
                        break
                    if not math.isfinite(value):
                        raise ValueError('Nonfinite coordinate')
                    nums.append(max(-100, min(200, value)))
                    tokens.pop(0)
                color = '#20242c'
                for candidate in ('red', 'blue', 'green', 'orange', 'purple', 'black', 'gray'):
                    if candidate in tokens:
                        color = candidate
                        tokens.remove(candidate)
                        break
                dash = ' stroke-dasharray="6 4"' if any(t in tokens for t in ('dash', 'dashed', 'dot', 'dotted')) else ''
                coords = [n * (6.2 if i % 2 == 0 else 2.8) for i, n in enumerate(nums)]
                shape = ''
                if command in ('text', 'q', 'question') and len(coords) >= 2:
                    label = html.escape(' '.join(t for t in tokens if t not in ('bold', 'italic')))
                    shape = f'<text x="{coords[0]}" y="{coords[1]}" text-anchor="middle" style="fill:{color}">{label}</text>'
                elif command in ('line', 'arrow', 'underline') and len(coords) >= 4:
                    x, y, x2, y2 = coords[:4]
                    shape = f'<path d="M{x} {y} L{x2} {y2}" stroke="{color}"{dash}/>'
                    if command == 'arrow':
                        angle = math.atan2(y2-y, x2-x)
                        points = [(x2-10*math.cos(angle-a), y2-10*math.sin(angle-a)) for a in (-.5, .5)]
                        shape += f'<path d="M{points[0][0]} {points[0][1]} L{x2} {y2} L{points[1][0]} {points[1][1]}" stroke="{color}"/>'
                elif command == 'circle' and len(nums) >= 3:
                    shape = f'<circle cx="{coords[0]}" cy="{coords[1]}" r="{abs(nums[2])*2.8}" stroke="{color}"/>'
                elif command in ('rect', 'box', 'hl') and len(coords) >= 4:
                    shape = f'<rect x="{coords[0]}" y="{coords[1]}" width="{abs(coords[2])}" height="{abs(coords[3])}" stroke="{color}" fill="{"#fff3aa" if command == "hl" else "none"}"/>'
                elif command == 'triangle' and len(coords) >= 6:
                    shape = f'<path d="M{coords[0]} {coords[1]} L{coords[2]} {coords[3]} L{coords[4]} {coords[5]} Z" stroke="{color}"/>'
                shapes.append(shape)
            except (ValueError, IndexError):
                continue
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}"><g fill="none" stroke="#20242c" stroke-width="1.5">' + ''.join(shapes) + '</g></svg>'
    svg = svg.replace('<text ', '<text stroke="none" fill="#20242c" font-family="Segoe UI" font-size="16" ')
    return f'<p><img width="{width}" height="{height}" src="{svg_image(svg, width, height)}"></p>'


def annotation(mark, text):
    label = html.unescape(re.sub('<[^>]+>', '', text))
    font = QFont('Segoe UI', 11)
    metrics = QFontMetrics(font)
    width = max(20, metrics.horizontalAdvance(label) + 10)
    height = metrics.height() + 10
    y = height - 4
    shape = ''
    if mark == 'circ':
        shape = f'<ellipse cx="{width/2}" cy="{height/2}" rx="{width/2-1}" ry="{height/2-1}"/>'
    elif mark == 'box':
        shape = f'<rect x="1" y="1" width="{width-2}" height="{height-2}"/>'
    elif mark == 'wave':
        points = ' '.join(f'{x},{y + math.sin(x*math.pi/4)*1.5}' for x in range(2, width-2))
        shape = f'<polyline points="{points}"/>'
    else:
        dash = ' stroke-dasharray="2 3"' if mark == 'dot' else ' stroke-dasharray="8 3 2 3"' if mark == 'dash' else ''
        shape = f'<path d="M2 {y} H{width-2}"{dash}/>'
        if mark == 'ud':
            shape += f'<path d="M2 {y-3} H{width-2}"/>'
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}"><text x="5" y="{metrics.ascent()+2}" font-family="Segoe UI" font-size="{metrics.height()-3}">{html.escape(label)}</text><g fill="none" stroke="#20242c" stroke-width="1">{shape}</g></svg>'
    return f'<img src="{svg_image(svg, width, height)}" width="{width}" height="{height}" alt="{html.escape(label, quote=True)}">'


def markdown(text):
    pieces = re.split(r'```(scheme|diagram|draw|free)\s*\n(.*?)```', text, flags=re.S)
    output = []
    for i in range(0, len(pieces), 3):
        document = QTextDocument()
        document.setMarkdown(pieces[i])
        result = document.toHtml()
        # A QTextBrowser needs fragments, not nested complete HTML documents.
        body = re.search(r'<body[^>]*>(.*?)</body>', result, flags=re.S)
        result = body[1] if body else result
        styles = {
            'u': 'text-decoration:underline', 'ud': 'text-decoration:underline;font-weight:700',
            'dot': 'text-decoration:underline', 'wave': 'text-decoration:underline',
            'dash': 'text-decoration:underline', 'hl': 'background-color:#fff1a8',
            'circ': 'border:1px solid #d45a16', 'box': 'border:1px solid #20242c;background-color:#fff3dc',
        }
        result = re.sub(r'\[\[(u|ud|dot|wave|dash|hl|circ|box):(.*?)\]\]',
                        lambda m: f'<span style="{styles[m[1]]}">{m[2]}</span>' if m[1] == 'hl' else annotation(m[1], m[2]), result, flags=re.S)
        output.append(result)
        if i + 2 < len(pieces):
            output.append(diagram(pieces[i+2], pieces[i+1]))
    return ''.join(output)
