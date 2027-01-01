#!/bin/zsh
set -euo pipefail
umask 077

# zsh Tests/storage-scale.sh "$(mktemp -d)" 1
# 继续跑 1,000 万或 8,000 万时，使用同一个绝对路径。保留索引以便独立复测。
# CYAN_SCALE_COPY=1 zsh Tests/storage-scale.sh <测试目录> 80
# 此模式仅用首盘的结构生成其他盘，重写全部 UUID。适用于读性能测试，不能衡量全量扫描。
if (( $# < 2 || $# > 3 )) || [[ -z "$1" || "$2" != (1|10|80) || "${3:-run}" != (run|seed|measure) ]]; then
  echo '用法  zsh Tests/storage-scale.sh <独立空目录或之前的测试目录> <1|10|80> [run|seed|measure]' >&2
  exit 2
fi
target="$2"
action="${3:-run}"
scratch="${1:A}"
if [[ ! -d "$scratch" ]]; then
  mkdir "$scratch"
fi
marker="$scratch/.cyan-scale"
if [[ ! -e "$marker" && ! -L "$marker" ]]; then
  files=("$scratch"/*(DN))
  if (( ${#files} != 0 )) || [[ "$action" == measure ]]; then
    echo "首次运行需要空目录和 run 或 seed 模式" >&2
    exit 2
  fi
  print -r -- CyanClone-scale-v1 > "$marker"
fi
if [[ -L "$marker" || ! -f "$marker" || "$(<"$marker")" != CyanClone-scale-v1 ||
      -L "$scratch/home" || -L "$scratch/tmp" || -L "$scratch/ModuleCache" ]]; then
  echo "无效的测试目录" >&2
  exit 2
fi
echo "合成索引目录 $scratch"
mkdir -p "$scratch/home" "$scratch/tmp"
export HOME="$scratch/home"
export CFFIXED_USER_HOME="$HOME"
export TMPDIR="$scratch/tmp/"
export SQLITE_TMPDIR="$TMPDIR"
cd "${0:A:h:h}"
build="$(mktemp -d "$scratch/tmp/build.XXXXXX")"
bin="$build/StorageScale"
trap 'rm -f "$bin"; rmdir "$build"' EXIT
common=(Sources/{Library,Models,PoolInventory,DriveChoice,IndexStorage,Scanner,DriveInfo,Brand,Icons,KindName,CyanPackage,CyanSQLitePackage,Export,Inspector,DiskSnapshot,IndexSearch,SnapshotBuilder}.swift)
/usr/bin/swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -parse-as-library \
  -module-cache-path "$scratch/ModuleCache" "${common[@]}" Tests/StorageScale.swift -o "$bin"

if [[ "$action" == measure ]]; then
  "$bin" measure "$target" "$scratch"
else
  existing="$("$bin" count "$target" "$scratch")"
  for stage in 1 10 80; do
    (( stage <= target )) || break
    (( stage > existing || stage == target )) || continue
    "$bin" seed "$stage" "$scratch"
    if [[ "$action" == run ]]; then
      "$bin" measure "$stage" "$scratch"
    fi
  done
fi
du -sh "$scratch/home"
