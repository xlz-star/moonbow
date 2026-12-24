// 读屏用的隐藏 DOM 语义镜像。
//
// 画布上的内容读屏看不见，框架在读屏启用后生成语义树（AccessKit 的 `TreeUpdate`，JSON
// 格式见 docs/accessibility.md），这里把它镜像成一棵 DOM：每个节点一个元素，带上
// role、aria-* 属性、名字和位置；读屏对元素的操作（激活、聚焦、增减）转成
// `ActionRequest` 回到框架。镜像元素透明、不拦截鼠标，只供辅助技术使用。
// 各属性的对应关系见 docs/host-web.md。

import { INPUT_LABEL } from "./moonbow.js";

// AccessKit 的角色（JSON 里是驼峰名，比较时统一小写）到 ARIA 角色。没有列出的当普通容器。
const ROLES = {
  alert: "alert",
  alertdialog: "alertdialog",
  application: "application",
  article: "article",
  banner: "banner",
  blockquote: "blockquote",
  button: "button",
  caption: "caption",
  cell: "cell",
  checkbox: "checkbox",
  code: "code",
  columnheader: "columnheader",
  combobox: "combobox",
  complementary: "complementary",
  contentinfo: "contentinfo",
  defaultbutton: "button",
  definition: "definition",
  dialog: "dialog",
  disclosuretriangle: "button",
  document: "document",
  editablecombobox: "combobox",
  emailinput: "textbox",
  feed: "feed",
  figure: "figure",
  footer: "contentinfo",
  form: "form",
  grid: "grid",
  gridcell: "gridcell",
  group: "group",
  header: "banner",
  heading: "heading",
  image: "img",
  link: "link",
  list: "list",
  listbox: "listbox",
  listboxoption: "option",
  listgrid: "grid",
  listitem: "listitem",
  log: "log",
  main: "main",
  marquee: "marquee",
  math: "math",
  menu: "menu",
  menubar: "menubar",
  menuitem: "menuitem",
  menuitemcheckbox: "menuitemcheckbox",
  menuitemradio: "menuitemradio",
  menulistoption: "option",
  menulistpopup: "menu",
  meter: "meter",
  multilinetextinput: "textbox",
  navigation: "navigation",
  note: "note",
  numberinput: "spinbutton",
  paragraph: "paragraph",
  passwordinput: "textbox",
  phonenumberinput: "textbox",
  progressindicator: "progressbar",
  radiobutton: "radio",
  radiogroup: "radiogroup",
  region: "region",
  row: "row",
  rowgroup: "rowgroup",
  rowheader: "rowheader",
  scrollbar: "scrollbar",
  scrollview: "region",
  search: "search",
  searchinput: "searchbox",
  slider: "slider",
  spinbutton: "spinbutton",
  splitter: "separator",
  status: "status",
  switch: "switch",
  tab: "tab",
  table: "table",
  tablist: "tablist",
  tabpanel: "tabpanel",
  term: "term",
  textinput: "textbox",
  timer: "timer",
  toolbar: "toolbar",
  tooltip: "tooltip",
  tree: "tree",
  treegrid: "treegrid",
  treeitem: "treeitem",
  urlinput: "textbox",
  window: "application",
};

// AccessKit `Node.flags` 的位
const FLAG = {
  hidden: 1 << 0,
  multiselectable: 1 << 1,
  required: 1 << 2,
  busy: 1 << 4,
  liveAtomic: 1 << 5,
  modal: 1 << 6,
  readOnly: 1 << 8,
  disabled: 1 << 9,
};

// `Node.actions` 的位（`Action::index`）
const ACTION = { decrement: 1 << 6, increment: 1 << 7 };

// 带数值的角色：`value` 是数值的文字说法（aria-valuetext），不作为元素内容
const RANGE_ROLES = new Set(["slider", "spinbutton", "progressbar", "meter", "scrollbar", "separator"]);
// 读屏能直接增减（或按 ARIA 约定用方向键调节）的角色；其他角色上的增减动作另外给按钮
const STEPPABLE_ROLES = new Set(["slider", "spinbutton", "scrollbar", "separator"]);
// 内容变化要播报的角色（隐含 aria-live）
const LIVE_ROLES = new Set(["status", "alert", "log"]);

const STEP_LABELS = (globalThis.navigator?.language ?? "").startsWith("zh")
  ? { increment: "增加", decrement: "减少" }
  : { increment: "Increase", decrement: "Decrease" };

const ELEMENT_ID = "moonbow-a11y-";
// 软键盘按输入框里已有的文字改写单词，内容放进隐藏输入框会被当成要替换的词，所以触屏上不放
const SOFT_KEYBOARD = globalThis.matchMedia?.("(pointer: coarse)").matches ?? false;

/**
 * 解析 `TreeUpdate` 的 JSON：超出安全整数范围的整数（节点编号）保留成十进制字符串，
 * 不丢精度。`JSON.parse` 的 reviver 能读到数字的原文（`context.source`）。
 */
export function parseTree(text) {
  return JSON.parse(text, (key, value, context) =>
    typeof value === "number" && Number.isInteger(value) && !Number.isSafeInteger(value) && context?.source
      ? context.source
      : value,
  );
}

/** 节点对应的 ARIA 属性（含 role）；值为 `undefined` 的属性要去掉。 */
export function ariaAttributes(node) {
  const props = node.properties ?? {};
  const flags = node.flags ?? 0;
  const kind = String(node.role ?? "genericContainer").toLowerCase();
  // `Label` 的文字放在 value 里，没有单独的名字
  const label = kind === "label" ? undefined : props.label;
  // 没有角色的元素不允许带名字，给它 group
  const role = ROLES[kind] ?? (label ? "group" : undefined);
  const flag = (bit) => (flags & bit ? "true" : undefined);
  const bool = (value) => (value === undefined ? undefined : String(value));
  // AccessKit 的行列下标从 0 起，ARIA 从 1 起
  const oneBased = (value) => (value === undefined ? undefined : value + 1);
  const refs = (ids) => (ids?.length ? ids.map((id) => ELEMENT_ID + id).join(" ") : undefined);
  const description = [props.description, props.tooltip].filter(Boolean).join("\n");
  const attrs = {
    role,
    "aria-label": label,
    "aria-labelledby": refs(props.labelledBy),
    "aria-description": description || undefined,
    "aria-describedby": refs(props.describedBy),
    "aria-errormessage": refs(props.errorMessage === undefined ? undefined : [props.errorMessage]),
    "aria-controls": refs(props.controls),
    "aria-roledescription": props.roleDescription,
    "aria-placeholder": props.placeholder,
    "aria-keyshortcuts": props.keyboardShortcut,
    "aria-current": props.ariaCurrent === "false" ? undefined : props.ariaCurrent,
    "aria-haspopup": props.hasPopup,
    "aria-expanded": bool(props.expanded),
    "aria-selected": bool(props.selected),
    "aria-level": props.level,
    "aria-posinset": props.positionInSet,
    "aria-setsize": props.sizeOfSet,
    "aria-orientation": props.orientation,
    "aria-sort": props.sortDirection,
    "aria-rowcount": props.rowCount,
    "aria-colcount": props.columnCount,
    "aria-rowindex": oneBased(props.rowIndex),
    "aria-colindex": oneBased(props.columnIndex),
    "aria-rowspan": props.rowSpan,
    "aria-colspan": props.columnSpan,
    "aria-invalid": props.invalid,
    "aria-live": props.live,
    "aria-atomic": flag(FLAG.liveAtomic),
    "aria-multiselectable": flag(FLAG.multiselectable),
    "aria-required": flag(FLAG.required),
    "aria-busy": flag(FLAG.busy),
    "aria-modal": flag(FLAG.modal),
    "aria-readonly": flag(FLAG.readOnly),
    "aria-disabled": flag(FLAG.disabled),
    "aria-hidden": flag(FLAG.hidden),
    "aria-pressed": role === "button" ? props.toggled : undefined,
    "aria-checked": role === "button" ? undefined : props.toggled,
    "aria-valuenow": props.numericValue,
    "aria-valuemin": props.minNumericValue,
    "aria-valuemax": props.maxNumericValue,
    "aria-valuetext": RANGE_ROLES.has(role) ? props.value : undefined,
  };
  return attrs;
}

/** 隐藏输入框照抄的属性：角色和数值来自 `<textarea>` 本身，占位文字用原生属性。 */
function inputAttributes(attrs) {
  const out = {};
  for (const [name, value] of Object.entries(attrs)) {
    if (name === "role" || name === "aria-hidden" || name.startsWith("aria-value")) continue;
    out[name === "aria-placeholder" ? "placeholder" : name] = value;
  }
  return out;
}

/** 把 `el` 上次设的属性 `previous` 换成 `attrs`，返回这次设的属性名。 */
function replaceAttributes(el, previous, attrs) {
  for (const name of previous) {
    if (attrs[name] === undefined) el.removeAttribute(name);
  }
  const names = [];
  for (const [name, value] of Object.entries(attrs)) {
    if (value === undefined) continue;
    names.push(name);
    // 值没变就不写：实时区域里重写属性会引起重读
    if (el.getAttribute(name) !== String(value)) el.setAttribute(name, value);
  }
  return names;
}

/** 第 `index` 个字形簇在 `text` 里的 UTF-16 偏移；`lengths` 是各个簇的 UTF-8 字节数。 */
function utf16Offset(text, lengths, index) {
  let bytes = 0;
  for (let i = 0; i < index && i < lengths.length; i++) bytes += lengths[i];
  let offset = 0;
  for (const char of text) {
    if (bytes <= 0) break;
    const code = char.codePointAt(0);
    bytes -= code < 0x80 ? 1 : code < 0x800 ? 2 : code < 0x10000 ? 3 : 4;
    offset += char.length;
  }
  return offset;
}

export class A11yMirror {
  constructor(host) {
    this.host = host;
    this.canvas = host.canvas;
    this.nodes = new Map();
    this.treeId = "00000000-0000-0000-0000-000000000000";
    this.rootId = null;
    // 框架里的焦点节点
    this.focused = null;
    // 上次写到隐藏输入框上的属性名；`aria-label` 是它自带的默认名字
    this.inputAttrs = ["aria-label"];
    this.root = document.createElement("div");
    this.root.dataset.moonbow = "a11y";
    this.root.setAttribute("role", "application");
    this.root.setAttribute("aria-label", document.title || "Moonbow");
    Object.assign(this.root.style, {
      position: "fixed",
      pointerEvents: "none",
      overflow: "clip",
      opacity: "0.01",
      zIndex: "-1",
    });
    this.live = {};
    for (const mode of ["polite", "assertive"]) {
      const region = document.createElement("div");
      region.setAttribute("aria-live", mode);
      region.setAttribute("aria-atomic", "true");
      region.setAttribute("role", mode === "assertive" ? "alert" : "status");
      Object.assign(region.style, { position: "fixed", left: "-10000px", width: "1px", height: "1px", overflow: "hidden" });
      document.body.appendChild(region);
      this.live[mode] = region;
    }
    this.canvas.parentNode.insertBefore(this.root, this.canvas.nextSibling);
    this.root.addEventListener("click", (e) => this.onClick(e));
    this.root.addEventListener("keydown", (e) => this.onKey(e));
    this.root.addEventListener("keyup", (e) => this.host.onKeyUp(e));
    this.root.addEventListener("focusin", (e) => this.onFocus(e));
    this.placeRoot();
    new ResizeObserver(() => this.placeRoot()).observe(this.canvas);
    window.addEventListener("scroll", () => this.placeRoot(), { passive: true });
  }

  placeRoot() {
    const rect = this.canvas.getBoundingClientRect();
    Object.assign(this.root.style, {
      left: `${rect.left}px`,
      top: `${rect.top}px`,
      width: `${rect.width}px`,
      height: `${rect.height}px`,
    });
  }

  element(id) {
    id = String(id);
    let entry = this.nodes.get(id);
    if (!entry) {
      const el = document.createElement("div");
      el.id = ELEMENT_ID + id;
      el.dataset.node = id;
      el.tabIndex = -1;
      Object.assign(el.style, {
        position: "absolute",
        pointerEvents: "auto",
        // 用 `clip` 不用 `hidden`：后者在浏览器聚焦或“滚动到可见”时会滚动，位置就和画面错开
        overflow: "clip",
        fontSize: "1px",
        margin: "0",
        padding: "0",
        border: "0",
        background: "transparent",
      });
      entry = { el, parent: null, bounds: null, children: [], text: "", steps: [], buttons: {}, attrs: [] };
      this.nodes.set(id, entry);
    }
    return entry;
  }

  /** 应用一份 `TreeUpdate`：整棵树或只有变化的节点，以及新的焦点。 */
  update(update) {
    this.last = update;
    this.treeId = update.treeId ?? this.treeId;
    if (update.tree?.root !== undefined) this.rootId = String(update.tree.root);
    for (const [id, node] of update.nodes ?? []) this.applyNode(id, node);
    // 子节点的顺序和归属以父节点的 children 为准
    for (const [id] of update.nodes ?? []) this.applyContent(this.nodes.get(String(id)));
    if (this.rootId !== null && this.nodes.has(this.rootId)) {
      const rootEl = this.nodes.get(this.rootId).el;
      if (rootEl.parentNode !== this.root) this.root.replaceChildren(rootEl);
      Object.assign(rootEl.style, { left: "0", top: "0", width: "100%", height: "100%" });
      this.prune();
    }
    this.focused = String(update.focus);
    this.describeInput();
    // 输入法开关在这次更新之后、同一帧里才同步，等它定下来再移动浏览器焦点
    queueMicrotask(() => this.syncFocus());
  }

  // 丢掉从根走不到的节点：语义树的更新只从父节点的 children 里去掉它们
  prune() {
    const reachable = new Set();
    const pending = [this.rootId];
    while (pending.length > 0) {
      const id = pending.pop();
      reachable.add(id);
      for (const child of this.nodes.get(id)?.children ?? []) pending.push(String(child));
    }
    for (const id of this.nodes.keys()) {
      if (!reachable.has(id)) this.nodes.delete(id);
    }
  }

  applyNode(id, node) {
    const entry = this.element(id);
    const { el } = entry;
    const props = node.properties ?? {};
    const attrs = ariaAttributes(node);
    entry.attrs = replaceAttributes(el, entry.attrs, attrs);
    entry.aria = attrs;
    entry.value = String(props.value ?? "");
    entry.selection = props.textSelection;
    entry.lengths = props.characterLengths;
    entry.children = props.children ?? [];
    const isLabel = String(node.role).toLowerCase() === "label";
    // 实时区域靠内容变化播报，名字放在 aria-label 里读屏不会重读
    const live = attrs["aria-live"] !== undefined || LIVE_ROLES.has(attrs.role);
    const content = isLabel
      ? (props.value ?? props.label)
      : RANGE_ROLES.has(attrs.role)
        ? undefined
        : (props.value ?? (live ? props.label : undefined));
    entry.text = String(content ?? "");
    const actions = node.actions ?? 0;
    entry.steps = STEPPABLE_ROLES.has(attrs.role)
      ? []
      : ["increment", "decrement"].filter((step) => actions & ACTION[step]);
    entry.bounds = props.bounds;
  }

  /** 节点边界是窗口坐标，镜像元素一层套一层，`left`、`top` 从父元素算起，要减去父节点的原点。 */
  place(entry) {
    const { el, bounds, parent } = entry;
    if (!bounds) return;
    Object.assign(el.style, {
      left: `${bounds.x0 - (parent?.bounds?.x0 ?? 0)}px`,
      top: `${bounds.y0 - (parent?.bounds?.y0 ?? 0)}px`,
      width: `${Math.max(0, bounds.x1 - bounds.x0)}px`,
      height: `${Math.max(0, bounds.y1 - bounds.y0)}px`,
    });
  }

  stepButton(entry, step) {
    let button = entry.buttons[step];
    if (!button) {
      button = document.createElement("button");
      button.type = "button";
      button.tabIndex = -1;
      button.dataset.step = step;
      button.setAttribute("aria-label", STEP_LABELS[step]);
      button.style.pointerEvents = "auto";
      entry.buttons[step] = button;
    }
    return button;
  }

  applyContent(entry) {
    if (!entry) return;
    const children = entry.children.map((child) => this.element(child));
    // 父节点动了，没有变化的子节点也要重新定位
    this.place(entry);
    for (const child of children) {
      child.parent = entry;
      this.place(child);
    }
    const wanted = children.map((child) => child.el);
    for (const step of entry.steps) wanted.push(this.stepButton(entry, step));
    const { el } = entry;
    if (wanted.length === 0) {
      if (el.childElementCount > 0 || el.textContent !== entry.text) el.textContent = entry.text;
    } else if (el.childNodes.length !== wanted.length || wanted.some((child, i) => el.childNodes[i] !== child)) {
      el.replaceChildren(...wanted);
    }
  }

  /** 浏览器焦点跟着框架的焦点走。编辑文字时焦点在隐藏输入框上，输入法要靠它。 */
  syncFocus() {
    const entry = this.nodes.get(this.focused);
    if (!entry || this.focused === this.rootId) return;
    const target = this.host.imeEnabled ? this.host.textarea : entry.el;
    // 收起的软键盘不随语义树更新弹回来
    if (target === this.host.textarea && this.host.keyboardDismissed) return;
    if (document.activeElement !== target) target.focus({ preventScroll: true });
  }

  /** 正在编辑的文本框的语义要出现在隐藏输入框上，读屏的焦点在那里。 */
  describeInput() {
    const entry = this.nodes.get(this.focused);
    const attrs = entry?.selection ? inputAttributes(entry.aria) : { "aria-label": INPUT_LABEL };
    this.inputAttrs = replaceAttributes(this.host.ensureTextarea(), this.inputAttrs, attrs);
    this.syncInput();
  }

  /** 隐藏输入框里放不放正在编辑的内容。 */
  get mirrorsText() {
    return !SOFT_KEYBOARD;
  }

  /** 把正在编辑的内容和选区写进隐藏输入框。组字时里面有浏览器的预编辑文字，不能动。 */
  syncInput() {
    const { textarea: area, composing } = this.host;
    if (!this.mirrorsText || !area || composing) return;
    const { value = "", selection } = this.nodes.get(this.focused) ?? {};
    const text = selection ? value : "";
    if (area.value !== text) area.value = text;
    if (!selection) return;
    const lengths = this.nodes.get(String(selection.focus.node))?.lengths ?? [];
    const anchor = utf16Offset(text, lengths, selection.anchor.characterIndex);
    const focus = utf16Offset(text, lengths, selection.focus.characterIndex);
    const start = Math.min(anchor, focus);
    const end = Math.max(anchor, focus);
    if (area.selectionStart !== start || area.selectionEnd !== end) {
      area.setSelectionRange(start, end, focus < anchor ? "backward" : "forward");
    }
  }

  nodeId(target) {
    const el = target.closest?.("[data-node]");
    return el ? el.dataset.node : null;
  }

  /**
   * 节点编号是 64 位整数，超出 JS 数字的精度，所以编号一直用十进制字符串保存和传递
   * （请求里的 `node`），框架一侧再转回整数。
   */
  request(action, id, data) {
    // 读屏的操作和轻点一样，可以把收起的软键盘带回来
    this.host.keyboardDismissed = false;
    const tail = data === undefined ? "" : `,"data":${JSON.stringify(data)}`;
    return this.host.a11yAction(
      `{"action":${JSON.stringify(action)},"node":${JSON.stringify(id)}${tail}}`,
    );
  }

  onClick(e) {
    const id = this.nodeId(e.target);
    if (id !== null) this.request(e.target.dataset.step ?? "click", id);
  }

  onKey(e) {
    const id = this.nodeId(e.target);
    if (id === null) return;
    if (e.key === "Enter" || e.key === " ") {
      e.preventDefault();
      this.request(e.target.dataset.step ?? "click", id);
      return;
    }
    const step =
      e.key === "ArrowUp" || e.key === "ArrowRight"
        ? "increment"
        : e.key === "ArrowDown" || e.key === "ArrowLeft"
          ? "decrement"
          : null;
    // 可调节的角色：方向键直接调这个节点（浏览器把读屏的增减合成为方向键）
    if (step && STEPPABLE_ROLES.has(e.target.getAttribute("role")) && this.request(step, id)) {
      e.preventDefault();
      return;
    }
    // 其他按键交给框架处理（Tab 切换焦点、Escape 关闭弹层、列表和页签里的方向键等）
    if (!this.host.onKeyDown(e) && step && this.request(step, id)) e.preventDefault();
  }

  onFocus(e) {
    const id = this.nodeId(e.target);
    if (id === null) return;
    if (id !== this.focused) this.request("focus", id);
    // 读屏把焦点放到已经在编辑的文本框上：框架没有变化，直接交给隐藏输入框，输入法才能用
    else if (this.host.imeEnabled) {
      this.host.keyboardDismissed = false;
      this.syncFocus();
    }
  }

  announce(text, assertive) {
    const region = this.live[assertive ? "assertive" : "polite"];
    region.textContent = "";
    // 先清空再设置，同样的公告也会被重新朗读
    setTimeout(() => {
      region.textContent = text;
    }, 30);
  }
}
