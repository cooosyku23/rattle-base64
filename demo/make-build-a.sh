#!/usr/bin/env bash
# ビルドA（docs/SPEC.md の6.2節）を作る。
# 引数のフォルダ（作業領域の写し）から、T2 のためだけの部分を機械的に取り除く。
#   - 1行目に T2-ONLY-FILE と書いたファイルは、ファイルごと消す。
#   - T2-ONLY-BEGIN の行から T2-ONLY-END の行までを消す。
# ファイルを書き換えるので、リポジトリそのものではなく、写しに対して使う。
# 写しには、空のファイル .scratch-copy を置いておく（無いフォルダと、.git があるフォルダは断る）。
set -euo pipefail

if [ "$#" -ne 1 ] || [ ! -d "$1" ]; then
    echo "使い方: $0 <作業領域の写しのフォルダ>" >&2
    exit 2
fi
dir=$(cd "$1" && pwd -P)
# 写しであることの確かめ。写しを作った側が、目印のファイル .scratch-copy を置く。
if [ -e "$dir/.git" ] || [ ! -e "$dir/.scratch-copy" ]; then
    echo "写しのフォルダにだけ使える: $dir" >&2
    echo "（リポジトリではなく、写しであることを示す空のファイル .scratch-copy があるフォルダを渡す）" >&2
    exit 2
fi
for sub in src specs proofs; do
    if [ ! -d "$dir/$sub" ]; then
        echo "フォルダがない: $dir/$sub" >&2
        exit 2
    fi
done

# 先に、目印の対がすべてのファイルで合っていることを確かめる（途中まで書き換えた状態を残さない）。
files=()
while IFS= read -r -d '' file; do
    files+=("$file")
done < <(find "$dir/src" "$dir/specs" "$dir/proofs" -type f \( -name '*.rt' -o -name '*.antt' \) -print0 | sort -z)
for file in "${files[@]}"; do
    if ! awk '
        /T2-ONLY-BEGIN/ { if (open) { bad = 1 } open = 1; next }
        /T2-ONLY-END/ { if (!open) { bad = 1 } open = 0; next }
        END { exit (bad || open) ? 1 : 0 }
    ' "$file"; then
        echo "目印の BEGIN と END が対になっていない: ${file#"$dir"/}" >&2
        exit 1
    fi
done

removed=0
for file in "${files[@]}"; do
    if head -n 1 "$file" | grep -q 'T2-ONLY-FILE'; then
        rm "$file"
        echo "取り除いたファイル: ${file#"$dir"/}"
        removed=$((removed + 1))
        continue
    fi
    ranges=$(grep -c 'T2-ONLY-BEGIN' "$file" || true)
    if [ "$ranges" != 0 ]; then
        awk '/T2-ONLY-BEGIN/ { skip = 1 } !skip { print } /T2-ONLY-END/ { skip = 0 }' "$file" > "$file.tmp"
        mv "$file.tmp" "$file"
        echo "取り除いた範囲: ${file#"$dir"/}（$ranges か所）"
        removed=$((removed + ranges))
    fi
done

if grep -R -n 'T2-ONLY' "$dir/src" "$dir/specs" "$dir/proofs"; then
    echo "目印が残っている" >&2
    exit 1
fi
if [ "$removed" = 0 ]; then
    echo "取り除くものが1つもなかった" >&2
    exit 1
fi
