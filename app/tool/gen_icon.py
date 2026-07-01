"""Generate the Taki·Taki app-icon PNGs from the two-bubble logo geometry
(viewBox 136x66; matches lib/taki.dart's _TwoBubbles painter). Outputs:
  assets/icon/icon.png        1024  white squircle + bubbles (legacy)
  assets/icon/foreground.png  1024  transparent, bubbles centered (adaptive fg)
Run: python tool/gen_icon.py
"""
from PIL import Image, ImageDraw

SS = 2
W = 1024 * SS

INDIGO = (0x63, 0x66, 0xF1, 255)
CYAN = (0x22, 0xD3, 0xEE, 255)
WHITE = (255, 255, 255, 255)
DARK = (0x06, 0x28, 0x3A, 255)


def cubic(p0, p1, p2, p3, n=36):
    out = []
    for i in range(n + 1):
        t = i / n
        mt = 1 - t
        x = mt**3*p0[0] + 3*mt*mt*t*p1[0] + 3*mt*t*t*p2[0] + t**3*p3[0]
        y = mt**3*p0[1] + 3*mt*mt*t*p1[1] + 3*mt*t*t*p2[1] + t**3*p3[1]
        out.append((x, y))
    return out


def quad(p0, p1, p2, n=48):
    out = []
    for i in range(n + 1):
        t = i / n
        mt = 1 - t
        x = mt*mt*p0[0] + 2*mt*t*p1[0] + t*t*p2[0]
        y = mt*mt*p0[1] + 2*mt*t*p1[1] + t*t*p2[1]
        out.append((x, y))
    return out


def draw_logo(d, ox, oy, s):
    def T(x, y):
        return (ox + x * s, oy + y * s)

    def body(cx, cy, color):
        d.ellipse([*T(cx-32, cy-24), *T(cx+32, cy+24)], fill=color)

    def tail(pts, color):
        d.polygon([T(x, y) for (x, y) in pts], fill=color)

    def eye(cx, cy, color):
        r = 3.2
        d.ellipse([*T(cx-r, cy-r), *T(cx+r, cy+r)], fill=color)

    def mouth(p0, pc, p1, color):
        pts = [T(x, y) for (x, y) in quad(p0, pc, p1)]
        w = max(1, int(3.6 * s))
        d.line(pts, fill=color, width=w, joint='curve')
        rr = w // 2
        for (px, py) in (pts[0], pts[-1]):
            d.ellipse([px-rr, py-rr, px+rr, py+rr], fill=color)

    # LEFT bubble (indigo, white face)
    body(35, 27, INDIGO)
    tail([(20, 46)] + cubic((20, 46), (17, 56), (9, 60), (4, 63))
         + cubic((4, 63), (17, 60), (28, 54), (32, 45)) + [(32, 45)], INDIGO)
    eye(27, 22, WHITE)
    eye(43, 22, WHITE)
    mouth((26, 34), (35, 44), (44, 34), WHITE)

    # RIGHT bubble (cyan, dark face) — mirror, shifted +66
    body(101, 27, CYAN)
    tail([(116, 46)] + cubic((116, 46), (119, 56), (127, 60), (132, 63))
         + cubic((132, 63), (119, 60), (108, 54), (104, 45)) + [(104, 45)], CYAN)
    eye(93, 22, DARK)
    eye(109, 22, DARK)
    mouth((92, 34), (101, 44), (110, 34), DARK)


def rounded_rect(d, box, r, fill):
    d.rounded_rectangle(box, radius=r, fill=fill)


def make(path, white_bg, logo_frac):
    img = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if white_bg:
        m = int(W * 0.015)
        rounded_rect(d, [m, m, W - m, W - m], int(W * 0.23), WHITE)
    lw = W * logo_frac
    s = lw / 136.0
    lh = 66 * s
    ox = (W - lw) / 2
    oy = (W - lh) / 2
    draw_logo(d, ox, oy, s)
    img = img.resize((1024, 1024), Image.LANCZOS)
    img.save(path)
    print('wrote', path)


if __name__ == '__main__':
    import os
    os.makedirs('assets/icon', exist_ok=True)
    make('assets/icon/icon.png', white_bg=True, logo_frac=0.60)
    make('assets/icon/foreground.png', white_bg=False, logo_frac=0.58)
