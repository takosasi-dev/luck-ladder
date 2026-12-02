# LuckLadder の立体の絵を Blender で描き出す。共通の部品は同じフォルダの blendkit.py。
# 使い方: blender --background --factory-startup --python tools/art/render.py -- <出力フォルダ> [game|promo|all]
# 出る物(PNG)。このあと python tools/art/pack.py <出力フォルダ> が assets/art/ に置く。1 単位 = 画面の 10 px。
#   card_slab.png  札の台(正面から見た角の丸い板と、その奥で 5 px 下にずれた紙の厚み)。2 倍で描き、pack.py が 120×175 にする。
#                  札の数字とマークはコードが上に描く(絵に焼かない)。九分割で伸ばすので、角の丸みは札の R_CARD(14 px)と同じ
#   felt.png       布地の凹凸と光のむら(白い布。ゲームは今の布地の色の上に「掛け合わせ」で重ねる)。1280×720
#   promo-*.png    README とアイコンの題材(blendkit の hero_scene の構図)
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy  # noqa: E402
import blendkit as K  # noqa: E402

OUT = K.ARGS[0] if K.ARGS else "."
WHAT = K.ARGS[1] if len(K.ARGS) > 1 else "all"
os.makedirs(OUT, exist_ok=True)

C_CARD = "#efe6d0"  # tokens.gd の CARD_TOP と CARD_BOTTOM の間
C_EDGE = "#cbbf9f"  # 紙の厚み(少し暗い生成り)
C_INK = "#1b1b1f"
C_RED = "#b8323a"
C_BRASS = "#c9a45c"
C_FELT = "#1f4a41"
C_BACK = "#1c2b4a"


def round_plate(name, w, h, d, r, loc, mat, edge_r=0.05):
    """角の丸い薄い板(正面 = -Y、幅 w・高さ h・厚み d、角の丸み r)。1 つのメッシュで作る(重ねた箱は面が重なって黒く写った)。"""
    import bmesh
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    vs = [bm.verts.new((sx * w / 2, 0, sz * h / 2)) for sx, sz in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    bm.faces.new(vs)
    bmesh.ops.bevel(bm, geom=list(bm.verts), offset=r, segments=10, profile=0.5, affect="VERTICES")
    bm.faces.ensure_lookup_table()
    f = bm.faces[0]
    ext = bmesh.ops.extrude_face_region(bm, geom=[f])
    moved = [e for e in ext["geom"] if isinstance(e, bmesh.types.BMVert)]
    bmesh.ops.translate(bm, verts=moved, vec=(0, d, 0))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    o.location = (loc[0], loc[1] - d / 2, loc[2])
    me.materials.append(mat)
    if edge_r > 0:
        m = o.modifiers.new("bev", "BEVEL")
        m.width = min(edge_r, d * 0.4)
        m.segments = 3
        m.limit_method = "ANGLE"
    bpy.context.view_layer.objects.active = o
    for p in me.polygons:
        p.use_smooth = True
    return o


def card_slab():
    sc = K.reset(96)
    K.world(sc, "#d8d2c0", "#3a3428", 0.6)
    K.sun_light(2.6, (35, 0, -30))
    face = K.material("face", C_CARD, rough=0.45, coat=0.3)
    edge = K.material("edge", C_EDGE, rough=0.8)
    K.bump(edge, scale=40.0, strength=0.25, kind="noise")
    round_plate("face", 12.0, 17.0, 0.3, 1.4, (0, 0, 0), face)
    round_plate("edge", 12.0, 17.0, 0.6, 1.4, (0, 0.45, -0.5), edge)  # 奥で 5 px 下へ: 正面からは下の縁に厚みが見える
    K.ortho_cam(sc, 12.0, (240, 350), (0, -0.25))
    K.render(sc, f"{OUT}/card_slab.png")


def felt():
    sc = K.reset(48)
    sc.render.film_transparent = False
    K.world(sc, "#ffffff", "#bfbfbf", 0.2)
    K.sun_light(0.9, (28, 0, -25))  # 白く飛ばさない(pack.py が明るさをそろえる)
    cloth = K.material("felt", "#ffffff", rough=1.0)
    K.bump(cloth, scale=110.0, strength=0.22, detail=6.0)  # 細かい毛羽(大きいむらは石の壁に見えた)
    K.rbox("table", 16.0, 0.2, 10.0, 0.0, (0, 0, -0.1), cloth)
    K.ortho_cam(sc, 12.8, (1280, 720), (0, 0), tilt=90, dist=20.0)
    K.render(sc, f"{OUT}/felt.png")


# ---- README とアイコンの題材 ----
def suit_heart(at, s, mat):
    x, y, z = at
    for sx in (-1, 1):
        K.ball(f"hb{sx}{x}", 0.28 * s, (x + sx * 0.2 * s, y, z + 0.12 * s), (1, 0.5, 1), mat, seg=24)
    c = K.cone(f"hc{x}", 0.4 * s, 0.55 * s, (x, y, z - 0.2 * s), (180, 0, 0), mat, verts=24)
    c.scale = (1, 0.5, 1)


def suit_spade(at, s, mat):
    x, y, z = at
    for sx in (-1, 1):
        K.ball(f"sb{sx}{x}", 0.28 * s, (x + sx * 0.2 * s, y, z - 0.08 * s), (1, 0.5, 1), mat, seg=24)
    c = K.cone(f"sc{x}", 0.4 * s, 0.55 * s, (x, y, z + 0.25 * s), (0, 0, 0), mat, verts=24)
    c.scale = (1, 0.5, 1)
    K.cone(f"st{x}", 0.16 * s, 0.35 * s, (x, y, z - 0.42 * s), (0, 0, 0), mat, verts=16)


def promo_card(name, at, rot_y, rank, suit, s=0.13, back=False):
    """立つ札(正面 -Y)。表は大きな字 1 つとマーク 1 つ(既存のトランプの飾りはまねない)。"""
    face = K.material(f"{name}_f", "#cfc4a8", rough=0.9)  # 見出しの強い光で白く飛ばない色
    edge = K.material(f"{name}_e", C_EDGE, rough=0.8)
    x, y, z = at
    objs = []
    before = set(bpy.data.objects)
    round_plate(f"{name}_p", 12.0 * s, 17.0 * s, 0.35 * s, 1.4 * s, (0, 0, 0), face)
    round_plate(f"{name}_t", 11.8 * s, 16.8 * s, 0.6 * s, 1.4 * s, (0, 0.3 * s, 0), edge)
    if back:
        bk = K.material(f"{name}_b", C_BACK, rough=0.4, coat=0.5)
        round_plate(f"{name}_k", 10.6 * s, 15.6 * s, 0.1 * s, 1.0 * s, (0, -0.22 * s, 0), bk)
    else:
        ink = K.material(f"{name}_i", C_RED if suit == "heart" else C_INK, rough=0.35, coat=0.4)
        K.text3d(f"{name}_r", rank, 6.5 * s, 0.25 * s, (0, -0.3 * s, 2.6 * s), ink)
        (suit_heart if suit == "heart" else suit_spade)((0, -0.3 * s, -3.6 * s), 3.2 * s, ink)
    objs = [o for o in bpy.data.objects if o not in before]
    pivot = bpy.data.objects.new(f"{name}_pivot", None)
    bpy.context.collection.objects.link(pivot)
    for o in objs:
        o.parent = pivot
    pivot.location = (x, y, z)
    pivot.rotation_euler = (math.radians(-8), math.radians(rot_y), 0)
    return pivot


def chip(name, at, color, s=1.0):
    body = K.material(f"{name}_m", color, rough=0.35, coat=0.6)
    stripe = K.material(f"{name}_s", "#f5efe0", rough=0.4)
    x, y, z = at
    K.cyl(f"{name}_b", 0.32 * s, 0.09 * s, (x, y, z + 0.045 * s), (0, 0, 0), body, verts=48, bevel=0.015 * s)
    for k in range(6):
        a = k / 6 * math.tau
        K.rbox(f"{name}_t{k}", 0.08 * s, 0.092 * s, 0.05 * s, 0.01 * s, (x + math.cos(a) * 0.3 * s, y + math.sin(a) * 0.3 * s, z + 0.045 * s), stripe, seg=2).rotation_euler = (0, 0, a)


def promo():
    for kind in ("hero", "icon"):
        sc = K.hero_scene(kind, accent=C_BRASS)
        if kind == "hero":
            promo_card("c1", (-0.38, 0.5, 1.05), -14, "", "", s=0.115, back=True)
            promo_card("c2", (0.55, 0.2, 1.1), 0, "7", "heart", s=0.115)
            promo_card("c3", (1.48, 0.0, 1.2), 12, "Q", "spade", s=0.115)
            for k, (x, y, c) in enumerate(((-0.75, -0.7, C_BRASS), (-0.5, -0.95, C_RED), (1.85, -0.8, "#2f6e5e"))):
                for h in range(3 - k % 2):
                    chip(f"ch{k}_{h}", (x, y, h * 0.095), c)
        else:
            promo_card("c1", (-0.45, 0.4, 1.15), -12, "", "", s=0.15, back=True)
            promo_card("c2", (0.4, 0.0, 1.2), 8, "A", "spade", s=0.15)
            for h in range(3):
                chip(f"ch{h}", (-0.9, -0.8, h * 0.095), C_BRASS, 1.1)
        K.render(sc, f"{OUT}/promo-{kind}.png")


if WHAT in ("game", "all"):
    card_slab()
    felt()
if WHAT in ("promo", "all"):
    promo()
