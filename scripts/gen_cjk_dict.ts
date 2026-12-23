// 生成中文分词词表 `ui/cjk_dict_data.mbt`。
//
// 用法：
//   deno run --allow-read --allow-write scripts/gen_cjk_dict.ts <jieba 的 dict.txt> [输出文件]
//
// 输入是 jieba v0.42.1 的 `jieba/dict.txt`（每行 `词 词频 词性`，MIT 许可，
// https://github.com/fxsjy/jieba/blob/v0.42.1/jieba/dict.txt）。筛选规则：
// - 只留全是汉字（含 々、〇）的词，单字词也留：分词按“最大概率路径”算，需要单字的概率；
// - 词长不超过 MAX_CHARS 个字（分词时最多往后看这么多字）；
// - 词频不低于 MIN_FREQ，砍掉 jieba 里大量几乎不出现的词，把体积压到 1 MB 以内；
// - 概率分母仍用 jieba 完整词典的词频总和，被砍掉的词不会抬高留下的词的概率。
// 输出按词频从高到低，同词频的词合并成一行：`词频 词 词 词`。

const MIN_FREQ = 20;
const MAX_CHARS = 8;
const LINES_PER_CHUNK = 600;

// 和 `ui/cjk_words.mbt` 的 `is_han` 保持一致
const HAN = /^[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\u3005\u3007]+$/;

const [input, output = "ui/cjk_dict_data.mbt"] = Deno.args;
if (!input) {
  console.error("用法：gen_cjk_dict.ts <dict.txt> [输出文件]");
  Deno.exit(2);
}

const words: [string, number][] = [];
let total = 0;
for (const line of (await Deno.readTextFile(input)).split("\n")) {
  const [word, freq] = line.split(" ");
  const count = Number(freq);
  if (!word || !Number.isInteger(count)) continue;
  total += count;
  if (count >= MIN_FREQ && [...word].length <= MAX_CHARS && HAN.test(word)) {
    words.push([word, count]);
  }
}

const groups = new Map<number, string[]>();
for (const [word, count] of words.sort((a, b) => b[1] - a[1])) {
  const group = groups.get(count);
  if (group) group.push(word);
  else groups.set(count, [word]);
}
const lines = [...groups].map(([count, ws]) => `${count} ${ws.join(" ")}`);

const chunks: string[][] = [];
for (let i = 0; i < lines.length; i += LINES_PER_CHUNK) {
  chunks.push(lines.slice(i, i + LINES_PER_CHUNK));
}

let out = `// 中文分词词表，由 \`scripts/gen_cjk_dict.ts\` 生成，不要手改。
//
// 来源：jieba v0.42.1 的 \`jieba/dict.txt\`（https://github.com/fxsjy/jieba），按词频筛出
// ${words.length} 个常用词（全是汉字、不超过 ${MAX_CHARS} 个字、词频不低于 ${MIN_FREQ}），
// 原词典 ${total} 的词频总和保留在 \`cjk_dictionary_total\` 里用来算概率。
// 格式：每行 \`词频 词 词 词……\`，按词频从高到低。
//
// 许可：jieba 是 MIT 许可，可以再分发，要求保留下面的版权声明和许可声明。
//
//   The MIT License (MIT)
//
//   Copyright (c) 2013 Sun Junyi
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy of
//   this software and associated documentation files (the "Software"), to deal in
//   the Software without restriction, including without limitation the rights to
//   use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
//   the Software, and to permit persons to whom the Software is furnished to do so,
//   subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in all
//   copies or substantial portions of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
//   FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
//   COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
//   IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
//   CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

///|
/// 原词典（词频不筛）的词频总和，概率 = 词频 / 总和。
let cjk_dictionary_total : Double = ${total}.0

///|
/// 词表里最长的词有几个字。
let cjk_dictionary_max_chars : Int32 = ${MAX_CHARS}
`;

chunks.forEach((chunk, i) => {
  out += `\n///|\nlet cjk_dictionary_chunk_${i} : String =\n`;
  out += chunk.map((line) => `  #|${line}`).join("\n") + "\n";
});

out += `\n///|\n/// 词表分成几段，免得单个字符串字面量过长。\nlet cjk_dictionary_chunks : Array[String] = [\n`;
// 每行四个：和 `moon fmt` 排出来的一致，重新生成后不会有格式差异
const names = chunks.map((_, i) => `cjk_dictionary_chunk_${i}`);
for (let i = 0; i < names.length; i += 4) {
  out += `  ${names.slice(i, i + 4).join(", ")},\n`;
}
out += "]\n";

await Deno.writeTextFile(output, out);
console.log(
  `${output}: ${words.length} 词，${lines.length} 行，${chunks.length} 段，${new TextEncoder().encode(out).length} 字节`,
);
