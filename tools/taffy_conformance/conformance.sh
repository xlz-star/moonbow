#!/bin/bash
# chicle 和 Taffy 0.15.0（GPUI 用的版本和 feature 列表）的一致性工具。
#
# 做什么：按种子生成一批 GPUI 能表达的随机布局树（JSON），交给 Taffy 算出期望值，再交给
# chicle（原生的 MoonBit 运行器）算一遍，逐节点比较不取整的位置和尺寸（容差 0.01 像素）。
# 文字叶子的测量两边是同一段计算（GPUI 文本元素的规则）。用例的 JSON 写法见
# tools/taffy_conformance/src/model.rs。
#
# 用法（在仓库的任何位置都能调用）：
#   tools/taffy_conformance/conformance.sh check
#       [--seed S] [--from K] [--count N] [--modes flex,block,grid] [--targeted P] [--probe] [--out 文件]
#       生成用例（默认种子 1、2000 条；--modes 限制容器的布局方式；--probe 只生成文字测量的
#       探针），统计一致的占比，按类别、节点数、特征分别列出。--out 把不一致的用例连同两边的
#       结果写成 JSON 行，交给 cluster。
#   tools/taffy_conformance/conformance.sh cluster [--jobs J] [--out 目录] [--limit N] < 不一致.jsonl
#       把 check --out 的每条用例缩小（最外层、最里层的不一致节点各做一次），按缩小后的结构
#       归类，打印“用例数 签名”；--out 目录里每类一个 NNN.json（最小用例）和 NNN.txt
#       （整棵树的 Taffy 和 chicle 的数字），clusters.tsv 是总表。
#   tools/taffy_conformance/conformance.sh minimize [--last] [case.json ...]
#       把一条不一致的用例缩成最小的复现：标准输出是缩小后的记录（JSON），标准错误里是
#       缩小前后整棵树的数字。不给文件时读标准输入。默认盯第一个不一致的节点，--last 盯最后一个。
#   tools/taffy_conformance/conformance.sh show [--with-chicle] [case.json ...]
#       打印一条用例整棵树的结果：只有 Taffy 的，或者和 chicle 并排（不一致的字段加 !!）。
#   tools/taffy_conformance/conformance.sh gen [同 check 的参数] > cases.jsonl
#       只生成用例和 Taffy 的结果，每行一条记录 {"id","f","c","e"}。
#   tools/taffy_conformance/conformance.sh suite [--seed S] [--from K] [--count N]
#       重新生成 chicle 测试包的用例 vendor/chicle/tests/taffy_conformance/cases.mbt，并刷新它的
#       快照（moon test --update）。改了生成器或者要加用例时用。
#   tools/taffy_conformance/conformance.sh test
#       只跑 chicle 的 Taffy 一致性测试包。
#   tools/taffy_conformance/conformance.sh selftest
#       检查工具自己：用 Taffy 的接口手工建树，和 JSON 用例的结果逐节点比较。
#
# 第一次用会构建：Rust 工具（cargo build --release，在 tools/taffy_conformance/target）和
# MoonBit 运行器（vendor/chicle/cmd/taffy_conformance，调试构建）。

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
cd "$repo"

tool_dir=tools/taffy_conformance
tool=$tool_dir/target/release/taffy_conformance
runner=_build/native/debug/build/vendor/chicle/cmd/taffy_conformance/taffy_conformance.exe

# 源文件比可执行文件新时重新构建
build_tool() {
  if [ ! -x "$tool" ] || [ -n "$(find "$tool_dir/src" "$tool_dir/Cargo.toml" -newer "$tool" -print -quit 2>/dev/null)" ]; then
    (cd "$tool_dir" && cargo build --release 2>&1 | grep -E '^(error|warning: unused)' -A 8 || true)
    [ -x "$tool" ] || { echo "构建 $tool_dir 失败" >&2; exit 1; }
  fi
}

build_runner() {
  if [ ! -x "$runner" ] || [ -n "$(find vendor/chicle/cmd/taffy_conformance vendor/chicle/tree vendor/chicle/style vendor/chicle/geometry vendor/chicle/util -name '*.mbt' -newer "$runner" -print -quit 2>/dev/null)" ]; then
    moon build --target native vendor/chicle/cmd/taffy_conformance 2>&1 | grep -vE '^Warning: (Dependency|Legacy)|required through' || true
    [ -x "$runner" ] || { echo "构建 vendor/chicle/cmd/taffy_conformance 失败" >&2; exit 1; }
  fi
}

read_stdin_records() {
  # 标准输入是终端时给出用法，避免一直等输入
  if [ -t 0 ]; then
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
  fi
  cat
}

case "${1:-}" in
  check)
    shift
    build_tool
    build_runner
    exec "$tool" check --runner "$runner" "$@"
    ;;
  cluster)
    shift
    build_tool
    build_runner
    read_stdin_records | "$tool" cluster --runner "$runner" "$@"
    ;;
  minimize)
    shift
    build_tool
    build_runner
    # 给了文件就读文件，否则读标准输入；`--last` 这类开关原样交给工具
    flags=(); files=()
    for a in "$@"; do
      case "$a" in --*) flags+=("$a") ;; *) files+=("$a") ;; esac
    done
    if [ ${#files[@]} -gt 0 ]; then
      cat "${files[@]}" | "$tool" minimize --runner "$runner" ${flags[@]+"${flags[@]}"}
    else
      read_stdin_records | "$tool" minimize --runner "$runner" ${flags[@]+"${flags[@]}"}
    fi
    ;;
  show)
    shift
    build_tool
    if [ "${1:-}" = "--with-chicle" ]; then
      shift
      build_runner
      if [ $# -gt 0 ]; then
        "$tool" show --chicle "$runner" "$@" < "$1"
      else
        read_stdin_records | "$tool" show --chicle "$runner"
      fi
    elif [ $# -gt 0 ]; then
      "$tool" show "$@" < "$1"
    else
      read_stdin_records | "$tool" show
    fi
    ;;
  gen)
    shift
    build_tool
    exec "$tool" gen "$@"
    ;;
  suite)
    shift
    build_tool
    build_runner
    "$tool" suite --out vendor/chicle/tests/taffy_conformance/cases.mbt "$@"
    moon fmt vendor/chicle/tests/taffy_conformance 2>&1 | grep -vE '^Warning: (Dependency|Legacy)|required through' || true
    moon test --target native -p xlz-star/moonbow/vendor/chicle/tests/taffy_conformance --update 2>&1 | grep -vE '^Warning: (Dependency|Legacy)|required through' || true
    echo "已刷新 vendor/chicle/tests/taffy_conformance 的用例和快照"
    ;;
  test)
    shift
    build_runner
    exec moon test --target native -p xlz-star/moonbow/vendor/chicle/tests/taffy_conformance "$@"
    ;;
  selftest)
    build_tool
    exec "$tool" selftest
    ;;
  *)
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
