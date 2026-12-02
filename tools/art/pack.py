# tools/art/render.py が描き出した PNG を、ゲームで使う形にして assets/art/ に置く。
# 使い方: python tools/art/pack.py <render.py の出力フォルダ> [--hero <blendkit の hero.py>]
#   card_slab.png → 120×175(九分割で伸ばす札の台。角の丸み 14 px・下の厚み 5 px)
#   felt.png      → 1280×720 の灰色。平均が 0.97 ほど(掛け合わせても布地の色がほぼ変わらない)になるよう明るさをそろえる
#   --hero を付けると、README の見出し(docs/hero.png)とアイコン(assets/art/icon.png)も組む。
#   見出しの背景は、布地のシェーダーと同じ濃淡(テーブル T-01)に felt を掛けた物。
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageStat

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "assets" / "art"
ACCENT = "#c9a45c"  # tokens.gd の BRASS
DEEP, FELT, HI = (14, 31, 28), (23, 53, 47), (31, 74, 65)  # tokens.gd の T-01


def main():
    src = Path(sys.argv[1])
    OUT.mkdir(parents=True, exist_ok=True)
    slab = Image.open(src / "card_slab.png").convert("RGBA").resize((120, 175), Image.LANCZOS)
    slab.save(OUT / "card_slab.png", optimize=True)
    felt = Image.open(src / "felt.png").convert("L")
    k = 0.97 * 255 / ImageStat.Stat(felt).mean[0]
    felt = felt.point(lambda v: min(255, round(v * k)))
    felt.save(OUT / "felt.png", optimize=True)
    for n in ("card_slab", "felt"):
        print(n, (OUT / f"{n}.png").stat().st_size)
    if "--hero" in sys.argv:
        promo(src, Path(sys.argv[sys.argv.index("--hero") + 1]), felt)
    return 0


def table(w, h):
    """table_bg.gdshader と同じ形: 中心(横 50%・縦 38%)が明るく、四隅へ暗い。"""
    im = Image.new("RGB", (w, h))
    px = im.load()
    for y in range(h):
        for x in range(w):
            d = (((x / w - 0.5) / 0.62) ** 2 + ((y / h - 0.38) / 0.52) ** 2) ** 0.5
            a = min(1.0, d / 0.45)
            b = min(1.0, max(0.0, (d - 0.45) / 0.6))
            c = [HI[i] + (FELT[i] - HI[i]) * a for i in range(3)]
            px[x, y] = tuple(round(c[i] + (DEEP[i] - c[i]) * b) for i in range(3))
    return im


def promo(src, hero_py, felt):
    bg = ImageChops.multiply(table(640, 360).resize((1280, 720), Image.BILINEAR), felt.convert("RGB"))
    bgimg = src / "hero-bg.png"
    bg.save(bgimg)
    py = sys.executable
    subprocess.run([py, str(hero_py), "hero", str(src / "promo-hero.png"), str(ROOT / "docs" / "hero.png"),
                    "--title", "LuckLadder", "--tag", "次の札は、大きいか小さいか", "--sub", "ブラウザで遊べるトランプのハイ&ロー",
                    "--accent", ACCENT, "--bg", "#1f4a41,#0e1f1c", "--bgimg", str(bgimg)], check=True)
    subprocess.run([py, str(hero_py), "icon", str(src / "promo-icon.png"), str(OUT / "icon.png"),
                    "--accent", ACCENT, "--bg", "#1f4a41,#0e1f1c", "--size", "256"], check=True)
    print("hero", (ROOT / "docs" / "hero.png").stat().st_size, "icon", (OUT / "icon.png").stat().st_size)


if __name__ == "__main__":
    sys.exit(main())
