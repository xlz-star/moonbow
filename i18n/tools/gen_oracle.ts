// 生成 i18n 对照测试数据 i18n/oracle_data_test.mbt：用 ICU（CLDR）的输出当期望值。
//
// 用法（在仓库根目录）：
//   deno run --allow-write=i18n i18n/tools/gen_oracle.ts
//
// 测试逻辑在 i18n/oracle_test.mbt，这里只产生数据。期望值来自 deno 自带的 ICU，换了
// ICU 版本数据可能变化（CLDR 每半年更新一次），重新运行后用 git diff 检查。

import process from "node:process";

const LOCALES = [
  "en", "en-GB", "zh", "zh-Hant", "zh-Hant-HK", "ja", "ko", "fr", "de", "es",
  "es-419", "pt", "pt-PT", "ru", "ar", "he", "en-IN", "hi",
];

// 复数规则覆盖的语言（比数据包里的语言多）
const PLURAL_LOCALES = [
  "en", "de", "nl", "sv", "fi", "it", "ca", "es", "fr", "pt", "pt-PT", "ru",
  "uk", "pl", "cs", "sk", "hr", "sr", "bs", "ro", "ar", "he", "tr", "hu", "el",
  "bg", "nb", "da", "hi", "bn", "fa", "zh", "ja", "ko", "vi", "th", "id", "ms",
];

const OUT = Deno.args[0] ?? "i18n";

// ---- MoonBit 字面量 ----

function lit(text: string): string {
  let out = '"';
  for (const ch of text) {
    const code = ch.codePointAt(0)!;
    if (ch === '"') out += '\\"';
    else if (ch === "\\") out += "\\\\";
    else if (ch === "\n") out += "\\n";
    else if (code < 0x20 || (code >= 0x7f && code <= 0xa0) || (code >= 0x2000 && code <= 0x206f) || code === 0x061c || code === 0xfeff) {
      out += `\\u{${code.toString(16)}}`;
    } else out += ch;
  }
  return out + '"';
}

const lines: string[] = [];
const emit = (text: string) => lines.push(text);

emit(`// 由 i18n/tools/gen_oracle.ts 生成，不要手改。期望值来自 ICU ${process.versions.icu}（CLDR）。\n`);

// ---- 复数 ----

const PLURAL_SAMPLES = [
  "0", "1", "2", "3", "4", "5", "6", "7", "10", "11", "12", "13", "14", "19", "20",
  "21", "22", "23", "24", "25", "100", "101", "102", "103", "111", "112", "113",
  "121", "1000", "1000000", "1000001", "2000000", "0.0", "0.5", "1.0", "1.5", "2.0",
  "2.5", "5.0", "10.0", "11.0", "21.0", "0.1", "1.1", "2.1", "0.01", "1.01",
];
const CODES: Record<string, string> = { zero: "z", one: "o", two: "t", few: "f", many: "m", other: "x" };

emit(`///|\nlet oracle_plural_samples : Array[String] = [${PLURAL_SAMPLES.map(lit).join(", ")}]\n`);
emit(`///|\n/// （语言, 类型, 每个样本的类别首字母：z o t f m x 对应 zero one two few many other）\nlet oracle_plurals : Array[(String, String, String)] = [`);
for (const tag of PLURAL_LOCALES) {
  for (const type of ["cardinal", "ordinal"] as const) {
    let codes = "";
    for (const sample of PLURAL_SAMPLES) {
      const decimals = sample.includes(".") ? sample.split(".")[1].length : 0;
      const rules = new Intl.PluralRules(tag, { type, minimumFractionDigits: decimals, maximumFractionDigits: decimals });
      codes += CODES[rules.select(Number(sample))];
    }
    emit(`  (${lit(tag)}, ${lit(type)}, ${lit(codes)}),`);
  }
}
emit("]\n");

// ---- 数字 ----

type NumberCase = { tag: string; spec: string; value: string; options: string; expected: string };
const numberCases: NumberCase[] = [];

const VALUES = [
  "0", "1", "-1", "12", "1234.5", "1234567.891", "-1234.5", "0.5", "0.125",
  "999999.9999", "12345678.9", "-0.001", "100", "0.256", "-0.5",
];
const ROUNDING_TIES = ["0.125", "0.135", "2.5", "3.5", "-2.5", "-3.5", "1.005", "0.5", "1.5"];

function numberOptions(opts: string): Intl.NumberFormatOptions {
  const o: Intl.NumberFormatOptions = {};
  for (const item of opts.split(",").filter((s) => s !== "")) {
    const [k, v] = item.split("=");
    if (k === "minf") o.minimumFractionDigits = Number(v);
    else if (k === "maxf") o.maximumFractionDigits = Number(v);
    else if (k === "minint") o.minimumIntegerDigits = Number(v);
    else if (k === "grouping") o.useGrouping = v === "true";
    else if (k === "sign") o.signDisplay = v === "exceptzero" ? "exceptZero" : (v as Intl.NumberFormatOptions["signDisplay"]);
    else if (k === "rounding") o.roundingMode = v as Intl.NumberFormatOptions["roundingMode"];
    else throw new Error(`未知选项 ${k}`);
  }
  return o;
}

// 规格：decimal、percent、currency:USD、currency:USD:narrowSymbol、currency:USD:code
function numberCase(tag: string, spec: string, value: string, options: string) {
  const o = numberOptions(options);
  const [style, code, display] = spec.split(":");
  if (style === "percent") o.style = "percent";
  if (style === "currency") {
    o.style = "currency";
    o.currency = code;
    if (display) o.currencyDisplay = display as Intl.NumberFormatOptions["currencyDisplay"];
  }
  // 用十进制文字格式化，避免 JS 数字的精度影响期望值
  const expected = new Intl.NumberFormat(tag, o).format(value as `${number}`);
  numberCases.push({ tag, spec, value, options, expected });
}

for (const tag of LOCALES) {
  for (const v of VALUES) numberCase(tag, "decimal", v, "");
  for (const v of ["1234.5", "1234567.891", "0.5", "12"]) {
    for (const opts of ["minf=2", "maxf=0", "maxf=1", "minf=3,maxf=3", "grouping=false", "minint=4", "sign=always", "sign=exceptzero", "sign=never"]) {
      numberCase(tag, "decimal", v, opts);
    }
  }
  for (const v of ["-1234.5", "-0.001", "0"]) {
    for (const opts of ["sign=always", "sign=exceptzero", "sign=negative", "sign=never"]) numberCase(tag, "decimal", v, opts);
  }
  for (const v of ["0.256", "1", "0.005", "-0.5", "12.5", "0", "1234.5"]) {
    numberCase(tag, "percent", v, "");
    numberCase(tag, "percent", v, "maxf=1");
  }
  for (const code of ["USD", "EUR", "JPY", "CNY", "CHF", "KWD", "KRW", "GBP", "SEK", "RUB", "BRL", "HKD"]) {
    for (const v of ["1234.5", "-1234.5", "0", "0.5", "1234567.891"]) numberCase(tag, `currency:${code}`, v, "");
  }
  for (const display of ["narrowSymbol", "code"]) {
    for (const code of ["USD", "CNY", "JPY", "EUR", "CAD"]) numberCase(tag, `currency:${code}:${display}`, "1234.5", "");
  }
}
// 舍入方式（只用英语，舍入与语言无关）
for (const mode of ["halfExpand", "halfEven", "trunc", "expand", "ceil", "floor"]) {
  for (const v of ROUNDING_TIES) {
    numberCase("en", "decimal", v, `maxf=0,rounding=${mode}`);
    numberCase("en", "decimal", v, `maxf=2,rounding=${mode}`);
  }
}
// 特殊数字系统：阿拉伯语的阿拉伯-印度数字
numberCase("ar-u-nu-arab", "decimal", "1234567.891", "");
numberCase("ar-u-nu-arab", "percent", "0.256", "");
numberCase("en-u-nu-arab", "decimal", "1234.5", "");
numberCase("en-u-nu-deva", "decimal", "1234.5", "");
numberCase("en-IN", "decimal", "12345678.9", "");
numberCase("hi", "decimal", "12345678.9", "");

emit(`///|\n/// （语言, 规格, 值, 选项, 期望）\nlet oracle_numbers : Array[(String, String, String, String, String)] = [`);
for (const c of numberCases) emit(`  (${lit(c.tag)}, ${lit(c.spec)}, ${lit(c.value)}, ${lit(c.options)}, ${lit(c.expected)}),`);
emit("]\n");

// ---- 日期 ----

type DateCase = { tag: string; kind: string; millis: number; offset: number; spec: string; expected: string };
const dateCases: DateCase[] = [];

const MOMENTS = [
  Date.UTC(2024, 2, 5, 7, 9, 8, 45), // 周二上午
  Date.UTC(2024, 11, 25, 17, 45, 30), // 周三傍晚
  Date.UTC(2024, 0, 1, 0, 0, 0), // 周一午夜
  Date.UTC(2023, 6, 9, 12, 30, 0), // 周日正午
];

const N = "numeric";
type Skeleton = Intl.DateTimeFormatOptions;
// 骨架 -> Intl 选项（和 gen_data.ts 里的常用骨架一致，再加几个要现场调整宽度、拼接的）
const SKELETONS: Record<string, Skeleton> = {
  y: { year: N },
  yM: { year: N, month: N },
  yMMM: { year: N, month: "short" },
  yMMMM: { year: N, month: "long" },
  yMd: { year: N, month: N, day: N },
  yMMMd: { year: N, month: "short", day: N },
  yMMMMd: { year: N, month: "long", day: N },
  yMEd: { year: N, month: N, day: N, weekday: "short" },
  yMMMEd: { year: N, month: "short", day: N, weekday: "short" },
  yMMMMEEEEd: { year: N, month: "long", day: N, weekday: "long" },
  M: { month: N },
  MMM: { month: "short" },
  MMMM: { month: "long" },
  d: { day: N },
  E: { weekday: "short" },
  EEEE: { weekday: "long" },
  Md: { month: N, day: N },
  MMMd: { month: "short", day: N },
  MMMMd: { month: "long", day: N },
  MEd: { month: N, day: N, weekday: "short" },
  MMMEd: { month: "short", day: N, weekday: "short" },
  MMMMEEEEd: { month: "long", day: N, weekday: "long" },
  h: { hour: N, hour12: true },
  H: { hour: N, hour12: false },
  hm: { hour: N, minute: "2-digit", hour12: true },
  Hm: { hour: N, minute: "2-digit", hour12: false },
  hms: { hour: N, minute: "2-digit", second: "2-digit", hour12: true },
  Hms: { hour: N, minute: "2-digit", second: "2-digit", hour12: false },
  jm: { hour: N, minute: "2-digit" },
  jms: { hour: N, minute: "2-digit", second: "2-digit" },
  ms: { minute: "2-digit", second: "2-digit" },
  // 日期加时间
  yMdjm: { year: N, month: N, day: N, hour: N, minute: "2-digit" },
  yMMMdjm: { year: N, month: "short", day: N, hour: N, minute: "2-digit" },
  yMMMMdjm: { year: N, month: "long", day: N, hour: N, minute: "2-digit" },
  yMMMMEEEEdjm: { year: N, month: "long", day: N, weekday: "long", hour: N, minute: "2-digit" },
  yMMMMdjms: { year: N, month: "long", day: N, hour: N, minute: "2-digit", second: "2-digit" },
  yMMMEdHm: { year: N, month: "short", day: N, weekday: "short", hour: N, minute: "2-digit", hour12: false },
  // 要调整宽度的（只改一个字段的宽度；同时改两个字段时 ICU 在并列最近的模式里怎么选取决于
  // 它内部的哈希顺序，没法复现，不测）
  yMMdd: { year: N, month: "2-digit", day: "2-digit" },
  yyMMdd: { year: "2-digit", month: "2-digit", day: "2-digit" },
  MMdd: { month: "2-digit", day: "2-digit" },
  hhmm: { hour: "2-digit", minute: "2-digit", hour12: true },
  HHmmss: { hour: "2-digit", minute: "2-digit", second: "2-digit", hour12: false },
};

function dateCase(tag: string, kind: string, millis: number, offset: number, spec: string, expected: string) {
  dateCases.push({ tag, kind, millis, offset, spec, expected });
}

const STYLES = ["full", "long", "medium", "short"] as const;
function zoneFor(offset: number): string {
  if (offset === 0) return "UTC";
  const hours = -offset / 60;
  return `Etc/GMT${hours >= 0 ? "+" : "-"}${Math.abs(hours)}`;
}

// 第一个时刻测全部骨架；其余时刻（午夜、正午、傍晚的 12 小时制边界）只测和小时、星期有关的
const EDGE_SKELETONS = ["yMd", "yMMMEd", "yMMMMEEEEd", "jm", "jms", "hm", "Hm", "h", "H", "ms", "yMMMMdjm", "yMMMdjm"];

for (const tag of LOCALES) {
  for (const millis of MOMENTS) {
    const date = new Date(millis);
    const first = millis === MOMENTS[0];
    // 偏移 0：骨架、日期样式、短时间样式；偏移 480：带时区的时间样式
    for (const [spec, opts] of Object.entries(SKELETONS)) {
      if (!first && !EDGE_SKELETONS.includes(spec)) continue;
      const expected = new Intl.DateTimeFormat(tag, { ...opts, timeZone: "UTC", calendar: "gregory" }).format(date);
      dateCase(tag, "skeleton", millis, 0, spec, expected);
    }
    for (const style of first ? STYLES : (["full", "short"] as const)) {
      dateCase(tag, "date", millis, 0, style, new Intl.DateTimeFormat(tag, { dateStyle: style, timeZone: "UTC", calendar: "gregory" }).format(date));
    }
    for (const style of ["medium", "short"] as const) {
      dateCase(tag, "time", millis, 0, style, new Intl.DateTimeFormat(tag, { timeStyle: style, timeZone: "UTC", calendar: "gregory" }).format(date));
    }
    for (const offset of first ? [480, -300] : [480]) {
      for (const style of first ? STYLES : (["short", "full"] as const)) {
        dateCase(tag, "time", millis, offset, style, new Intl.DateTimeFormat(tag, { timeStyle: style, timeZone: zoneFor(offset), calendar: "gregory" }).format(date));
      }
    }
    for (const ds of first ? STYLES : (["long"] as const)) {
      for (const ts of ["short", "medium"] as const) {
        dateCase(tag, "datetime", millis, 0, `${ds}/${ts}`, new Intl.DateTimeFormat(tag, { dateStyle: ds, timeStyle: ts, timeZone: "UTC", calendar: "gregory" }).format(date));
      }
    }
  }
}
emit(`///|\n/// （语言, 种类, 毫秒时间戳, 偏移分钟, 骨架或样式, 期望）\nlet oracle_dates : Array[(String, String, Int64, Int, String, String)] = [`);
for (const c of dateCases) emit(`  (${lit(c.tag)}, ${lit(c.kind)}, ${c.millis}L, ${c.offset}, ${lit(c.spec)}, ${lit(c.expected)}),`);
emit("]\n");

// ---- 相对时间 ----

type RelativeCase = { tag: string; unit: Intl.RelativeTimeFormatUnit; numeric: string; style: string; value: string; expected: string };
const relativeCases: RelativeCase[] = [];
const UNITS: Intl.RelativeTimeFormatUnit[] = ["second", "minute", "hour", "day", "week", "month", "quarter", "year"];
for (const tag of LOCALES) {
  for (const unit of UNITS) {
    for (const numeric of ["always", "auto"] as const) {
      const values = numeric === "always" ? ["-3", "-1", "0", "1", "2", "5", "21", "1.5", "1000000"] : ["-2", "-1", "0", "1", "2", "5"];
      for (const value of values) {
        const expected = new Intl.RelativeTimeFormat(tag, { numeric, style: "long" }).format(Number(value), unit);
        relativeCases.push({ tag, unit, numeric, style: "long", value, expected });
      }
    }
    for (const style of ["short", "narrow"] as const) {
      for (const value of ["-1", "2", "0"]) {
        const expected = new Intl.RelativeTimeFormat(tag, { numeric: "auto", style }).format(Number(value), unit);
        relativeCases.push({ tag, unit, numeric: "auto", style, value, expected });
      }
    }
  }
}
emit(`///|\n/// （语言, 单位, numeric, 风格, 值, 期望）\nlet oracle_relative : Array[(String, String, String, String, String, String)] = [`);
for (const c of relativeCases) emit(`  (${lit(c.tag)}, ${lit(c.unit)}, ${lit(c.numeric)}, ${lit(c.style)}, ${lit(c.value)}, ${lit(c.expected)}),`);
emit("]\n");

// ---- 列表 ----

const listCases: string[] = [];
const ITEM_SETS = [["A", "B"], ["A", "B", "C"], ["A", "B", "C", "D"], ["苹果", "香蕉", "樱桃"], ["a"]];
for (const tag of LOCALES) {
  for (const type of ["conjunction", "disjunction", "unit"] as const) {
    for (const style of ["long", "short", "narrow"] as const) {
      for (const items of ITEM_SETS) {
        const expected = new Intl.ListFormat(tag, { type, style }).format(items);
        listCases.push(`  (${lit(tag)}, ${lit(type)}, ${lit(style)}, [${items.map(lit).join(", ")}], ${lit(expected)}),`);
      }
    }
  }
}
// 西班牙语、希伯来语按下一个词调整连词
for (const [tag, words] of [
  ["es", ["Italia", "hierro", "hijo", "Isla", "hiato", "oso", "Hogar", "8", "11", "110", "12", "ocho", "hio", "hiu", "Iago"]],
  ["he", ["אחד", "12", "B", "שלושה"]],
] as const) {
  for (const type of ["conjunction", "disjunction"] as const) {
    for (const word of words) {
      const items = ["X", word];
      listCases.push(`  (${lit(tag)}, ${lit(type)}, "long", [${items.map(lit).join(", ")}], ${lit(new Intl.ListFormat(tag, { type }).format(items))}),`);
      const three = ["X", "Y", word];
      listCases.push(`  (${lit(tag)}, ${lit(type)}, "long", [${three.map(lit).join(", ")}], ${lit(new Intl.ListFormat(tag, { type }).format(three))}),`);
    }
  }
}
emit(`///|\n/// （语言, 类型, 风格, 项, 期望）\nlet oracle_lists : Array[(String, String, String, Array[String], String)] = [`);
for (const l of listCases) emit(l);
emit("]\n");

Deno.writeTextFileSync(`${OUT}/oracle_data_test.mbt`, lines.join("\n"));
console.log(`数字 ${numberCases.length}，日期 ${dateCases.length}，相对时间 ${relativeCases.length}，列表 ${listCases.length}`);
