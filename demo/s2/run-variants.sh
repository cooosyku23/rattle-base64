#!/usr/bin/env bash
# S2（見通しの確認）の実験をまとめて行う。後で捨てる試作。
# リポジトリのソースを1つの作業フォルダへ写し、変形した版を順にビルドして、ログと終了コードを表示する。
# 失敗を期待する版もあるので、このスクリプト自体は常に 0 で終わる。
set -u
repo=$(cd "$(dirname "$0")/../.." && pwd)
s2="$repo/demo/s2"
work="${RUNNER_TEMP:-/tmp}/s2-work"
logs="${RUNNER_TEMP:-/tmp}/s2-logs"
only="${S2_ONLY:-}"
rm -rf "$work" "$logs"
mkdir -p "$work" "$logs"
cp "$repo/MODULE.bazel" "$repo/BUILD.bazel" "$repo/.bazelversion" "$work/"
summary=()

# 作業フォルダを、リポジトリのソース（正常な版）に戻す。
reset() {
    rm -rf "$work/src" "$work/specs" "$work/proofs"
    cp -R "$repo/src" "$repo/specs" "$repo/proofs" "$work/"
}
# 作業フォルダの src と proofs を、demo/s2/名前 のものに差し替える。
use_variant() {
    reset
    rm -rf "$work/src" "$work/proofs"
    cp -R "$s2/$1/src" "$s2/$1/proofs" "$work/"
}
break_canonical() { (cd "$work" && patch -p1 < "$s2/break-canonical.patch"); }
break_helper() { (cd "$work" && patch -p1 < "$s2/helper/break-helper.patch"); }
build_a() { bash "$s2/make-build-a.sh" "$work"; }
# T2 の手書きの証明だけを外し、契約は残す（既定の戦術だけで解けるかを見る）。
drop_hand_proof() {
    rm "$work/proofs/Canonical.antt"
    sed '/T2-ONLY-BEGIN/,/T2-ONLY-END/d' "$work/proofs/Lib.antt" > "$work/proofs/Lib.antt.tmp"
    mv "$work/proofs/Lib.antt.tmp" "$work/proofs/Lib.antt"
}
# sed で1か所を置き換える。置き換わらなければ知らせる。
replace() { # ファイル 置換前（固定文字列） 置換後
    python3 - "$work/$1" "$2" "$3" <<'PY'
import sys
path, old, new = sys.argv[1:4]
text = open(path, encoding="utf-8").read()
if text.count(old) != 1:
    print(f"置き換えの対象が1か所ではない（{text.count(old)} か所）: {old}")
    sys.exit(1)
open(path, "w", encoding="utf-8").write(text.replace(old, new))
PY
}

# 落ちた証明を「どの関数のどの証明か」の形で取り出す（verify-demo.sh で使う取り出し方の試作）。
#   - 既定の戦術が解けなかった証明: `error:` の行の関数名と、`goal` の行の証明の名前。
#   - proofs/ に手で書いた証明: `-->` の行が指す .antt ファイルの行から上へ探した、直近の `pub 名前`。
# rattle/tests/programs/library_variants.sh の refused にならう。
refused() { # ログ
    awk '
        /^error: `[^`]+` has goals/ { fn = $0; sub(/^error: `/, "", fn); sub(/`.*/, "", fn); next }
        /^error/ { fn = "" }
        /^ +goal / { goal = $2; sub(/,$/, "", goal); print "goal", fn, goal }
        /^ +--> [^ ]+\.antt:[0-9]+/ { print "antt", $2 }
    ' "$1" | while read -r kind first second; do
        if [ "$kind" = goal ]; then
            echo "関数 $first の $second"
        else
            local file=${first%%:*} line=${first#*:}
            line=${line%%:*}
            echo "$file の $(head -n "$line" "$work/$file" | grep -oE '^ {0,2}pub [^ ]+' | tail -n 1 | sed 's/^ *pub //')"
        fi
    done
}

# 名前を付けてビルドし、結果を表示する。2つ目以降の引数は、bazel のサブコマンドと対象。
run() {
    local name=$1
    shift
    if [ -n "$only" ] && ! [[ " $only " == *" $name "* ]]; then
        return
    fi
    local log="$logs/$name.log" status=0 start=$SECONDS
    if [ $# -eq 0 ]; then
        set -- build //:base64
    fi
    (cd "$work" && bazel "$1" --override_module=rattle="$RATTLE_WORKSPACE" --color=no --curses=no "${@:2}") > "$log" 2>&1 || status=$?
    local errors bazel_errors
    errors=$(grep -c '^error' "$log")
    bazel_errors=$(grep -c '^ERROR' "$log")
    echo "======== 変形版 $name ========"
    sed "s/^/[$name] /" "$log"
    echo "[$name] 終了コード: $status"
    echo "[$name] Rattle の error: の行数: $errors"
    echo "[$name] Bazel の ERROR: の行数: $bazel_errors"
    echo "[$name] 秒数: $((SECONDS - start))"
    echo "[$name] ---- 要点 ----"
    grep -nE '^error|^ +goal|^ +-->|^ERROR|^warning' "$log" | sed "s/^/[$name] 要点 /"
    refused "$log" | sed "s/^/[$name] 落ちた証明: /"
    summary+=("$name: 終了コード=$status error=$errors ERROR=$bazel_errors 秒数=$((SECONDS - start))")
}

# ---- 第一案: decode の中の式
reset;                                   run main
reset; break_canonical;                  run patched
reset; build_a;                          run build-a
reset; build_a; break_canonical;         run build-a-patched
reset; break_canonical
replace src/lib.rt "return 62;" "return 61;"
                                         run double-fn
reset; break_canonical
replace src/lib.rt "let low = c1 / 16;" "let low = c1 / 32;"
                                         run double-clause
reset; drop_hand_proof;                  run auto
reset; drop_hand_proof; break_canonical; run auto-patched

# 3か所を同時に壊す: 判定（canonical）、canonical より後ろに書いた節（size）、decode1 より後ろの関数。
reset; break_canonical
replace src/lib.rt "ensures size { (b : ℕ) → result ≡ Some b → b < 256 }" "ensures size { (b : ℕ) → result ≡ Some b → b < 100 }"
cat >> "$work/src/lib.rt" <<'RT'

#[total]
pub fn after(x: u8) -> u8
    ensures wrong { result < 8 }
{
    x & 15
}
RT
                                         run triple
# 変えた部分だけを検査するコマンド（.dev）が、何を表示するか。
reset;                                   run dev run //:base64.dev
reset; break_canonical;                  run dev-patched run //:base64.dev
reset; drop_hand_proof; break_canonical; run dev-auto-patched-only run //:base64.dev -- --only decode1
# パッチの後に、使える事実の名前がどう変わるか。
reset; drop_hand_proof; break_canonical
cp "$s2/probe/Probe2.antt" "$work/proofs/Probe.antt"
replace proofs/Lib.antt "pub from" "pub mod Probe
pub from"
                                         run probe2-patched

# ---- 名前を調べる
reset; drop_hand_proof
cp "$s2/probe/Probe1.antt" "$work/proofs/Probe.antt"
replace proofs/Lib.antt "pub from" "pub mod Probe
pub from"
                                         run probe1
cp "$s2/probe/Probe2.antt" "$work/proofs/Probe.antt"
                                         run probe2

# ---- 第二案: 補助関数
use_variant helper;                          run helper
use_variant helper; break_helper;            run helper-patched
use_variant helper; build_a;                 run helper-build-a
use_variant helper; build_a; break_helper;   run helper-build-a-patched

# ---- 公開関数どうしを組み合わせて確かめる関数（SPEC 4.1）が、パッチの影響を受けないか
use_variant combo;                           run combo
use_variant combo; break_canonical;          run combo-patched
use_variant combo; build_a;                  run combo-build-a
use_variant combo; build_a; break_canonical; run combo-build-a-patched

# ---- 本体の参考: 表、スライス、ビット演算
use_variant table;                           run table
use_variant table
cp "$s2/table/TablesMixed.antt" "$work/proofs/Tables.antt"
replace proofs/Lib.antt "pub from Rattle.core.specs.Lemmas.Auto use auto as default_tactic" "pub from Rattle.core.specs.Lemmas.Auto use with_elements as default_tactic"
                                             run table-mixed
use_variant table
rm "$work/proofs/Tables.antt"
replace proofs/Lib.antt "pub mod Tables
pub from Rattle.core.specs.Lemmas.Auto use auto as default_tactic" "pub from Rattle.core.specs.Lemmas.Auto use with_elements as default_tactic"
                                             run table-auto
use_variant slice;                           run slice
use_variant slice
cp "$s2/slice/LibWithFour.antt" "$work/proofs/Lib.antt"
cp "$s2/slice/Four.antt" "$work/proofs/Four.antt"
                                             run slice-four
reset
replace src/lib.rt "to_char(b / 4)" "to_char(b >> 2)"
replace src/lib.rt "to_char((b % 4) * 16)" "to_char((b & 3) << 4)"
replace src/lib.rt "c1 % 16 == 0" "(c1 & 15) == 0"
replace src/lib.rt "let high = c0 * 4;" "let high = c0 << 2;"
replace src/lib.rt "let low = c1 / 16;" "let low = c1 >> 4;"
replace src/lib.rt "Some(high + low)" "Some(high | low)"
replace proofs/Lib.antt "pub from Rattle.core.specs.Lemmas.Auto use auto as default_tactic" "from Rattle.core.specs.Lemmas.Auto use auto
from native.Bits use bit_laws

pub ruleset default_tactic = (auto, bit_laws)"
replace proofs/Canonical.antt "from Rattle.core.specs.Lemmas.Auto use auto" "from Rattle.core.specs.Lemmas.Auto use auto
from native.Bits use bit_laws"
sed 's/grind auto/grind (auto, bit_laws)/g' "$work/proofs/Canonical.antt" > "$work/proofs/Canonical.antt.tmp"
mv "$work/proofs/Canonical.antt.tmp" "$work/proofs/Canonical.antt"
                                             run bits

# ---- #![total] とテスト関数
reset; cat "$s2/total/test_fn.rt" >> "$work/src/lib.rt"
                                             run test-plain build //:base64 //:base64_test
                                             run test-plain-run test --test_output=all //:base64_test
reset; cat "$s2/total/test_fn.rt" >> "$work/src/lib.rt"
replace src/lib.rt '#![targets("x86_64-linux")]' '#![targets("x86_64-linux")]
#![total]'
                                             run total-test build //:base64 //:base64_test
replace src/lib.rt "#[test]" "#[test]
#[partial]"
                                             run total-partial-test build //:base64 //:base64_test
                                             run total-partial-test-run test --test_output=all //:base64_test

reset; cat "$s2/total/test_fn.rt" >> "$work/src/lib.rt"
replace src/lib.rt '#![targets("x86_64-linux")]' '#![targets("x86_64-linux")]
#![total]'
replace src/lib.rt "fn rfc_example() {" "fn rfc_example()
    panics_only_if { ⊤ }
{"
                                             run total-panics-test build //:base64 //:base64_test
                                             run total-panics-test-run test --test_output=all //:base64_test

echo "======== まとめ ========"
printf '%s\n' "${summary[@]}"
exit 0
