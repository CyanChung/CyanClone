#!/bin/zsh
set -euo pipefail

app="${1:-Cyan Clone Trial.app}"
cd "${0:A:h:h}"
executable="${app:A}/Contents/MacOS/CyanClone"
if [[ ! -x "$executable" ]]; then
  echo "请先运行 ./build.sh --trial，或传入已构建的 .app 路径" >&2
  exit 1
fi

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
cache="${CYANCLONE_MODULE_CACHE:-$scratch/ModuleCache}"
flags=(-module-cache-path "${cache:A}" -swift-version 5 -target arm64-apple-macos14.0 -parse-as-library)
common=(Sources/{Library,Models,PoolInventory,DriveChoice,IndexStorage,DiskSnapshot,SnapshotBuilder,IndexSearch,Scanner,DriveInfo,Brand,Icons,KindName,CyanPackage,CyanSQLitePackage,Export,ExportPanel,Inspector,BrowserRowSelection,Marquee,ColumnMarquee}.swift)
for suite in BrowserRegression SearchPagingTests SortedPagingTests ScanHistoryTests WorkspaceTests PoolInventoryTests; do
  /usr/bin/swiftc "${flags[@]}" "${common[@]}" "Tests/$suite.swift" -o "$scratch/$suite"
  mkdir "$scratch/$suite-home"
  CFFIXED_USER_HOME="$scratch/$suite-home" "$scratch/$suite"
done

/usr/bin/swiftc "${flags[@]}" -O Sources/{Models,DriveInfo,KindName,Icons,DiskSnapshot,PoolAnalysis}.swift \
  Tests/PoolAnalysisTests.swift -o "$scratch/PoolAnalysisTests"
"$scratch/PoolAnalysisTests"
/usr/bin/swiftc "${flags[@]}" Sources/{Brand,SealArt,SealGlyph,BrandMotion,Sparkle}.swift \
  Tests/BrandMotionTests.swift -o "$scratch/BrandMotionTests"
"$scratch/BrandMotionTests"
/usr/bin/swift -module-cache-path "${cache:A}" Tests/PackageFormats.swift "$executable"
