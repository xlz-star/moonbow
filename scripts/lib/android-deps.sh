#!/bin/sh
# 由 scripts/android.sh 和 scripts/app/android.sh 载入。
#
# android_deps_lists <框架目录> <应用目录>：每行输出一个 android-deps.txt（框架和应用各自声明
# 的 Java 依赖），去重排序。两个目录里名为 _build、.mooncakes、.git 的子目录不进去：应用的
# .mooncakes 里可能有别的版本的框架副本，构建目录里有旧的工作区副本。只按子目录的名字跳过，
# 不看起点本身的路径，框架作为依赖装在 <应用>/.mooncakes/xlz-star/moonbow 时照样能找到它的文件。
android_deps_lists() {
  find "$1" "$2" \( -name _build -o -name .mooncakes -o -name .git \) -prune \
    -o -name android-deps.txt -type f -print | sort -u
}
