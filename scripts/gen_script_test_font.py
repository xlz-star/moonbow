"""生成多文种塑形测试字体，写进 text/script_font_wbtest.mbt。

用法：uv run --with fonttools --with uharfbuzz scripts/gen_script_test_font.py

每 em 1000 单位，基字步进 600，标记步进 0。带泰文、老挝文、天城文和希伯来文的最小规则，用来测
`vendor/moon_swash` 的补丁。写文件前先用 HarfBuzz 核对测试里的预期结果。
"""

from io import BytesIO
from pathlib import Path

import uharfbuzz as hb
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

BASES = {
    "ko": 0x0E01, "aa": 0x0E32, "am": 0x0E33,
    "laoko": 0x0E81, "laoko.alt": None,
    "ra": 0x0930, "ma": 0x092E, "dha": 0x0927, "daa": 0x093E,
    "alef": 0x05D0, "latin": 0x61,
}
MARKS = {
    "ii": 0x0E35, "ring": 0x0E4D, "ek": 0x0E48, "ek.small": None,
    "halant": 0x094D, "reph": None, "bindu": 0x0902, "patah": 0x05B7,
}
FEATURES = """
languagesystem DFLT dflt;
languagesystem thai dflt;
languagesystem lao dflt;
languagesystem dev2 dflt;
languagesystem hebr dflt;
markClass [ii ring ek ek.small patah bindu] <anchor 100 500> @TOP;
# 声调前面有上元音时换成小号；同一段里每一处都要换
feature ccmp {
  script thai;
  sub [ii ring] ek' by ek.small;
  script lao;
  sub laoko by laoko.alt;
} ccmp;
feature rphf {
  script dev2;
  sub ra halant by reph;
} rphf;
feature mark {
  pos base [ko alef] <anchor 400 500> mark @TOP;
  # 空锚点：标记留在原处
  pos base ma <anchor NULL> mark @TOP;
} mark;
# 标志要求忽略基字，但不能因此跨过基字找到前一个音节的标记
feature mkmk {
  lookupflag IgnoreBaseGlyphs IgnoreLigatures;
  pos mark [ii ring ek ek.small] <anchor 100 800> mark @TOP;
} mkmk;
"""

order = [".notdef", *BASES, *MARKS]
pen = TTGlyphPen(None)
pen.moveTo((0, 0))
pen.lineTo((0, 500))
pen.lineTo((500, 500))
pen.lineTo((500, 0))
pen.closePath()
box = pen.glyph()
builder = FontBuilder(1000, isTTF=True)
builder.setupGlyphOrder(order)
builder.setupCharacterMap({c: n for n, c in {**BASES, **MARKS}.items() if c})
builder.setupGlyf({n: TTGlyphPen(None).glyph() if n == ".notdef" else box for n in order})
builder.setupHorizontalMetrics({n: (0 if n in MARKS else 600, 0) for n in order})
builder.setupHorizontalHeader(ascent=1000, descent=0)
builder.setupNameTable({"familyName": "Moonbow Script Test", "styleName": "Regular"})
builder.setupOS2(sTypoAscender=1000, usWinAscent=1000)
builder.setupPost(keepGlyphNames=False)
addOpenTypeFeaturesFromString(builder.font, FEATURES)
builder.font["head"].created = builder.font["head"].modified = 0
builder.font.recalcTimestamp = False
buffer = BytesIO()
builder.save(buffer)
data = buffer.getvalue()

font = hb.Font(hb.Face(data))
for text, expected in {
    "กี่กี่": "ko ii ek.small ko ii ek.small",
    "ก่ำ": "ko ring ek.small aa",
    "ກ": "laoko.alt",
    "धर्म": "dha ma reph",
    "र्मा": "ma daa reph",
    "र्मं": "ma reph bindu",
    "मं": "ma bindu",
}.items():
    buf = hb.Buffer()
    buf.add_str(text)
    buf.guess_segment_properties()
    hb.shape(font, buf)
    names = " ".join(order[g.codepoint] for g in buf.glyph_infos)
    offsets = [(p.x_offset, p.y_offset) for p in buf.glyph_positions]
    print(text, names, offsets)
    assert names == expected, (text, names)
    assert text != "मं" or offsets == [(0, 0), (0, 0)], offsets

lines = ["// 由 scripts/gen_script_test_font.py 生成，不要手改。", "", "///|", "let script_test_font : Bytes = ["]
for i in range(0, len(data), 64):
    escaped = "".join(f"\\x{b:02x}" for b in data[i : i + 64])
    lines.append(f'  ..b"{escaped}",')
lines += ["]", ""]
out = Path(__file__).resolve().parent.parent / "text/script_font_wbtest.mbt"
out.write_text("\n".join(lines), encoding="utf-8")
print(out, len(data), "字节", {n: i for i, n in enumerate(order)})
