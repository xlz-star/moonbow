#!/bin/sh
# scripts/test/worker-threads.sh [thread|address]
# 在 macOS 或 Linux 上用手机的做法（工作端是线程）编译并运行 worker 包的测试，不需要设备。默认带
# ThreadSanitizer，能查出漏掉的、两个线程共用的全局状态；address 换成 AddressSanitizer。
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd -P)
sanitizer=${1:-thread}
case "$sanitizer" in thread|address) ;; *) echo "用法：$0 [thread|address]" >&2; exit 2 ;; esac
export WORKER_TEST_ROOT="$root" WORKER_TEST_CC="${CC:-$(command -v clang)}"
export WORKER_TEST_BUILD="$root/_build/worker-$sanitizer" WORKER_TEST_FLAGS="-fsanitize=$sanitizer -g"
export WORKER_TEST_THREADS=1
export MOON_CC="$root/scripts/test/worker-moon-cc.sh" MOON_AR="${AR:-$(command -v ar)}"
cd "$root"
exec moon test --release --target native --target-dir "$WORKER_TEST_BUILD" -p xlz-star/moonbow/worker
