// 把目录同步成给定的内容：只改动变了的文件，删掉多余的，保留 Gradle、hvigor 和 Xcode 的
// 增量构建。
const fs = require("fs");
const path = require("path");

// `files` 的键是相对 `dir` 的路径，值是内容（Buffer），或返回内容的函数（逐个读，不必同时放进内存）。
// 返回目录有没有变化。
function syncDir(dir, files) {
  let changed = false;
  const keep = new Set([...files.keys()].map((rel) => path.join(dir, rel)));
  // 先删后写：同一个名字可能从文件变成了目录，或者反过来。
  const prune = (folder) => {
    for (const entry of fs.readdirSync(folder, { withFileTypes: true })) {
      const file = path.join(folder, entry.name);
      if (entry.isDirectory()) {
        prune(file);
        if (fs.readdirSync(file).length === 0) fs.rmdirSync(file);
      } else if (!keep.has(file)) {
        fs.rmSync(file);
        changed = true;
      }
    }
  };
  if (fs.existsSync(dir)) prune(dir);
  for (const [rel, content] of files) {
    const file = path.join(dir, rel);
    const bytes = typeof content === "function" ? content() : content;
    if (fs.existsSync(file) && fs.readFileSync(file).equals(bytes)) continue;
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, bytes);
    changed = true;
  }
  return changed;
}

module.exports = { syncDir };
