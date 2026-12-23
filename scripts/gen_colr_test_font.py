"""生成 COLR v1 测试字体，写进 text/colr_font_wbtest.mbt。

用法：uv run --with fonttools scripts/gen_colr_test_font.py

每 em 1000 单位。`box` 是整个 em 方框，`left` 是它的左半边；其余是彩色字形。数字 1 是 `box`、
键帽 U+20E3 是 `left`，两个连在一起换成 `layers`；没有 U+FE0F 的映射，和 Noto Color Emoji 一样。
"""

from io import BytesIO
from pathlib import Path

from fontTools.colorLib.builder import buildCOLR, buildCPAL
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib.tables.otTables import PaintFormat as P

RED, GREEN, BLUE = 0, 1, 2


def rect(width):
    pen = TTGlyphPen(None)
    pen.moveTo((0, 0))
    pen.lineTo((0, 1000))
    pen.lineTo((width, 1000))
    pen.lineTo((width, 0))
    pen.closePath()
    return pen.glyph()


def solid(color, alpha=1.0):
    return {"Format": P.PaintSolid, "PaletteIndex": color, "Alpha": alpha}


def glyph(name, paint):
    return {"Format": P.PaintGlyph, "Glyph": name, "Paint": paint}


LINE = {
    "Extend": "pad",
    "ColorStop": [
        {"StopOffset": 0.0, "PaletteIndex": RED, "Alpha": 1.0},
        {"StopOffset": 1.0, "PaletteIndex": BLUE, "Alpha": 1.0},
    ],
}
COLOR = {
    # 红底，左半边叠半透明的蓝
    "layers": {
        "Format": P.PaintColrLayers,
        "Layers": [glyph("box", solid(RED)), glyph("left", solid(BLUE, 0.5))],
    },
    # 从左到右由红变蓝
    "linear": glyph("box", {
        "Format": P.PaintLinearGradient, "ColorLine": LINE,
        "x0": 0, "y0": 0, "x1": 1000, "y1": 0, "x2": 0, "y2": 1000,
    }),
    # 中心红，半径 500 处变蓝
    "radial": glyph("box", {
        "Format": P.PaintRadialGradient, "ColorLine": LINE,
        "x0": 500, "y0": 500, "r0": 0, "x1": 500, "y1": 500, "r1": 500,
    }),
    # 从右边开始逆时针一圈，由红变蓝
    "sweep": glyph("box", {
        "Format": P.PaintSweepGradient, "ColorLine": LINE,
        "centerX": 500, "centerY": 500, "startAngle": 0, "endAngle": 360,
    }),
    # 右移、上移 200 单位的左半边，被绿色整块按 SRC_IN 换掉颜色
    "composite": {
        "Format": P.PaintComposite,
        "CompositeMode": "src_in",
        "SourcePaint": glyph("box", solid(GREEN)),
        "BackdropPaint": {
            "Format": P.PaintTranslate, "dx": 200, "dy": 200,
            "Paint": glyph("left", solid(BLUE)),
        },
    },
}

order = [".notdef", "box", "left", *COLOR]
builder = FontBuilder(1000, isTTF=True)
builder.setupGlyphOrder(order)
builder.setupCharacterMap({
    0x31: "box",
    0x20E3: "left",
    **{0xE000 + i: name for i, name in enumerate(COLOR)},
})
empty = TTGlyphPen(None).glyph()
builder.setupGlyf({n: {"box": rect(1000), "left": rect(500)}.get(n, empty) for n in order})
builder.setupHorizontalMetrics({n: (1000, 0) for n in order})
builder.setupHorizontalHeader(ascent=1000, descent=0)
builder.setupNameTable({"familyName": "Moonbow COLR Test", "styleName": "Regular"})
builder.setupOS2(sTypoAscender=1000, usWinAscent=1000)
builder.setupPost(keepGlyphNames=False)
builder.font["COLR"] = buildCOLR(COLOR, version=1, glyphMap=builder.font.getReverseGlyphMap())
addOpenTypeFeaturesFromString(
    builder.font, "feature ccmp { sub box left by layers; } ccmp;"
)
builder.font["CPAL"] = buildCPAL([[(1, 0, 0, 1), (0, 1, 0, 1), (0, 0, 1, 1)]])
builder.font["head"].created = builder.font["head"].modified = 0
builder.font.recalcTimestamp = False
buffer = BytesIO()
builder.save(buffer)
data = buffer.getvalue()

lines = ["// 由 scripts/gen_colr_test_font.py 生成，不要手改。", "", "///|", "let colr_test_font : Bytes = ["]
for i in range(0, len(data), 64):
    escaped = "".join(f"\\x{b:02x}" for b in data[i : i + 64])
    lines.append(f'  ..b"{escaped}",')
lines += ["]", ""]
out = Path(__file__).resolve().parent.parent / "text/colr_font_wbtest.mbt"
out.write_text("\n".join(lines), encoding="utf-8")
print(out, len(data), "字节，字形编号", {n: order.index(n) for n in COLOR})
