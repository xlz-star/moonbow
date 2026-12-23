// 生成 i18n 内置语言数据：从 deno 自带的 ICU（CLDR）取数据，写成 i18n/data_*.mbt。
//
// 用法（在仓库根目录）：
//   deno run --allow-write=i18n i18n/tools/gen_data.ts
//
// 数据来自 Unicode CLDR（通过 V8 的 `Intl`），许可见 https://www.unicode.org/license.txt。
// 想加语言：在 LOCALES 里加标签，重新运行，再把新标签加进复数规则表（i18n/plural_data.mbt）。
// 想用别的 CLDR 版本：换一个带不同 ICU 的 deno 重新运行即可，输出是确定的。

const LOCALES = [
  "en",
  "en-GB",
  "zh",
  "zh-Hant",
  "zh-Hant-HK",
  "ja",
  "ko",
  "fr",
  "de",
  "es",
  "es-419",
  "pt",
  "pt-PT",
  "ru",
  "ar",
  "he",
  "en-IN",
  "hi",
];

const CURRENCIES = [
  "USD", "EUR", "GBP", "JPY", "CNY", "KRW", "HKD", "TWD", "CAD", "AUD", "NZD",
  "CHF", "SEK", "NOK", "DKK", "RUB", "INR", "BRL", "MXN", "SGD", "THB", "VND",
  "IDR", "TRY", "ILS", "AED", "SAR", "PLN", "CZK", "ZAR", "EGP", "KWD", "BHD",
  "QAR", "PHP", "MYR", "COP", "ARS", "CLP", "UAH", "HUF", "RON", "PKR", "NGN",
  "KZT", "BDT",
];

const UNITS: Intl.RelativeTimeFormatUnit[] = [
  "second", "minute", "hour", "day", "week", "month", "quarter", "year",
];
const STYLES: Intl.RelativeTimeFormatStyle[] = ["long", "short", "narrow"];
const LIST_TYPES: Intl.ListFormatOptions["type"][] = ["conjunction", "disjunction", "unit"];
const NAME_WIDTHS = ["long", "short", "narrow"] as const;
type NameWidth = (typeof NAME_WIDTHS)[number];
const DATE_STYLES = ["full", "long", "medium", "short"] as const;

import process from "node:process";

const OUT = Deno.args[0] ?? "i18n";
const ICU_VERSION = process.versions.icu;

type Part = { type: string; value: string };

// 参照时刻：2024-03-05 07:09:08 UTC，所有字段的数字互不相同，宽度可以从输出里读出来。
const REF = new Date(Date.UTC(2024, 2, 5, 7, 9, 8));

function dtf(tag: string, options: Intl.DateTimeFormatOptions): Intl.DateTimeFormat {
  return new Intl.DateTimeFormat(tag, { timeZone: "UTC", calendar: "gregory", ...options });
}

function parts(tag: string, options: Intl.DateTimeFormatOptions, date = REF): Part[] {
  return dtf(tag, options).formatToParts(date);
}

// CLDR 日期模式里的字面文字：ASCII 字母要加引号，单引号写两个。
function quote(text: string): string {
  let out = "";
  for (const run of text.split(/([A-Za-z]+)/)) {
    if (run === "") continue;
    out += /^[A-Za-z]+$/.test(run) ? `'${run}'` : run.replace(/'/g, "''");
  }
  return out;
}

// 数字字段：值有两位就是双字母（`MM`、`dd`），否则单字母
function width(letter: string, value: string): string {
  return letter.repeat(value.length >= 2 ? 2 : 1);
}

type Ctx = {
  hourLetter: string;
  monthFormat: Record<NameWidth, string[]>;
  monthStandalone: Record<NameWidth, string[]>;
  amPm: string[];
  weekdayWidth: NameWidth;
  monthWidth: NameWidth;
  tzLetters: string;
};

const LETTER_COUNT: Record<NameWidth, number> = { long: 4, short: 3, narrow: 5 };

// 把 formatToParts 的结果还原成 CLDR 模式字符串。
function patternOf(ps: Part[], ctx: Ctx): string {
  let out = "";
  for (const p of ps) {
    switch (p.type) {
      case "literal":
        out += quote(p.value);
        break;
      case "year":
        out += p.value.length === 2 ? "yy" : "y";
        break;
      case "month": {
        if (/^\d+$/.test(p.value)) {
          out += width("M", p.value);
          break;
        }
        const std = ctx.monthStandalone[ctx.monthWidth].includes(p.value);
        const fmt = ctx.monthFormat[ctx.monthWidth].includes(p.value);
        out += (std && !fmt ? "L" : "M").repeat(LETTER_COUNT[ctx.monthWidth]);
        break;
      }
      case "day":
        out += width("d", p.value);
        break;
      case "weekday":
        // 单独出现的星期用独立形式 `c`，和别的日期字段一起出现时用格式形式 `E`
        out += (ps.some((q) => ["year", "month", "day"].includes(q.type)) ? "E" : "c").repeat(
          LETTER_COUNT[ctx.weekdayWidth],
        );
        break;
      case "hour":
        out += width(ctx.hourLetter, p.value);
        break;
      case "minute":
        out += width("m", p.value);
        break;
      case "second":
        out += width("s", p.value);
        break;
      case "dayPeriod":
        out += ctx.amPm.includes(p.value) ? "a" : "B";
        break;
      case "era":
        out += "G";
        break;
      case "timeZoneName":
        out += ctx.tzLetters;
        break;
      default:
        throw new Error(`未处理的字段 ${p.type}`);
    }
  }
  return out;
}

const HOUR_LETTERS: Record<string, string> = { h12: "h", h11: "K", h23: "H", h24: "k" };

function hourLetter(tag: string, hour12?: boolean): string {
  const cycle = dtf(tag, { hour: "numeric", hour12 }).resolvedOptions().hourCycle;
  const letter = cycle === undefined ? undefined : HOUR_LETTERS[cycle];
  if (letter === undefined) throw new Error(`${tag}: 未知的小时制 ${cycle}`);
  return letter;
}

function partValue(ps: Part[], type: string): string {
  const part = ps.find((p) => p.type === type);
  if (part === undefined) throw new Error(`缺少字段 ${type}`);
  return part.value;
}

// 骨架 -> Intl 选项
const N = "numeric";
const SKELETONS: Record<string, Intl.DateTimeFormatOptions> = {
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
  yMMdd: { year: N, month: "2-digit", day: "2-digit" },
  MMdd: { month: "2-digit", day: "2-digit" },
  Md: { month: N, day: N },
  MMMd: { month: "short", day: N },
  MMMMd: { month: "long", day: N },
  MEd: { month: N, day: N, weekday: "short" },
  MMMEd: { month: "short", day: N, weekday: "short" },
  MMMMEEEEd: { month: "long", day: N, weekday: "long" },
  Ed: { day: N, weekday: "short" },
  h: { hour: N, hour12: true },
  H: { hour: N, hour12: false },
  hm: { hour: N, minute: "2-digit", hour12: true },
  Hm: { hour: N, minute: "2-digit", hour12: false },
  hms: { hour: N, minute: "2-digit", second: "2-digit", hour12: true },
  Hms: { hour: N, minute: "2-digit", second: "2-digit", hour12: false },
  ms: { minute: "2-digit", second: "2-digit" },
};

// 一个语言的全部数据
function gather(tag: string) {
  const nparts = (o: Intl.NumberFormatOptions, n: number): Part[] =>
    new Intl.NumberFormat(tag, o).formatToParts(n);

  // ---------- 数字 ----------
  // 分组：主分组位数、次分组位数（印度式是 3 和 2）
  const groupingOf = (t: string) => {
    const ints = new Intl.NumberFormat(t, { maximumFractionDigits: 0 })
      .formatToParts(123456789)
      .filter((p) => p.type === "integer")
      .map((p) => p.value.length);
    const primary = ints[ints.length - 1];
    return { primary, secondary: ints.length >= 3 ? ints[ints.length - 2] : primary };
  };
  const coreOf = (g: { primary: number; secondary: number }, frac: string) =>
    (g.secondary === g.primary
      ? `#,${"#".repeat(g.primary - 1)}0`
      : `#,${"#".repeat(g.secondary)},${"#".repeat(g.primary - 1)}0`) + frac;
  function numberPattern(t: string, o: Intl.NumberFormatOptions, sample: number, frac: string): string {
    const core = coreOf(groupingOf(t), frac);
    const one = (n: number) => {
      let out = "";
      let emitted = false;
      for (const p of new Intl.NumberFormat(t, o).formatToParts(n)) {
        if (["integer", "group", "decimal", "fraction"].includes(p.type)) {
          if (!emitted) out += core;
          emitted = true;
        } else if (p.type === "literal") out += quote(p.value);
        else if (p.type === "percentSign") out += "%";
        else if (p.type === "currency") out += "¤";
        else if (p.type === "minusSign") out += "-";
        else if (p.type === "plusSign") out += "+";
        else throw new Error(`未处理的数字字段 ${p.type}`);
      }
      return out;
    };
    const positive = one(sample);
    const negative = one(-sample);
    return negative === `-${positive}` ? positive : `${positive};${negative}`;
  }
  function symbolsFor(system: string | null) {
    const t = system === null ? tag : `${tag}-u-nu-${system}`;
    const nf = (o: Intl.NumberFormatOptions) => new Intl.NumberFormat(t, o);
    const neg = nf({}).formatToParts(-1234567.5);
    const plus = nf({ signDisplay: "always" }).formatToParts(1);
    const pct = nf({ style: "percent" }).formatToParts(0.5);
    const digits = Array.from({ length: 10 }, (_, i) =>
      nf({ useGrouping: false, minimumIntegerDigits: 1 }).format(i)
    ).join("");
    return {
      resolved: nf({}).resolvedOptions().numberingSystem,
      sym: {
        digits,
        decimal: partValue(neg, "decimal"),
        group: partValue(neg, "group"),
        percent: partValue(pct, "percentSign"),
        minus: partValue(neg, "minusSign"),
        plus: partValue(plus, "plusSign"),
        infinity: nf({}).format(Infinity),
        nan: nf({}).format(NaN),
        decimal_pattern: numberPattern(t, {}, 1234.5, ".###"),
        percent_pattern: numberPattern(t, { style: "percent", maximumFractionDigits: 0 }, 0.5, ""),
        // 用窄符号 `$` 取模式：字母符号（`US$`）前后会被插入间隔，不是模式本身的内容
        currency_pattern: numberPattern(
          t,
          { style: "currency", currency: "USD", currencyDisplay: "narrowSymbol" },
          1234.5,
          ".00",
        ),
      },
    };
  }
  const base = symbolsFor(null);
  const systems: Record<string, unknown> = { [base.resolved]: base.sym };
  if (tag === "ar") systems["arab"] = symbolsFor("arab").sym;

  // 最少分组位数：1000 不分组、10000 分组时是 2
  const hasGroup = (n: number) => nparts({}, n).some((p) => p.type === "group");
  const minGrouping = hasGroup(1000) ? 1 : hasGroup(10000) ? 2 : 3;

  // 货币符号。从右往左的语言里，ICU 会在某些符号（`CN¥`、`د.ك.`）前后加方向标记，
  // 这些标记并入符号，格式化时就不用再判断；判断依据是和 `$` 的模式字面量比较多出来的部分。
  const marked = (code: string, display: Intl.NumberFormatOptions["currencyDisplay"]) => {
    const ps = nparts({ style: "currency", currency: code, currencyDisplay: display }, 1);
    const at = ps.findIndex((p) => p.type === "currency");
    const literal = (i: number) => (ps[i]?.type === "literal" ? ps[i].value : "");
    return { symbol: ps[at].value, before: literal(at - 1), after: literal(at + 1) };
  };
  const baseline = marked("USD", "narrowSymbol");
  const withMarks = (code: string, display: Intl.NumberFormatOptions["currencyDisplay"]) => {
    const m = marked(code, display);
    const before = m.before.startsWith(baseline.before) ? m.before.slice(baseline.before.length) : "";
    const after = m.after.startsWith(baseline.after) ? m.after.slice(baseline.after.length) : "";
    return before + m.symbol + after;
  };
  const currencies: Record<string, string[]> = {};
  for (const code of CURRENCIES) {
    currencies[code] = [withMarks(code, "symbol"), withMarks(code, "narrowSymbol")];
  }

  // ---------- 日期 ----------
  const monthDates = Array.from({ length: 12 }, (_, m) => new Date(Date.UTC(2024, m, 15)));
  // 带日的上下文（format）：有些语言在这里还是数字（中文的 `3月5日`），回退到单独出现的写法
  const monthNames = (w: NameWidth, withDay: boolean) =>
    monthDates.map((d) => {
      if (withDay) {
        const v = partValue(parts(tag, { month: w, day: "numeric" }, d), "month");
        if (!/^\d+$/.test(v)) return v;
      }
      return partValue(parts(tag, { month: w }, d), "month");
    });
  const monthStandalone = {
    long: monthNames("long", false),
    short: monthNames("short", false),
    narrow: monthNames("narrow", false),
  };
  const monthFormat = {
    long: monthNames("long", true),
    short: monthNames("short", true),
    narrow: monthNames("narrow", true),
  };

  // 2024-03-03 是周日。格式形式（和日期一起出现，德语的 `Di.`）取不到时用独立形式。
  const weekdayNames = (w: NameWidth, withDay: boolean) =>
    Array.from({ length: 7 }, (_, d) =>
      partValue(
        parts(tag, withDay ? { weekday: w, day: "numeric" } : { weekday: w }, new Date(Date.UTC(2024, 2, 3 + d))),
        "weekday",
      )
    );

  const amPm = [7, 19].map((h) =>
    partValue(parts(tag, { hour: "numeric", hour12: true }, new Date(Date.UTC(2024, 2, 5, h, 0, 0))), "dayPeriod")
  );
  // 弹性时段（`B`）：按小时（取半点，避开正午、午夜的特殊说法）
  // 没有弹性时段的语言（`B` 不会出现在它的模式里）这一栏为空串
  const flex = Array.from({ length: 24 }, (_, h) =>
    parts(tag, { hour: "numeric", dayPeriod: "short" }, new Date(Date.UTC(2024, 2, 5, h, 30, 0)))
      .find((p) => p.type === "dayPeriod")?.value ?? ""
  );
  const eras = (w: NameWidth) =>
    [-99, 2024].map((year) => {
      const d = new Date(Date.UTC(2000, 0, 1));
      d.setUTCFullYear(year);
      return partValue(parts(tag, { era: w, year: "numeric" }, d), "era");
    });

  const ctxFor = (extra: Partial<Ctx>): Ctx => ({
    hourLetter: hourLetter(tag),
    monthFormat,
    monthStandalone,
    amPm,
    weekdayWidth: "long",
    monthWidth: "long",
    tzLetters: "z",
    ...extra,
  });

  const dateFormats = DATE_STYLES.map((s) =>
    patternOf(parts(tag, { dateStyle: s }), ctxFor({ monthWidth: s === "medium" ? "short" : "long" }))
  );
  const timeFormats = DATE_STYLES.map((s) =>
    patternOf(parts(tag, { timeStyle: s }), ctxFor({ tzLetters: s === "full" ? "zzzz" : "z" }))
  );
  // 日期时间的连接：整句模式里把日期、时间模式换成 {1}、{0}
  const glue = DATE_STYLES.map((s, i) => {
    const full = patternOf(
      parts(tag, { dateStyle: s, timeStyle: "short" }),
      ctxFor({ monthWidth: s === "medium" ? "short" : "long" }),
    );
    const datePattern = dateFormats[i];
    const timePattern = timeFormats[3];
    // 先换时间再换日期：时间模式比日期短，不会误伤日期里的字母
    const withTime = full.replace(timePattern, "{0}");
    const withBoth = withTime.replace(datePattern, "{1}");
    if (withTime !== full && withBoth !== withTime) return withBoth;
    throw new Error(`${tag}: 无法拆分日期时间模式 ${full}（日期 ${datePattern}，时间 ${timePattern}）`);
  });

  const skeletons: Record<string, string> = {};
  for (const [key, opts] of Object.entries(SKELETONS)) {
    skeletons[key] = patternOf(
      parts(tag, opts),
      ctxFor({
        hourLetter: hourLetter(tag, opts.hour12),
        weekdayWidth: opts.weekday === "long" ? "long" : "short",
        monthWidth: opts.month === "long" ? "long" : "short",
      }),
    );
  }

  // 时区偏移的写法：[短·东, 短·西, 长·东, 长·西]，`{0}` 是偏移的数字（`8`、`08:00`）
  const offsetText = (zone: string, style: "shortOffset" | "longOffset") =>
    partValue(
      new Intl.DateTimeFormat(tag, { timeZone: zone, timeZoneName: style, hour: "numeric" }).formatToParts(REF),
      "timeZoneName",
    );
  const gmtPattern = (zone: string, style: "shortOffset" | "longOffset") => {
    const text = offsetText(zone, style);
    const body = /[0-9]+(?::[0-9]+)?/.exec(text);
    if (body === null) throw new Error(`${tag}: 无法解析 GMT 格式 ${text}`);
    return text.replace(body[0], "{0}");
  };
  const gmtZero = offsetText("Etc/GMT", "shortOffset");
  const gmtFormats = [
    gmtPattern("Etc/GMT-8", "shortOffset"),
    gmtPattern("Etc/GMT+5", "shortOffset"),
    gmtPattern("Etc/GMT-8", "longOffset"),
    gmtPattern("Etc/GMT+5", "longOffset"),
  ];

  // ---------- 相对时间 ----------
  const nf = new Intl.NumberFormat(tag);
  const rules = new Intl.PluralRules(tag);
  const sample: Record<string, number> = {};
  for (const cat of rules.resolvedOptions().pluralCategories) {
    const found = [1, 2, 3, 4, 5, 11, 21, 22, 100, 101, 1000000, 0, 1.5].find((n) => rules.select(n) === cat);
    if (found === undefined) throw new Error(`${tag}: 找不到复数类别 ${cat} 的整数样本`);
    sample[cat] = found;
  }
  const relative: Record<string, Record<string, unknown>> = {};
  for (const style of STYLES) {
    relative[style] = {};
    for (const unit of UNITS) {
      const always = new Intl.RelativeTimeFormat(tag, { numeric: "always", style });
      const auto = new Intl.RelativeTimeFormat(tag, { numeric: "auto", style });
      const pattern = (n: number, sign: 1 | -1) => {
        const text = always.format(sign * n, unit);
        const num = nf.format(n);
        const i = text.indexOf(num);
        return i < 0 ? text : text.slice(0, i) + "{0}" + text.slice(i + num.length);
      };
      const past: Record<string, string> = {};
      const future: Record<string, string> = {};
      for (const [cat, n] of Object.entries(sample)) {
        past[cat] = pattern(n, -1);
        future[cat] = pattern(n, 1);
      }
      const named: Record<string, string> = {};
      for (const v of [-2, -1, 0, 1, 2]) {
        const a = auto.format(v, unit);
        if (a !== always.format(v, unit)) named[String(v)] = a;
      }
      relative[style][unit] = { past, future, named };
    }
  }

  // ---------- 列表 ----------
  const lists: Record<string, string[]> = {};
  const listKeys = { conjunction: "and", disjunction: "or", unit: "unit" };
  for (const type of LIST_TYPES) {
    for (const style of STYLES) {
      const lf = new Intl.ListFormat(tag, { type, style });
      const four = lf.format(["A", "B", "C", "D"]);
      const m = /^A(.*)B(.*)C(.*)D$/s.exec(four);
      const t = /^A(.*)B$/s.exec(lf.format(["A", "B"]));
      if (!m || !t) throw new Error(`${tag}: 无法解析列表格式 ${four}`);
      lists[`${listKeys[type ?? "conjunction"]}-${style}`] = [
        `{0}${t[1]}{1}`,
        `{0}${m[1]}{1}`,
        `{0}${m[2]}{1}`,
        `{0}${m[3]}{1}`,
      ];
    }
  }

  return {
    tag,
    numbers: {
      default_system: base.resolved,
      systems,
      minimum_grouping_digits: minGrouping,
      currencies,
    },
    dates: {
      months_wide: monthFormat.long,
      months_abbr: monthFormat.short,
      months_narrow: monthFormat.narrow,
      months_wide_sa: monthStandalone.long,
      months_abbr_sa: monthStandalone.short,
      months_narrow_sa: monthStandalone.narrow,
      weekdays_wide: weekdayNames("long", true),
      weekdays_abbr: weekdayNames("short", true),
      weekdays_narrow: weekdayNames("narrow", true),
      weekdays_wide_sa: weekdayNames("long", false),
      weekdays_abbr_sa: weekdayNames("short", false),
      weekdays_narrow_sa: weekdayNames("narrow", false),
      am_pm: amPm,
      day_periods: flex,
      eras_abbr: eras("short"),
      eras_wide: eras("long"),
      eras_narrow: eras("narrow"),
      date_formats: dateFormats,
      time_formats: timeFormats,
      datetime_formats: glue,
      skeletons,
      first_day: new Intl.Locale(tag).getWeekInfo().firstDay % 7,
      hour_cycle: dtf(tag, { hour: "numeric" }).resolvedOptions().hourCycle,
      gmt_formats: gmtFormats,
      gmt_zero: gmtZero,
    },
    relative,
    lists,
  };
}

// 把 JSON 拆成多行 `#|` 字符串，每个顶层键一行，便于看 diff。
function jsonLines(data: Record<string, unknown>): string {
  const entries = Object.entries(data);
  const lines = ["  #|{"];
  entries.forEach(([k, v], i) => {
    lines.push(`  #|${JSON.stringify(k)}:${JSON.stringify(v)}${i + 1 < entries.length ? "," : ""}`);
  });
  lines.push("  #|}");
  return lines.join("\n");
}

const registry: string[] = [];
for (const tag of LOCALES) {
  const name = tag.toLowerCase().replace(/-/g, "_");
  const source = `// 由 i18n/tools/gen_data.ts 从 CLDR（经 V8 的 Intl，ICU ${ICU_VERSION}）生成，不要手改。

///|
let data_${name}_json : String =
${jsonLines(gather(tag))}
`;
  Deno.writeTextFileSync(`${OUT}/data_${name}.mbt`, source);
  registry.push(`    "${tag}": data_${name}_json,`);
}

Deno.writeTextFileSync(
  `${OUT}/data_builtin.mbt`,
  `// 由 i18n/tools/gen_data.ts 生成，不要手改。内置语言数据的 JSON 文本，按需解析。

///|
fn builtin_data_sources() -> Map[String, String] {
  {
${registry.join("\n")}
  }
}
`,
);
console.log(`生成了 ${LOCALES.length} 个语言的数据`);
