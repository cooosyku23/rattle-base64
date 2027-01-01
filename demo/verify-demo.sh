#!/usr/bin/env bash
# デモ「判定を1か所変えると、T2 の証明だけが落ちる」を、まとめて確かめる（docs/SPEC.md の6.5節）。
#
# 使い方:
#   RATTLE_WORKSPACE=<Rattle のソースの rattle フォルダ> demo/verify-demo.sh
#
# 一時的な作業領域にリポジトリの中身を写し、そこでだけビルド・パッチ・取り除きを行う。
# リポジトリのファイルは変えない。1つでも確かめが満たされなければ、0 でない終了コードで終わる。
#
#   1. 正常な状態で、すべての証明と通常テストが通る（反例テストは、この状態では落ちる）。
#   2. demo/break-canonical.patch を当てる。
#   3. ビルドB（パッチ後のソースそのもの）で、decode の canonical の証明だけが落ちる。
#      ビルドA（T2 のためだけの部分を除いたもの）は通る。
#   4. 反例テストが通る。
#   5. パッチを戻すと、すべての証明と通常テストがまた通る。
set -euo pipefail

# 落ちるはずの証明（docs/SPEC.md の6.3節の表の1行目）。decode の T2 にあたる契約 `canonical` の証明。
EXPECTED_FILE="proofs/Canonical.antt"
EXPECTED_PROOF="decode-returns-clause-canonical"

# 確かめ用。パッチを差し替えて、期待が外れたときにスクリプトが失敗することを確かめるのに使う。
PATCH_FILE=${VERIFY_DEMO_PATCH:-}

usage() {
    cat >&2 <<'USAGE'
使い方:
  RATTLE_WORKSPACE=<Rattle のソースの rattle フォルダ> demo/verify-demo.sh

RATTLE_WORKSPACE には、Rattle のソースを取得したフォルダの中の、MODULE.bazel がある
`rattle` フォルダを指定します。bazel（または bazelisk）にパスが通っている必要があります。
USAGE
}

fail() {
    echo "" >&2
    echo "失敗: $*" >&2
    exit 1
}

heading() {
    echo ""
    echo "================================================================"
    echo "$*"
    echo "================================================================"
}

if [ -z "${RATTLE_WORKSPACE:-}" ]; then
    echo "RATTLE_WORKSPACE が設定されていません。" >&2
    usage
    exit 2
fi
if [ ! -f "$RATTLE_WORKSPACE/MODULE.bazel" ]; then
    echo "RATTLE_WORKSPACE に MODULE.bazel がありません: $RATTLE_WORKSPACE" >&2
    usage
    exit 2
fi
if ! command -v bazel > /dev/null; then
    echo "bazel が見つかりません。" >&2
    usage
    exit 2
fi
RATTLE_WORKSPACE=$(cd "$RATTLE_WORKSPACE" && pwd -P)

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
if [ -z "$PATCH_FILE" ]; then
    PATCH_FILE="$repo/demo/break-canonical.patch"
fi
[ -f "$PATCH_FILE" ] || fail "パッチがない: $PATCH_FILE"
PATCH_FILE=$(cd "$(dirname "$PATCH_FILE")" && pwd -P)/$(basename "$PATCH_FILE")

tmp=$(mktemp -d "${TMPDIR:-/tmp}/verify-demo.XXXXXX")
work="$tmp/work"        # ここでビルドする
pristine="$tmp/pristine" # 写した時点の中身。パッチを戻した後の照合に使う
patched="$tmp/patched"   # パッチ後のソースの控え。ビルドAを作った後に戻すのに使う
logs="$tmp/logs"

cleanup() {
    status=$?
    trap - EXIT
    if [ -d "$work" ]; then
        # Bazel のサーバーを止め、この作業領域のために作られた出力も消す。
        (cd "$work" && { bazel clean --expunge || bazel shutdown; } > /dev/null 2>&1) || true
    fi
    chmod -R u+w "$tmp" 2> /dev/null || true
    rm -rf "$tmp"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# リポジトリの中身のうち、ビルドに要るものだけを写す。
copy_sources() {
    mkdir -p "$1"
    (cd "$repo" && tar -cf - MODULE.bazel BUILD.bazel .bazelversion src specs proofs demo) | (cd "$1" && tar -xf -)
}
copy_sources "$work"
copy_sources "$pristine"
: > "$work/.scratch-copy" # demo/make-build-a.sh に、写しであることを示す
mkdir -p "$logs"

# bazel を作業領域で実行し、出力をログに取る。終了コードを返す。
run_bazel() {
    local log=$1
    shift
    local status=0
    (cd "$work" && bazel "$@") > "$log" 2>&1 || status=$?
    return "$status"
}
build_args=(--override_module=rattle="$RATTLE_WORKSPACE" --color=no --curses=no)

show_log() {
    echo "---- ログ（$1）ここから ----"
    cat "$1"
    echo "---- ログ ここまで ----"
}

# ログから、落ちた証明を1行に1つ取り出す。形は2つある（docs/SPEC.md の9節8）。
#   - 既定の戦術が解けなかった目標: "error: `関数` has goals …" の後の "goal 名前, line …" → 「関数 <関数> <目標>」
#   - proofs/ の手書きの証明:        "--> proofs/ファイル.antt:行:桁" → その行より前で最後の `pub 名前` → 「<ファイル> <名前>」
refused_proofs() {
    local log=$1 root=$2
    awk '
        /^error: `[^`]+` has goals/ { fn = $0; sub(/^error: `/, "", fn); sub(/`.*/, "", fn); next }
        /^error/ { fn = "" }
        /^ +goal / { goal = $2; sub(/,$/, "", goal); print "goal", fn, goal }
        /^ +--> [^ ]+\.antt:[0-9]+/ { print "antt", $2 }
    ' "$log" | while read -r kind first second; do
        if [ "$kind" = goal ]; then
            echo "関数 $first $second"
        else
            file=${first%%:*}
            line=${first#*:}
            line=${line%%:*}
            name=$(head -n "$line" "$root/$file" | awk '/^pub [^ ]+/ { name = $2 } END { print name }')
            echo "$file ${name:-?}"
        fi
    done
}

count_lines() {
    grep -c "$1" "$2" || true
}

# 正常な状態の確かめ（手順1と5で使う）。テストの「N passed, 0 failed」の行を passed_line に入れる。
passed_line=""
check_normal() {
    local label=$1
    echo "[$label] すべての証明（bazel build //:base64。テストの関数の証明を含む）"
    local start=$SECONDS
    if ! run_bazel "$logs/$label-build.log" build "${build_args[@]}" //:base64; then
        show_log "$logs/$label-build.log"
        fail "[$label] 証明が通らなかった"
    fi
    [ "$(count_lines '^error' "$logs/$label-build.log")" = 0 ] || { show_log "$logs/$label-build.log"; fail "[$label] error: の行がある"; }
    echo "  通った（$((SECONDS - start)) 秒）"
    echo "[$label] 通常テスト（bazel test //:base64_test）"
    start=$SECONDS
    if ! run_bazel "$logs/$label-test.log" test "${build_args[@]}" --test_output=all //:base64_test; then
        show_log "$logs/$label-test.log"
        fail "[$label] 通常テストが通らなかった"
    fi
    passed_line=$(grep -E '^[0-9]+ passed, [0-9]+ failed$' "$logs/$label-test.log" | tail -n 1 || true)
    case "$passed_line" in
        "0 passed, "*) fail "[$label] テストが1件も実行されていない" ;;
        *" passed, 0 failed") ;;
        *) show_log "$logs/$label-test.log"; fail "[$label] テストの結果の行が想定と違う: '$passed_line'" ;;
    esac
    echo "  通った: $passed_line（$((SECONDS - start)) 秒）"
}

total_start=$SECONDS

# ---------------------------------------------------------------- 手順1
heading "手順1: 正常な状態で、すべての証明と通常テストが通る"
step_start=$SECONDS
check_normal "手順1"
normal_passed=$passed_line

echo "[手順1] 反例テストは、パッチを当てていない本体に対しては落ちる"
status=0
run_bazel "$logs/counterexample-before.log" test "${build_args[@]}" --test_output=all \
    //demo/counterexample:counterexample_test || status=$?
# bazel test は、ビルドは通ってテストが落ちたとき 3 を返す。
if [ "$status" != 3 ]; then
    show_log "$logs/counterexample-before.log"
    fail "[手順1] 反例テストの終了コードが 3（テストの失敗）ではない: $status"
fi
{ grep -E '^(ok|FAILED) +|^[0-9]+ passed, [0-9]+ failed$' "$logs/counterexample-before.log" || true; } | sed 's/^/  /'
grep -q -E '^FAILED +[^ ]*decode_accepts_text_with_spare_bits' "$logs/counterexample-before.log" \
    || { show_log "$logs/counterexample-before.log"; fail "[手順1] 落ちたのが decode_accepts_text_with_spare_bits ではない"; }
grep -q -E '^ok +[^ ]*encode_gives_another_text' "$logs/counterexample-before.log" \
    || fail "[手順1] encode_gives_another_text が通っていない"
grep -q '^1 passed, 1 failed$' "$logs/counterexample-before.log" \
    || fail "[手順1] 反例テストの結果が「1 passed, 1 failed」ではない"
echo "  想定どおり落ちた（Zh== は受け付けられない）"
echo "手順1 の所要時間: $((SECONDS - step_start)) 秒"

# ---------------------------------------------------------------- 手順2
heading "手順2: パッチを当てる（$(basename "$PATCH_FILE")）"
step_start=$SECONDS
removed_lines=$(grep -c '^-[^-]' "$PATCH_FILE" || true)
added_lines=$(grep -c '^+[^+]' "$PATCH_FILE" || true)
patched_files=$(grep -c '^+++ ' "$PATCH_FILE" || true)
echo "パッチが変えるファイル: $(sed -n 's/^+++ [^/]*\///p' "$PATCH_FILE" | tr '\n' ' ')"
echo "パッチの変更行数: $removed_lines 行を $added_lines 行に置き換える（ファイル $patched_files 個）"
{ grep '^[-+][^-+]' "$PATCH_FILE" || true; } | sed 's/^/  /'
if ! (cd "$work" && patch -p1 --dry-run < "$PATCH_FILE") > "$logs/patch-dry-run.log" 2>&1; then
    show_log "$logs/patch-dry-run.log"
    fail "[手順2] パッチが当たらない"
fi
(cd "$work" && patch -p1 < "$PATCH_FILE") | sed 's/^/  /'
if find "$work/src" "$work/specs" "$work/proofs" \( -name '*.orig' -o -name '*.rej' \) | grep -q .; then
    fail "[手順2] パッチの当たり方が不完全（.orig か .rej が残った）"
fi
changed=$(diff -r "$pristine/src" "$work/src" | grep -c '^[<>]' || true)
echo "実際に変わった行: 元の $(diff -r "$pristine/src" "$work/src" | grep -c '^<' || true) 行、後の $(diff -r "$pristine/src" "$work/src" | grep -c '^>' || true) 行"
[ "$changed" != 0 ] || fail "[手順2] パッチを当てても何も変わっていない"
for sub in specs proofs demo BUILD.bazel MODULE.bazel; do
    diff -r "$pristine/$sub" "$work/$sub" > /dev/null || fail "[手順2] パッチが src/ のほか（$sub）を変えた"
done
mkdir -p "$patched"
(cd "$work" && tar -cf - src specs proofs) | (cd "$patched" && tar -xf -)
echo "手順2 の所要時間: $((SECONDS - step_start)) 秒"

# ---------------------------------------------------------------- 手順3
heading "手順3: $EXPECTED_FILE の $EXPECTED_PROOF（decode の canonical の証明）だけが落ちる"
step_start=$SECONDS
echo "[手順3] ビルドB（パッチ後のソースそのもの）"
status=0
# --jobs=1: 本体の証明とテストの関数の証明は別の検査で、同じ証明で落ちる。1つずつ実行して、表示が重ならないようにする。
run_bazel "$logs/patched-b.log" build "${build_args[@]}" --jobs=1 //:base64 || status=$?
awk '/^error/ { on = 1 } /^Target |^Use --verbose_failures|^INFO/ { on = 0 } /^\[[0-9, \/]+\]/ { next } on' "$logs/patched-b.log" | sed 's/^/  | /'
rattle_errors=$(count_lines '^error' "$logs/patched-b.log")
bazel_errors=$(count_lines '^ERROR' "$logs/patched-b.log")
theorem_errors=$(grep -c -E '^ERROR: .*Checking the theorem of //:base64(\.tests)? failed' "$logs/patched-b.log" || true)
stopped_errors=$(count_lines '^ERROR: Build did NOT complete successfully' "$logs/patched-b.log")
refused_proofs "$logs/patched-b.log" "$work" > "$logs/patched-b-refused.txt"
echo "  終了コード: $status"
echo "  Rattle の error: の行数: $rattle_errors"
echo "  Bazel の ERROR: の行数: $bazel_errors（証明の検査の失敗 $theorem_errors、ビルドの未完了 $stopped_errors）"
echo "  落ちた証明:"
sed 's/^/    /' "$logs/patched-b-refused.txt"
bad=""
[ "$status" = 1 ] || bad="$bad 終了コードが 1 ではない。"
[ "$rattle_errors" = 1 ] || bad="$bad error: の行が1行ではない。"
[ "$bazel_errors" = 2 ] && [ "$theorem_errors" = 1 ] && [ "$stopped_errors" = 1 ] || bad="$bad ERROR: の行が想定の2行ではない。"
[ "$(cat "$logs/patched-b-refused.txt")" = "$EXPECTED_FILE $EXPECTED_PROOF" ] || bad="$bad 落ちた証明が $EXPECTED_FILE の $EXPECTED_PROOF だけではない。"
if [ -n "$bad" ]; then
    show_log "$logs/patched-b.log"
    fail "[手順3] ビルドB:$bad"
fi
echo "  想定どおり: 落ちたのは $EXPECTED_FILE の $EXPECTED_PROOF だけで、ほかにエラーはない"

echo "[手順3] ビルドA（パッチ後のソースから、T2 のためだけの部分を除いたもの）"
bash "$work/demo/make-build-a.sh" "$work" > "$logs/make-build-a.log" 2>&1 \
    || { show_log "$logs/make-build-a.log"; fail "[手順3] T2 のためだけの部分を取り除けなかった"; }
sed 's/^/  /' "$logs/make-build-a.log"
start=$SECONDS
if ! run_bazel "$logs/patched-a.log" build "${build_args[@]}" //:base64; then
    show_log "$logs/patched-a.log"
    fail "[手順3] ビルドAが通らなかった（T1・T3・T4・T5 のどれかが落ちた）"
fi
[ "$(count_lines '^error' "$logs/patched-a.log")" = 0 ] || { show_log "$logs/patched-a.log"; fail "[手順3] ビルドAに error: の行がある"; }
echo "  通った（$((SECONDS - start)) 秒）: T1・T3・T4・T5 の証明は、パッチの後も通る"
# ビルドAのために取り除いたものを、パッチ後のソースに戻す。
rm -rf "$work/src" "$work/specs" "$work/proofs"
(cd "$patched" && tar -cf - src specs proofs) | (cd "$work" && tar -xf -)
echo "手順3 の所要時間: $((SECONDS - step_start)) 秒"

# ---------------------------------------------------------------- 手順4
heading "手順4: 反例テストが通る（パッチ後の本体に対して）"
step_start=$SECONDS
if ! run_bazel "$logs/counterexample-after.log" test "${build_args[@]}" --test_output=all \
    //demo/counterexample:counterexample_test; then
    show_log "$logs/counterexample-after.log"
    fail "[手順4] 反例テストが通らなかった"
fi
{ grep -E '^(ok|FAILED) +|^[0-9]+ passed, [0-9]+ failed$' "$logs/counterexample-after.log" || true; } | sed 's/^/  /'
grep -q '^2 passed, 0 failed$' "$logs/counterexample-after.log" \
    || { show_log "$logs/counterexample-after.log"; fail "[手順4] 反例テストの結果が「2 passed, 0 failed」ではない"; }
echo "  通った: decode(\"Zh==\") は Some(\"f\")、encode(\"f\") は \"Zg==\" で \"Zh==\" とは違う"
echo "手順4 の所要時間: $((SECONDS - step_start)) 秒"

# ---------------------------------------------------------------- 手順5
heading "手順5: パッチを戻すと、すべての証明と通常テストがまた通る"
step_start=$SECONDS
(cd "$work" && patch -p1 -R < "$PATCH_FILE") | sed 's/^/  /'
for sub in src specs proofs; do
    diff -r "$pristine/$sub" "$work/$sub" > /dev/null || fail "[手順5] パッチを戻しても、$sub が元と同じにならない"
done
echo "  ソースは、写した時点と同じに戻った"
check_normal "手順5"
[ "$passed_line" = "$normal_passed" ] || fail "[手順5] テストの結果が手順1と違う: '$passed_line'"
echo "手順5 の所要時間: $((SECONDS - step_start)) 秒"

heading "すべての確かめが満たされた"
echo "落ちた証明: $EXPECTED_FILE の $EXPECTED_PROOF（decode の契約 canonical＝T2）"
echo "パッチの変更行数: $removed_lines 行を $added_lines 行に置き換える"
echo "通常テスト: $normal_passed"
echo "全体の所要時間: $((SECONDS - total_start)) 秒"
