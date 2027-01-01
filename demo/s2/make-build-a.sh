#!/usr/bin/env bash
# ビルドA（docs/SPEC.md の6.2節）を作るスクリプトの試作。
# 引数のフォルダ（作業領域の写し）から、T2 のためだけの部分を機械的に取り除く。
#   - 1行目に T2-ONLY-FILE と書いたファイルは、ファイルごと消す。
#   - T2-ONLY-BEGIN の行から T2-ONLY-END の行までを消す。
set -euo pipefail
dir=$1
find "$dir/src" "$dir/specs" "$dir/proofs" -type f \( -name '*.rt' -o -name '*.antt' \) -print0 |
while IFS= read -r -d '' file; do
    if head -n 1 "$file" | grep -q 'T2-ONLY-FILE'; then
        rm "$file"
        echo "取り除いたファイル: ${file#"$dir"/}"
        continue
    fi
    begins=$(grep -c 'T2-ONLY-BEGIN' "$file" || true)
    ends=$(grep -c 'T2-ONLY-END' "$file" || true)
    if [ "$begins" != "$ends" ]; then
        echo "目印が対になっていない: $file" >&2
        exit 1
    fi
    if [ "$begins" != 0 ]; then
        sed '/T2-ONLY-BEGIN/,/T2-ONLY-END/d' "$file" > "$file.tmp"
        mv "$file.tmp" "$file"
        echo "取り除いた範囲: ${file#"$dir"/} ($begins か所)"
    fi
done
if grep -R -n 'T2-ONLY' "$dir/src" "$dir/specs" "$dir/proofs"; then
    echo "目印が残っている" >&2
    exit 1
fi
