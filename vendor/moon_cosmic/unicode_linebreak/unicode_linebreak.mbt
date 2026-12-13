// Copyright 2025 International Digital Economy Academy
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

///|
/// Subpackage for word/grapheme/linebreak segmentation.
fn is_ws(code : Int32) -> Bool {
  code == 32 || code == 9 || code == 10 || code == 13
}

///|
pub fn word_indices_whitespace(s : String) -> Array[(Int32, Int32)] {
  let ranges : Array[(Int32, Int32)] = []
  let len = s.length()
  let mut i = 0
  while i < len {
    while i < len && is_ws(s.code_unit_at(i).to_int()) {
      i = i + 1
    }
    if i >= len {
      break
    }
    let start = i
    while i < len && !is_ws(s.code_unit_at(i).to_int()) {
      i = i + 1
    }
    ranges.push((start, i))
  }
  ranges
}

///|
pub fn word_indices_uax29(s : String) -> Array[(Int32, Int32)] {
  let chars = s.to_array()
  if chars.length() == 0 {
    return []
  }
  let analyze = @moon_swash.analyze(chars.iter())
  analyze.set_break_strength(Normal)
  let offs : Array[Int32] = []
  let mut pos = 0
  for ch in chars {
    offs.push(pos)
    pos = pos + ch.utf16_len()
  }
  fn category_is_unicode_word_alnum(category : @moon_swash.Category) -> Bool {
    match category {
      CasedLetter
      | DecimalNumber
      | Letter
      | LetterNumber
      | LowercaseLetter
      | ModifierLetter
      | Number
      | OtherLetter
      | OtherNumber
      | TitlecaseLetter
      | UppercaseLetter => true
      _ => false
    }
  }
  fn segment_contains_word_like(
    chars : Array[Char],
    start_char_i : Int32,
    end_char_i : Int32,
  ) -> Bool {
    if end_char_i < start_char_i {
      return false
    }
    for i in start_char_i..<(end_char_i + 1) {
      let cat = @moon_swash.CharInfo::from_char(chars[i]).category()
      if category_is_unicode_word_alnum(cat) {
        return true
      }
    }
    false
  }
  let ranges : Array[(Int32, Int32)] = []
  let mut start_pos = 0
  let mut start_char_i = 0
  for i in 0..<chars.length() {
    match analyze.next() {
      None => break
      Some((_props, boundary)) =>
        match boundary {
          Word | Line | Mandatory => {
            let break_pos = offs[i]
            if break_pos > start_pos &&
              segment_contains_word_like(chars, start_char_i, i - 1) {
              ranges.push((start_pos, break_pos))
            }
            start_pos = break_pos
            start_char_i = i
          }
          None => ()
        }
    }
  }
  if pos > start_pos &&
    segment_contains_word_like(chars, start_char_i, chars.length() - 1) {
    ranges.push((start_pos, pos))
  }
  ranges
}

///|
pub(all) enum BreakOpportunity {
  Mandatory
  Allowed
  Prohibited
}

///|
pub fn is_ligature_guard_pair(left : Char, right : Char) -> Bool {
  (left == '|' && right == '>') ||
  (left == '!' && right == '=') ||
  (left == '-' && right == '>')
}

///|
const LB_ALLOWED_BREAK_BIT : Int32 = 0x80

///|
const LB_MANDATORY_BREAK_BIT : Int32 = 0x40

///|
const LB_STATE_MASK : Int32 = 0x3F

///|
const LB_ZWJ_CLASS : Int32 = 10

///|
const LB_OP_CLASS : Int32 = 21

///|
const LB_NU_CLASS : Int32 = 24

///|
const LB_AL_CLASS : Int32 = 29

///|
const LB_HL_CLASS : Int32 = 35

///|
const LB_EOT_CLASS : Int32 = 43

///|
const LB_SOT_STATE : Int32 = 44

///|
fn lb_class_index(ch : Char) -> Int32 {
  let cls = @moon_swash.CharInfo::from_char(ch).properties().line_break()
  match cls {
    BK => 0
    CR => 1
    LF => 2
    CM => 3
    NL => 4
    SG => 5
    WJ => 6
    ZW => 7
    GL => 8
    SP => 9
    ZWJ => LB_ZWJ_CLASS
    B2 => 11
    BA => 12
    BB => 13
    HY => 14
    CB => 15
    CL => 16
    CP => 17
    EX => 18
    IN => 19
    NS => 20
    OP => LB_OP_CLASS
    QU => 22
    IS => 23
    NU => LB_NU_CLASS
    PO => 25
    PR => 26
    SY => 27
    AI => 28
    AL => LB_AL_CLASS
    CJ => 30
    EB => 31
    EM => 32
    H2 => 33
    H3 => 34
    HL => LB_HL_CLASS
    ID => 36
    JL => 37
    JV => 38
    JT => 39
    RI => 40
    // Keep consistent with upstream unicode-linebreak tailoring:
    // SA is resolved as AL in default mode.
    SA => LB_AL_CLASS
    XX => 42
  }
}

///|
fn lb_push_break(
  out : Array[(Int32, BreakOpportunity)],
  chars : Array[Char],
  offs : Array[Int32],
  i : Int32,
  is_mandatory : Bool,
) -> Unit {
  if i < chars.length() &&
    i > 0 &&
    is_ligature_guard_pair(chars[i - 1], chars[i]) {
    return
  }
  let pos = offs[i]
  out.push((pos, if is_mandatory { Mandatory } else { Allowed }))
}

///|
/// Returns `(utf16_offset, break_opportunity)` pairs.
pub fn linebreaks(s : String) -> Array[(Int32, BreakOpportunity)] {
  let chars = s.to_array()
  if chars.length() == 0 {
    return [(0, Mandatory)]
  }
  let offs : Array[Int32] = []
  let mut pos = 0
  for ch in chars {
    offs.push(pos)
    pos = pos + ch.utf16_len()
  }
  offs.push(pos)
  let out : Array[(Int32, BreakOpportunity)] = []
  let mut state = LB_SOT_STATE
  let mut prev_is_zwj = false
  for i, ch in chars {
    let cls = lb_class_index(ch)
    let val = pair_table_value(state, cls)
    let is_mandatory = (val & LB_MANDATORY_BREAK_BIT) != 0
    // UAX #14 LB30 excludes East Asian opening punctuation. Use the
    // resolved state so intervening combining marks inherit the base class.
    let is_allowed = (val & LB_ALLOWED_BREAK_BIT) != 0 ||
      (
        cls == LB_OP_CLASS &&
        (state == LB_AL_CLASS || state == LB_HL_CLASS || state == LB_NU_CLASS) &&
        @ucd.east_asian_width(ch) is (F | W | H)
      )
    if is_allowed && (!prev_is_zwj || is_mandatory) {
      lb_push_break(out, chars, offs, i, is_mandatory)
    }
    state = val & LB_STATE_MASK
    prev_is_zwj = cls == LB_ZWJ_CLASS
  }
  let eot_val = pair_table_value(state, LB_EOT_CLASS)
  let eot_is_mandatory = (eot_val & LB_MANDATORY_BREAK_BIT) != 0
  let eot_is_allowed = (eot_val & LB_ALLOWED_BREAK_BIT) != 0
  if eot_is_allowed && (!prev_is_zwj || eot_is_mandatory) {
    lb_push_break(out, chars, offs, chars.length(), eot_is_mandatory)
  }
  if out.length() == 0 || out[out.length() - 1].0 != pos {
    out.push((s.length(), Mandatory))
  }
  out
}

///|
pub fn wrap_word_segments(s : String) -> Array[(Int32, Int32, Bool)] {
  let chars = s.to_array()
  if chars.length() == 0 {
    return []
  }

  let offs : Array[Int32] = []
  let lens : Array[Int32] = []
  let mut pos = 0
  for ch in chars {
    offs.push(pos)
    let len = ch.utf16_len()
    lens.push(len)
    pos = pos + len
  }
  fn emit_segment(
    out : Array[(Int32, Int32, Bool)],
    chars : Array[Char],
    offs : Array[Int32],
    lens : Array[Int32],
    start_char_i : Int32,
    end_char_i : Int32,
    start_word : Int32,
    end_pos : Int32,
  ) -> Unit {
    if end_pos <= start_word || end_char_i < start_char_i {
      return
    }
    let mut start_lb = end_pos
    let mut ws_start_i : Int32? = None
    let mut k = end_char_i
    while k >= start_char_i {
      if chars[k].is_whitespace() {
        start_lb = offs[k]
        ws_start_i = Some(k)
      } else {
        break
      }
      if k == 0 {
        break
      }
      k = k - 1
    }

    if start_word < start_lb {
      out.push((start_word, start_lb, false))
    }
    match ws_start_i {
      None => ()
      Some(i0) =>
        for i in i0..<(end_char_i + 1) {
          out.push((offs[i], offs[i] + lens[i], true))
        }
    }
  }

  let out : Array[(Int32, Int32, Bool)] = []
  let breaks = linebreaks(s)
  let mut start_char_i = 0
  let mut start_word = 0
  let mut break_i = 0
  for br in breaks {
    let end_pos = br.0
    while break_i < chars.length() && offs[break_i] < end_pos {
      break_i = break_i + 1
    }
    emit_segment(
      out,
      chars,
      offs,
      lens,
      start_char_i,
      break_i - 1,
      start_word,
      end_pos,
    )
    start_char_i = break_i
    start_word = end_pos
  }
  out
}

///|
pub fn grapheme_indices_uax29(s : String) -> Array[(Int32, Int32)] {
  let chars = s.to_array()
  if chars.length() == 0 {
    return []
  }
  let offs : Array[Int32] = []
  let lens : Array[Int32] = []
  let breaks : Array[@moon_swash.ClusterBreak] = []
  let pict : Array[Bool] = []
  let mut pos = 0
  for ch in chars {
    offs.push(pos)
    let len = ch.utf16_len()
    lens.push(len)
    let info = @moon_swash.CharInfo::from_char(ch)
    breaks.push(info.cluster_break())
    pict.push(info.properties().is_extended_pictographic())
    pos = pos + len
  }
  fn is_control(b : @moon_swash.ClusterBreak) -> Bool {
    match b {
      CN | CR | LF => true
      _ => false
    }
  }

  fn is_hangul_l(b : @moon_swash.ClusterBreak) -> Bool {
    match b {
      L => true
      _ => false
    }
  }

  fn is_hangul_v(b : @moon_swash.ClusterBreak) -> Bool {
    match b {
      V | LV => true
      _ => false
    }
  }

  fn is_hangul_t(b : @moon_swash.ClusterBreak) -> Bool {
    match b {
      T | LVT => true
      _ => false
    }
  }

  fn should_break(
    i : Int32,
    breaks : Array[@moon_swash.ClusterBreak],
    pict : Array[Bool],
  ) -> Bool {
    let prev = breaks[i - 1]
    let cur = breaks[i]

    // GB3
    if prev is CR && cur is LF {
      return false
    }
    // GB4/GB5
    if is_control(prev) || is_control(cur) {
      return true
    }
    // GB6
    if is_hangul_l(prev) {
      match cur {
        L | V | LV | LVT => return false
        _ => ()
      }
    }
    // GB7
    if is_hangul_v(prev) {
      match cur {
        V | T => return false
        _ => ()
      }
    }
    // GB8
    if is_hangul_t(prev) {
      if cur is T {
        return false
      }
    }

    // GB9/9a/9b
    match cur {
      EX | ZWJ | SM => return false
      _ => ()
    }
    if prev is PP {
      return false
    }

    // GB11 (simplified): Extended_Pictographic Extend* ZWJ x Extended_Pictographic
    if cur is XX && pict[i] && prev is ZWJ {
      let mut k = i - 2
      while k >= 0 && breaks[k] is EX {
        k = k - 1
      }
      if k >= 0 && pict[k] {
        return false
      }
    }

    // GB12/13: RI pairs
    if prev is RI && cur is RI {
      let mut count = 0
      let mut k = i - 1
      while k >= 0 && breaks[k] is RI {
        count = count + 1
        if k == 0 {
          break
        }
        k = k - 1
      }
      if count % 2 == 1 {
        return false
      }
    }
    true
  }

  let ranges : Array[(Int32, Int32)] = []
  let mut start = 0
  for i in 1..<chars.length() {
    if should_break(i, breaks, pict) {
      ranges.push((start, offs[i]))
      start = offs[i]
    }
  }
  ranges.push((start, offs[offs.length() - 1] + lens[lens.length() - 1]))
  ranges
}
