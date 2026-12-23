// Moonbow 补丁：已加载字体都画不出的字素簇交给宿主提供字形（浏览器后端用系统字体）。
// 宿主只决定前进宽度和字形图像；折行、双向重排、光标和选区仍走本包的流程。没有登记
// 提供者时（原生后端）这里什么都不做。

///|
/// 宿主提供的一个字形。`font_id` 是负数，和已加载字体（从 0 编号）区分开；`font_id`、
/// `glyph_id` 原样进光栅化缓存键，`glyph_id` 只保留低 16 位。`advance` 以 em 为单位。
pub(all) struct ExternalGlyph {
  font_id : Int32
  glyph_id : Int32
  advance : Float
}

///|
/// 登记外部字形提供者。参数是一个字素簇、CSS 字重和是否斜体；返回 `None` 时保留原来的
/// 缺字字形。之前缓存的塑形结果丢弃。
pub fn FontSystem::set_external_glyphs(
  self : FontSystem,
  provider : (String, Int32, Bool) -> ExternalGlyph?,
) -> Unit {
  self.external_glyphs = Some(provider)
  self.shape_run_cache.clear()
}

///|
/// 一个字素簇在片段里的范围（绝对 UTF-16 偏移）和塑形结果的情况。
priv struct ExternalCluster {
  start : Int32
  mut end : Int32
  mut text : StringView
  mut missing : Bool
  /// 簇里有字形是 emoji 字体给的
  mut from_emoji_font : Bool
  /// 簇里的字形（例如连字）超出了簇的范围，不能整簇替换
  mut spills : Bool
}

///|
/// 把片段里缺字形的字素簇换成宿主字形：整簇一个字形，范围覆盖整簇。带 U+FE0F（要求
/// 按 emoji 显示）而字形不是 emoji 字体给的簇也换掉。外部字形沿用片段首选字体的上伸、
/// 下伸和装饰线度量，和同一行里自带字体的文字对齐一致。
fn apply_external_glyphs(
  font_system : FontSystem,
  provider : (String, Int32, Bool) -> ExternalGlyph?,
  text : String,
  run_start : Int32,
  glyphs : Array[ShapeGlyph],
  attrs_list : AttrsList,
  run_attrs : Attrs,
  has_spans : Bool,
  text_len : Int32,
  primary_font_id : Int32,
) -> Array[ShapeGlyph] {
  if !glyphs.iter().any(g => g.glyph_id == 0) && !text.contains_char('\u{FE0F}') {
    return glyphs
  }
  let clusters : Array[ExternalCluster] = []
  // 片段内偏移 -> 簇下标
  let cluster_at : Array[Int32] = Array::make(text.length(), 0)
  let mut offset = 0
  for cluster in @segmentation.graphemes(text[:]).iter() {
    let length = cluster.length()
    // 阿拉伯文的 لا 是必用连字：alef 并进前面 lam 的簇，整簇画
    let ligature = cluster.code_unit_at(0).to_int()
      is (0x0622 | 0x0623 | 0x0625 | 0x0627) &&
      clusters.length() > 0 &&
      text_letter_before(text, offset) == 0x0644
    for i in offset..<(offset + length) {
      cluster_at[i] = clusters.length() - (if ligature { 1 } else { 0 })
    }
    if ligature {
      let last = clusters[clusters.length() - 1]
      last.end = run_start + offset + length
      last.text = text[:].clamped_view(
        start=last.start - run_start,
        end=offset + length,
      )
    } else {
      clusters.push({
        start: run_start + offset,
        end: run_start + offset + length,
        text: cluster,
        missing: false,
        from_emoji_font: false,
        spills: false,
      })
    }
    offset += length
  }
  for g in glyphs {
    let cluster = clusters[cluster_at[g.start - run_start]]
    if g.glyph_id == 0 {
      cluster.missing = true
    } else if font_system.get_font_entry(g.font_id) is Some(entry) &&
      !entry.not_emoji {
      cluster.from_emoji_font = true
    }
    if g.end > cluster.end {
      cluster.spills = true
    }
  }
  let primary = font_system.get_font_entry(primary_font_id)
  let out : Array[ShapeGlyph] = Array(capacity=glyphs.length())
  // 每个簇只问一次：0 还没问过，1 用原字形，2 已经换成外部字形
  let state : Array[Int32] = Array::make(clusters.length(), 0)
  for g in glyphs {
    let index = cluster_at[g.start - run_start]
    if state[index] == 2 {
      continue
    }
    if state[index] == 0 {
      let cluster = clusters[index]
      state[index] = 1
      let wanted = !cluster.spills &&
        (
          cluster.missing ||
          (cluster.text.contains_char('\u{FE0F}') && !cluster.from_emoji_font)
        )
      if wanted {
        let attrs = if has_spans {
          attrs_for_position(attrs_list, cluster.start, text_len)
        } else {
          run_attrs
        }
        if provider(
            joined_cluster(
              text,
              cluster.start - run_start,
              cluster.end - run_start,
            ),
            attrs.weight_value().value(),
            attrs.style_value() is Italic,
          )
          is Some(external) {
          state[index] = 2
          let (ascent, descent, underline_metrics, strikethrough_metrics) = match
            primary {
            Some(entry) =>
              (
                entry.shape_metrics.ascent,
                entry.shape_metrics.descent,
                entry.shape_metrics.underline,
                entry.shape_metrics.strikethrough,
              )
            None =>
              (
                g.ascent,
                g.descent,
                g.underline_metrics,
                g.strikethrough_metrics,
              )
          }
          out.push({
            ..g,
            start: cluster.start,
            end: cluster.end,
            x_advance: external.advance + attrs_letter_spacing(attrs),
            y_advance: 0.0F,
            x_offset: 0.0F,
            y_offset: 0.0F,
            ascent,
            descent,
            underline_metrics,
            strikethrough_metrics,
            font_id: external.font_id,
            glyph_id: external.glyph_id,
          })
          continue
        }
      }
    }
    out.push(g)
  }
  out
}

///|
/// 阿拉伯字母的连写类别（Unicode ArabicShaping，U+0620–U+06FF）。
priv enum Joining {
  /// 两侧都能连
  Dual
  /// 只和前一个字母连
  Right
  /// 附加符号：判断连写时跳过
  Transparent
  /// 不连
  Isolated
}

///|
fn joining(code : Int32) -> Joining {
  match code {
    0x200D | 0x0640 => Dual
    0x0610..<=0x061A
    | 0x064B..<=0x065F
    | 0x0670
    | 0x06D6..<=0x06DC
    | 0x06DF..<=0x06E4
    | 0x06E7
    | 0x06E8
    | 0x06EA..<=0x06ED => Transparent
    0x0622..<=0x0625
    | 0x0627
    | 0x0629
    | 0x062F..<=0x0632
    | 0x0648
    | 0x0671..<=0x0673
    | 0x0675..<=0x0677
    | 0x0688..<=0x0699
    | 0x06C0
    | 0x06C3..<=0x06CB
    | 0x06CD
    | 0x06CF
    | 0x06D2
    | 0x06D3
    | 0x06D5
    | 0x06EE
    | 0x06EF => Right
    0x0620
    | 0x0626
    | 0x0628
    | 0x062A..<=0x062E
    | 0x0633..<=0x063F
    | 0x0641..<=0x0647
    | 0x0649
    | 0x064A
    | 0x066E
    | 0x066F
    | 0x0678..<=0x0687
    | 0x069A..<=0x06BF
    | 0x06C1
    | 0x06C2
    | 0x06CC
    | 0x06CE
    | 0x06D0
    | 0x06D1
    | 0x06FA..<=0x06FC
    | 0x06FF => Dual
    _ => Isolated
  }
}

///|
/// `text` 里 `index` 之前最近的非附加符号码元，没有时为 0。
fn text_letter_before(text : String, index : Int32) -> Int32 {
  let mut i = index - 1
  while i >= 0 {
    let code = text.code_unit_at(i).to_int()
    if !(joining(code) is Transparent) {
      return code
    }
    i -= 1
  }
  0
}

///|
/// 一簇交给宿主时实际要画的串。宿主逐簇画，看不到左右邻字：阿拉伯字母按连写规则在要连
/// 的一侧补零宽连接符，浏览器据此画出词首、词中、词尾形。其他文字原样返回。`start`、
/// `end` 是簇在 `text` 里的范围。
fn joined_cluster(text : String, start : Int32, end : Int32) -> String {
  let cluster = text[:].clamped_view(start~, end~).to_owned()
  let first = joining(cluster.code_unit_at(0).to_int())
  if !(first is (Dual | Right)) {
    return cluster
  }
  let join_prev = joining(text_letter_before(text, start)) is Dual
  let mut next = end
  while next < text.length() &&
        joining(text.code_unit_at(next).to_int()) is Transparent {
    next += 1
  }
  let join_next = joining(text_letter_before(cluster, cluster.length())) is Dual &&
    next < text.length() &&
    joining(text.code_unit_at(next).to_int()) is (Dual | Right)
  let zwj = "\u{200D}"
  (if join_prev { zwj } else { "" }) +
  cluster +
  (if join_next { zwj } else { "" })
}
