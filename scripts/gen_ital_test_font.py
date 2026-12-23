"""生成带 `ital` 轴的测试字体，写进 text/ital_font_wbtest.mbt。

用法：uv run --with fonttools scripts/gen_ital_test_font.py

每 em 1000 单位。字母 a 在正体里是宽 500 的方框、步进 600；`ital` 为 1 时顶边右移 300、步进
700。和 Android 的 Roboto 一样，正体和斜体在同一份文件里。
"""

from io import BytesIO
from pathlib import Path

from fontTools.designspaceLib import AxisDescriptor, DesignSpaceDocument, SourceDescriptor
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.varLib import build


def master(slant, advance):
    pen = TTGlyphPen(None)
    pen.moveTo((0, 0))
    pen.lineTo((slant, 1000))
    pen.lineTo((500 + slant, 1000))
    pen.lineTo((500, 0))
    pen.closePath()
    builder = FontBuilder(1000, isTTF=True)
    builder.setupGlyphOrder([".notdef", "a"])
    builder.setupCharacterMap({0x61: "a"})
    builder.setupGlyf({".notdef": TTGlyphPen(None).glyph(), "a": pen.glyph()})
    builder.setupHorizontalMetrics({".notdef": (600, 0), "a": (advance, 0)})
    builder.setupHorizontalHeader(ascent=1000, descent=0)
    builder.setupNameTable({"familyName": "Moonbow Ital Test", "styleName": "Regular"})
    builder.setupOS2(sTypoAscender=1000, usWinAscent=1000)
    builder.setupPost(keepGlyphNames=False)
    return builder.font


space = DesignSpaceDocument()
space.addAxis(AxisDescriptor(tag="ital", name="Italic", minimum=0, default=0, maximum=1))
for value, font in [(0, master(0, 600)), (1, master(300, 700))]:
    space.addSource(SourceDescriptor(font=font, location={"Italic": value}))
font, _, _ = build(space)
if "STAT" in font:
    del font["STAT"]
font["head"].created = font["head"].modified = 0
font.recalcTimestamp = False
buffer = BytesIO()
font.save(buffer)
data = buffer.getvalue()

lines = ["// 由 scripts/gen_ital_test_font.py 生成，不要手改。", "", "///|", "let ital_test_font : Bytes = ["]
for i in range(0, len(data), 64):
    escaped = "".join(f"\\x{b:02x}" for b in data[i : i + 64])
    lines.append(f'  ..b"{escaped}",')
lines += ["]", ""]
out = Path(__file__).resolve().parent.parent / "text/ital_font_wbtest.mbt"
out.write_text("\n".join(lines), encoding="utf-8")
print(out, len(data), "字节", sorted(font.keys()))
