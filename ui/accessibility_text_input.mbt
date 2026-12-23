// 文本框的无障碍语义：值、选区、占位文字，以及读屏设值、改选区的动作。
//
// 密码框把圆点（`PasswordMask`）当作值和选区的坐标系，原文不进语义树，也不进
// 任何节点属性。

///|
fn TextInput::a11y_role(self : TextInput) -> Role {
  match self.keyboard.keyboard_type {
    Password => PasswordInput
    Email => EmailInput
    Url => UrlInput
    Number | Decimal => NumberInput
    Text => if self.multiline { MultilineTextInput } else { TextInput }
  }
}

///|
/// 把本输入框的语义挂到它的根元素 `root` 上，每次渲染时调用。
fn TextInput::describe_for_accessibility(
  self : TextInput,
  root : Div,
  cx : Context[TextInput],
) -> Unit {
  let (text, start, end) = match self.mask {
    Some(mask) =>
      (
        mask.text,
        self.display_index(self.selected.0, start=true),
        self.display_index(self.selected.1),
      )
    None =>
      if self.keyboard.keyboard_type is Password {
        // 密码框没有内容时没有遮罩，值就是空的
        ("", 0, 0)
      } else {
        (self.content, self.selected.0, self.selected.1)
      }
  }
  let (anchor, focus) = if self.reversed { (end, start) } else { (start, end) }
  root.a11y_role(self.a11y_role()) |> ignore
  let props = root.semantics().props
  props.text = Some({ text, anchor, focus, })
  if self.content.is_empty() && !self.placeholder.is_empty() {
    props.placeholder = Some(self.placeholder)
  }
  if self.a11y_label is Some(label) {
    props.label = Some(label)
  }
  if !self.a11y_labelled_by.is_empty() {
    props.labelled_by = self.a11y_labelled_by
  }
  // 读屏整体设值：和输入法提交一样走 `replace_text_in_range`，记撤销、通知观察者
  root
  .a11y_on_set_value(
    cx.listener((this : TextInput, text : String, _window, cx) => {
      this.replace_text_in_range(Some((0, this.content.length())), text, cx)
    }),
  )
  .a11y_on_action(
    ReplaceSelectedText,
    cx.listener((this : TextInput, request : ActionRequest, _window, cx) => {
      if request.data() is Some(Value(text)) {
        this.replace_text_in_range(None, text, cx)
      }
    }),
  )
  .a11y_on_action(
    SetTextSelection,
    cx.listener((this : TextInput, request : ActionRequest, _window, cx) => {
      guard request.data() is Some(SetTextSelection(selection)) else { return }
      let boundaries = grapheme_boundaries(this.content)
      let offset = (position : TextPosition) => {
        let index = position.character_index.clamp(
          min=0,
          max=boundaries.length() - 1,
        )
        boundaries[index]
      }
      let anchor = offset(selection.anchor)
      let focus = offset(selection.focus)
      this.selected = (anchor.min(focus), anchor.max(focus))
      this.reversed = focus < anchor
      this.changed(cx)
    }),
  )
  |> ignore
}

///|
/// 给自绘的文本区域（`kit/editor` 的 `Editor`）声明文本框语义，形状和 `TextInput` 一样：
/// 值、选区、占位文字，以及读屏设值、替换选中文字、改选区的动作。
///
/// `anchor`、`focus` 是 `text` 里的 UTF-16 偏移，`focus` 是光标所在的一端；占位文字只在
/// `text` 为空时报告。动作的处理和输入法提交走同一份编辑逻辑，由调用方登记：`on_set_value`
/// 整体替换，`on_replace_selection` 替换选中的文字，`on_select` 收到换算成 UTF-16 偏移的
/// 新选区（读屏给的是字形簇序号）。
pub fn Div::a11y_text_area(
  self : Div,
  text : String,
  anchor : Int32,
  focus : Int32,
  multiline~ : Bool = true,
  placeholder? : String,
  on_set_value~ : (String, Window, App) -> Unit,
  on_replace_selection~ : (String, Window, App) -> Unit,
  on_select~ : (Int32, Int32, Window, App) -> Unit,
) -> Div {
  self.a11y_role(if multiline { MultilineTextInput } else { TextInput })
  |> ignore
  let props = self.semantics().props
  props.text = Some({ text, anchor, focus, })
  if text.is_empty() && placeholder is Some(hint) && !hint.is_empty() {
    props.placeholder = Some(hint)
  }
  self
  .a11y_on_set_value(on_set_value)
  .a11y_on_action(ReplaceSelectedText, (request, window, app) => {
    if request.data() is Some(Value(value)) {
      on_replace_selection(value, window, app)
    }
  })
  .a11y_on_action(SetTextSelection, (request, window, app) => {
    guard request.data() is Some(SetTextSelection(selection)) else { return }
    let boundaries = grapheme_boundaries(text)
    let offset = (position : TextPosition) => {
      boundaries[position.character_index.clamp(
        min=0,
        max=boundaries.length() - 1,
      )]
    }
    on_select(offset(selection.anchor), offset(selection.focus), window, app)
  })
}
