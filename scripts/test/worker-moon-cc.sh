#!/bin/sh
# 由 worker-threads.sh 设成 MOON_CC：在桌面上按手机的做法编译，工作端变成线程。
set -eu
for arg in "$@"; do
  case "$arg" in
    "$WORKER_TEST_BUILD"/*.c|*/lib/runtime/*.c)
      # shellcheck disable=SC2086 # 参数由 worker-threads.sh 给出，不含空白
      exec node "$WORKER_TEST_ROOT/scripts/lib/worker-cc.cjs" "$WORKER_TEST_CC" "$@" ${WORKER_TEST_FLAGS:-} ;;
  esac
done
# shellcheck disable=SC2086
exec "$WORKER_TEST_CC" "$@" ${WORKER_TEST_FLAGS:-}
