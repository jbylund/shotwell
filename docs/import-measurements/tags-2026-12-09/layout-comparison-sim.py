import random, sys
FRAME, BORDER, GUT, ROWGUT, TOP, BOT = 8, 1, 24, 24, 16, 16
SCALE = 128
def item(ratio):                      # ratio = width/height of the photo, fitted in SCALE x SCALE
    if ratio >= 1: w, h = SCALE, round(SCALE / ratio)
    else:          w, h = round(SCALE * ratio), SCALE
    return w, h
def req(p):  return (2*FRAME + 2*BORDER + p[0], 2*FRAME + 2*BORDER + p[1])
def align(p): return FRAME + BORDER + p[1]

def layout(items, W, uniform):
    maxw = 2*FRAME + SCALE
    cols = max(1, (W - 2*GUT) // maxw)
    while cols > 1 and cols*maxw + (cols-1)*GUT > W - 2*GUT: cols -= 1
    cols = min(cols, len(items))
    while True:
        rows = (len(items) + cols - 1) // cols
        colw = [0]*cols; rowh = [0]*rows; ap = [0]*rows
        for i, p in enumerate(items):
            c, r = i % cols, i // cols
            rw, rh = req(p)
            if uniform: rw, rh = maxw, 2*FRAME + 2*BORDER + SCALE
            a = (FRAME + BORDER + SCALE) if uniform else align(p)
            colw[c] = max(colw[c], rw); rowh[r] = max(rowh[r], rh); ap[r] = max(ap[r], a)
        gutter = (W - sum(colw)) // (cols + 1)
        if cols == 1 or gutter >= GUT: break
        cols -= 1
    # step 4: true heights (bottom alignment can add height)
    for i, p in enumerate(items):
        r = i // cols
        a = (FRAME + BORDER + SCALE) if uniform else align(p)
        h = (2*FRAME + 2*BORDER + SCALE) if uniform else req(p)[1]
        rowh[r] = max(rowh[r], h + ap[r] - a)
    out = []; y = TOP
    for r in range(rows):
        x = gutter
        for c in range(cols):
            i = r*cols + c
            if i < len(items):
                p = items[i]
                rw = req(p)[0]
                a = (FRAME + BORDER + SCALE) if uniform else align(p)
                out.append((x + (colw[c] - rw)//2, y + ap[r] - a, rw, req(p)[1], p))
            x += colw[c] + gutter
        y += rowh[r] + ROWGUT
    return out, y - ROWGUT + BOT, cols, rows

def svg_panel(items, W, uniform, ox, oy, label):
    out, H, cols, rows = layout(items, W, uniform)
    s = [f'<text x="{ox+8}" y="{oy+16}" font-size="14" font-family="sans-serif" fill="#222">{label}: {cols} cols x {rows} rows, height {H}px</text>']
    oy += 24
    s.append(f'<rect x="{ox}" y="{oy}" width="{W}" height="{H}" fill="#f4f4f4" stroke="#bbb"/>')
    for x, y, w, h, p in out:
        s.append(f'<rect x="{ox+x}" y="{oy+y}" width="{w}" height="{h}" fill="#e2e2e2" stroke="#d0d0d0"/>')
        s.append(f'<rect x="{ox+x+FRAME}" y="{oy+y+FRAME}" width="{p[0]+BORDER}" height="{p[1]+BORDER}" fill="#6a9fd4" stroke="#335"/>')
    return "\n".join(s), H + 40

def case(name, items, W=1000):
    a, ha = svg_panel(items, W, False, 0, 0, "today")
    b, hb = svg_panel(items, W, True, W + 30, 0, "uniform cells")
    H = max(ha, hb) + 30
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{2*W+30}" height="{H}"><rect width="100%" height="100%" fill="white"/>{a}{b}</svg>'
    open(f"{name}.svg", "w").write(svg)
    return H

random.seed(3)
cases = {
  "1-mix": [item(random.choice([3/2, 2/3, 1, 4/3, 3/4, 16/9, 9/16, 3, 1/3])) for _ in range(24)],
  "2-horizontal-panoramas": [item(3) for _ in range(24)],
  "3-vertical-panoramas": [item(1/3) for _ in range(24)],
  "4-horizontal-photos": [item(3/2) for _ in range(24)],
  "5-vertical-photos": [item(2/3) for _ in range(24)],
}
for n, it in cases.items():
    print(n, case(n, it))
