#!/usr/bin/env python3
"""生成 BE7000 Console 的飞牛 fnOS 应用图标。

输出：
  fnos/ICON.PNG                    64x64   应用包图标
  fnos/ICON_256.PNG                256x256 应用包图标
  fnos/app/ui/images/icon_64.png   64x64   桌面/App 入口图标
  fnos/app/ui/images/icon_256.png  256x256 桌面/App 入口图标

设计：深色圆角方块（控制台配色 #0f1318）+ 白色路由器（三根天线、四色指示灯）+ 蓝色底座。
依赖 Pillow（pip install pillow）。
用法：python tools/make-fnos-icon.py
"""
from pathlib import Path
from PIL import Image, ImageDraw

S = 1024
ROOT = Path(__file__).resolve().parent.parent
FNOS = ROOT / "fnos"


def vgrad(top, bottom):
    img = Image.new("RGBA", (S, S), top)
    d = ImageDraw.Draw(img)
    for y in range(S):
        t = y / (S - 1)
        c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,)
        d.line([(0, y), (S, y)], fill=c)
    return img


def build():
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    # 圆角底板（留白 40，圆角 210）
    box = (40, 40, S - 40, S - 40)
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=210, fill=255)
    bg = vgrad((0x23, 0x2c, 0x37), (0x0b, 0x10, 0x16))
    img.paste(bg, (0, 0), mask)

    d = ImageDraw.Draw(img)

    # 天线（在机身后面）
    antenna = (0xdc, 0xe2, 0xe8, 255)
    for x0, y0, x1, y1 in ((320, 520, 255, 250), (512, 520, 512, 175), (704, 520, 769, 250)):
        d.line([(x0, y0), (x1, y1)], fill=antenna, width=42)
        r = 30
        d.ellipse([x1 - r, y1 - r, x1 + r, y1 + r], fill=antenna)

    # 底座（蓝色）
    d.rounded_rectangle((230, 742, 794, 812), radius=34, fill=(0x0d, 0x6e, 0xfd, 255))

    # 机身
    d.rounded_rectangle((160, 470, 864, 772), radius=80, fill=(0xe4, 0xea, 0xef, 255))
    # 机身底部阴影条
    d.rounded_rectangle((160, 520, 864, 772), radius=80, fill=(0xd2, 0xda, 0xe1, 255))
    d.rounded_rectangle((160, 470, 864, 600), radius=80, fill=(0xe9, 0xef, 0xf3, 255))

    # 指示灯
    leds = ((0xff, 0xc1, 0x07, 255), (0x19, 0x87, 0x54, 255), (0x0d, 0x6e, 0xfd, 255), (0x0d, 0xca, 0xf0, 255))
    for i, c in enumerate(leds):
        cx = 262 + i * 96
        d.ellipse([cx - 30, 540 - 30, cx + 30, 540 + 30], fill=c)

    # 散热栅格
    for i in range(4):
        x = 262 + i * 128
        d.rounded_rectangle((x, 664, x + 92, 686), radius=11, fill=(0x9a, 0xa4, 0xad, 255))

    # 右侧 Wi-Fi 弧线
    for r in (54, 96, 138):
        d.arc([820 - r, 560 - r, 820 + r, 560 + r], start=225, end=315, fill=(0x98, 0xa1, 0xa9, 255), width=20)

    # 细边高光
    d.rounded_rectangle(box, radius=210, outline=(255, 255, 255, 26), width=6)

    return img


def save_all(master):
    icon256 = master.resize((256, 256), Image.LANCZOS)
    icon64 = master.resize((64, 64), Image.LANCZOS)
    (FNOS / "app" / "ui" / "images").mkdir(parents=True, exist_ok=True)
    icon256.save(FNOS / "ICON_256.PNG", "PNG", optimize=True)
    icon64.save(FNOS / "ICON.PNG", "PNG", optimize=True)
    icon256.save(FNOS / "app" / "ui" / "images" / "icon_256.png", "PNG", optimize=True)
    icon64.save(FNOS / "app" / "ui" / "images" / "icon_64.png", "PNG", optimize=True)


if __name__ == "__main__":
    m = build()
    save_all(m)
    for p in ("ICON.PNG", "ICON_256.PNG", "app/ui/images/icon_64.png", "app/ui/images/icon_256.png"):
        f = FNOS / p
        print(p, f.stat().st_size, "bytes")
