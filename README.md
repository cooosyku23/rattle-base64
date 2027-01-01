# rattle-base64

`decode(encode(x)) = x` だけでなく、書き方が1通りしかないことまで証明した Base64 です。
[Rattle](https://github.com/anthropics/rattle)（Rust に似た、証明付きの言語）で書いた、厳密な Base64 エンコーダ／デコーダと、その証明です。

往復（`decode(encode(x)) = x`）を証明しただけでは、正しいデコーダとは言い切れません。
たとえば `Zg==` と `Zh==` の両方を `"f"` として受け付けるデコーダも、往復の性質は満たします。
このリポジトリは、そのことを手元や CI で確かめられる教材です。
デコーダの判定を1か所変えると、往復の証明は通ったまま、「書き方が1通り」の証明だけが落ちます。

設計書は [docs/SPEC.md](docs/SPEC.md) です。

## 証明している性質

公開 API は次の2つです（[src/lib.rt](src/lib.rt)）。

```
pub fn encode(x: &[u8]) -> Vec<u8>
pub fn decode(s: &[u8]) -> Option<Vec<u8>>
```

どちらにも `requires`（呼び出し側が満たす前提）はありません。次の性質を、この2つの関数の契約として証明しています。

| | 性質 | 契約での述べ方 |
|---|---|---|
| T1 往復 | すべてのバイト列 `x` について、`decode(encode(x)) = Some(x)` | `decode` の `ensures round_trip`：`s` が `x` の符号化に等しいなら、結果は `Some x` |
| T2 書き方が1通り | すべての `s` と `x` について、`decode(s) = Some(x)` ならば `encode(x) = s` | `decode` の `ensures canonical`：結果が `Some x` なら、`x` の符号化は `s` に等しい |
| T3 必ず終わる | すべての入力について、パニックせず、必ず停止する | `#[total]` |
| T4 範囲と桁あふれ | 表引き、`Vec` への読み書き、算術演算は、どれも範囲内・桁あふれなし | Rattle が通常の添字と演算に課す証明 |
| T5 長さ | `\|encode(x)\| = 4⌈\|x\|/3⌉`。`decode(s) = Some(x)` のとき `\|x\| = 3(\|s\|/4) − (s の末尾の = の数)` | `encode` の `ensures size`、`decode` の `ensures size` |

- 「`x` の符号化」は、[specs/Lib.antt](specs/Lib.antt) の参照仕様 `encode` のことです。RFC 4648 の手順を、表もビット演算も使わずに、割り算と余りで素直に書いたものです。実装の `encode` は、結果がこの参照仕様に等しいこと（`ensures spec`）を証明しています。
- `decode` の参照仕様はありません。`encode` の参照仕様を決めれば、T1 と T2 の2つだけで `decode` の結果は1つに決まるからです。
- 実際に `encode` と `decode` を続けて呼ぶ関数（`round_trip` と `encodes_back`）でも、T1 と T2 を確かめています。
- 長さの補題（すべての `x` について、参照仕様の出力の長さは `4⌈|x|/3⌉`）は、[proofs/Spec.antt](proofs/Spec.antt) の `encode-length` として、契約とは別に証明しています。

T2 があるので、余りビットを無視する寛容なデコーダ（`Zh==` を `"f"` として受け付けるもの）は排除されます。

**前提と、対象外**

- 対象は x86-64 Linux（`usize` が64ビット）です。
- T3 は、スタックやヒープが尽きたときの強制終了と、スレッドが飢えたときを含みません。
- 証明は、Rattle のコンパイラが検査したものです。コンパイラは非公式のビルド済みのものを使っています（「動く環境と、ビルド・証明・テストの手順」の節）。

**証明が示さないこと**

証明が示すのは、実装が参照仕様に一致することと、T1〜T5 です。
参照仕様そのものが RFC 4648 どおりか（たとえば文字表の並び順）は、証明では示せません。
これは、[src/lib.rt](src/lib.rt) の通常テスト（14件）で確かめています。

- RFC 4648 10節の例（`""`、`"f"`〜`"foobar"`）
- 端の値（`AAAA`、`++++`、`////`）
- 64文字すべてを使う例。48バイトの期待値は、この実装ではなく coreutils の `base64 -d` で作りました。
- 受け付けない例16個（長さが4の倍数でない、パディングがない、余りビットが0でない、`=` の位置が不正、URL-safe の文字、改行・空白・タブ、値 `0xFF` のバイト）

## 厳密版であること

**対象**

- RFC 4648 4節の標準アルファベット（`A–Z`、`a–z`、`0–9`、`+`、`/`）
- パディングの `=` は必須
- 入力の全体を1回で処理する（バイト列 ↔ バイト列）

**対象外（受け付けないか、実装していない）**

- URL-safe 版のアルファベット
- パディングを省いた形
- 改行・空白・タブなどの区切り文字（読み飛ばしもしない）
- ストリーミング
- 速度の比較と、SIMD などの高速化（速さは主張しません）
- Rattle の `String`／`&str` 型（入出力はバイト列だけ）

## デモ：判定を1か所変えると、T2 の証明だけが落ちる

`decode` は、最後のブロックの余りビットが0かどうかを、次の1行で判定しています。

```
let is_canonical = spare == 0;
```

[demo/break-canonical.patch](demo/break-canonical.patch) は、この右辺を `true` に変えます。変えるのは、この1行だけです（1行を1行に置き換える）。
契約、証明、参照仕様は変えません。

```diff
-    let is_canonical = spare == 0;
+    let is_canonical = true;
```

こうすると、`decode` は `Zh==` も `"f"` として受け付けるようになります。このとき、次のことが起きます。

- **落ちる証明は1つだけ**です。`decode` の契約 `canonical`（T2）の証明で、[proofs/Canonical.antt](proofs/Canonical.antt) の `decode-returns-clause-canonical` です。
- **T1・T3・T4・T5 の証明は、そのまま通ります。** これは、T2 のためだけの部分を取り除いたビルド（下の「ビルドA」）が成功することで確かめます。
- **反例が実際に動きます。** `decode(b"Zh==")` は `Some(b"f")` を返しますが、`encode(b"f")` は `b"Zg=="` で、`b"Zh=="` ではありません（[demo/counterexample/](demo/counterexample/)）。

### 確かめ方

スクリプトを1つ実行します。

```bash
RATTLE_WORKSPACE=/path/to/rattle/rattle demo/verify-demo.sh
```

`RATTLE_WORKSPACE` には、Rattle のソースを取得したフォルダの中の、`MODULE.bazel` がある `rattle` フォルダを指定します（環境の準備は「動く環境と、ビルド・証明・テストの手順」の節）。

スクリプトは、一時フォルダにリポジトリの中身を写して、そこでだけ作業します。リポジトリのファイルは変えません。次の順に確かめ、1つでも満たされなければ、0 でない終了コードで終わります。

1. 正常な状態で、すべての証明と通常テストが通る。反例テストは、この状態では落ちる。
2. パッチを当てる。
3. パッチ後のソースそのもの（ビルドB）で、`decode-returns-clause-canonical` だけが落ちる。T2 のためだけの部分を取り除いたもの（ビルドA）は通る。
4. 反例テストが通る。
5. パッチを戻すと、すべての証明と通常テストがまた通る。

**ビルドAとビルドB**

- ビルドBは、リポジトリのソースそのものです。T1〜T5 をすべて検査します。
- ビルドAは、ソースの写しから、T2 のためだけの部分を機械的に取り除いたものです（[demo/make-build-a.sh](demo/make-build-a.sh)）。T1・T3・T4・T5 を検査します。
- 取り除く範囲は、ソースの中の目印のコメント（`T2-ONLY-BEGIN`〜`T2-ONLY-END`、`T2-ONLY-FILE`）で示しています。`decode` の `canonical` の節、補助関数の T2 の向きの節、ループの不変条件の T2 の向きの部分、`proofs/Canonical.antt`、`encodes_back` です。

**手順3で確かめていること**

「ビルドが失敗した」だけでは、依存関係のエラーや構成の誤りと区別できません。スクリプトは、ビルドBの出力から次の4つを確かめます。

- 終了コードが1（Bazel の「ビルドの失敗」）
- Rattle の `error:` の行が1行
- Bazel の `ERROR:` の行が2行で、「証明の検査の失敗」と「ビルドの未完了」が1行ずつ
- 落ちた証明が、`proofs/Canonical.antt` の `decode-returns-clause-canonical` の1つだけ

落ちたときの表示は、次のとおりです（CI の出力からの抜粋。長い行の続きと、一部の行を省いています）。

```
error: prove a part of the goal as a lemma of its own, with fewer hypotheses in reach; …
  --> proofs/Canonical.antt:39:60
39 |         let zero : known.in-Some-read_last.field-0.0 ≡ 0 = grind auto in
      `grind` stopped at its own limit of ways to fit one lemma to the terms in sight, so the goal may hold. By the facts that it had used, the goal fails, where it asks for `known.in-Some-read_last.field-0.0 ≡ 0`, at `known.in-Some-read_last.field-0.0` = `1`, …
found 1 error
```

- 39行目は、T2 の証明の中で「`Some` を返すなら、余りビットは0」を導いている行です。パッチの前は、判定の式 `spare == 0` からこれが導けます。パッチの後は判定が `true` なので、導けません。
- `known.in-Some-read_last.field-0.0` は、余りビットの値です。出力は、余りビットが `1` のときに目標が破れる、と反例を示しています。
- 文面は「証明を探す手続きが自分の上限で止まった（so the goal may hold）」という言い方ですが、この目標は実際に成り立ちません。手順4の反例テストが、そのことを実行して示します。
- この証明は手で書いたものなので、出力には証明の名前が出ず、ファイルの位置（`proofs/Canonical.antt:39:60`）だけが出ます。スクリプトは、その位置からさかのぼって最後の `pub 名前` を、落ちた証明の名前として取り出します。

### 手で試す場合

```bash
# 正常な状態。証明とコンパイル、テスト。
bazel build --override_module=rattle="$RATTLE_WORKSPACE" //:base64
bazel test --override_module=rattle="$RATTLE_WORKSPACE" //:base64_test

# パッチを当てると、証明が落ちる。
patch -p1 < demo/break-canonical.patch
bazel build --override_module=rattle="$RATTLE_WORKSPACE" //:base64

# 反例テスト。このクレートは証明を省いてビルドする（依存先の本体の証明も省かれる）。
bazel test --override_module=rattle="$RATTLE_WORKSPACE" //demo/counterexample:counterexample_test

# 元に戻す。
patch -p1 -R < demo/break-canonical.patch
```

手で試すと、リポジトリのファイルが書き換わり、`bazel-*` のリンクができます。`demo/verify-demo.sh` は、どちらも起こしません。

## 動く環境と、ビルド・証明・テストの手順

**環境**

- Rattle は、AVX2 のある x86-64 Linux だけに対応しています。このリポジトリのビルド・証明・テストは、GitHub Actions の `ubuntu-24.04` ランナー（4コア、メモリ15GiB）で確かめています。ほかの環境では確かめていません。
- Rattle のソースは、コミット [`3237c1496bb7566637d2bacf51c67d8c984d4e56`](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56) を使います。
- Bazel は 9.3.1 です（[.bazelversion](.bazelversion)）。`demo/verify-demo.sh` は、ほかに `bash`、`patch`、`tar`、`awk`、`diff` と、`sed`・`grep`・`find`・`mktemp` などの基本的なコマンドを使います。

**コンパイラは非公式のビルドです**

下の action の README によると、Rattle には公式のバイナリの配布がありません。Rattle の README は、コンパイラを自分で作るのに、12コア・メモリ32GiB で4〜6時間かかると書いています。このリポジトリの CI は、第三者が配布しているビルド済みのコンパイラを使っています。

- 使っている action：[`CS21B043/setup-rattle`](https://github.com/CS21B043/setup-rattle) の `v1.0.3`。コミット `0f790c421bc7aa635cd3db409cca551f849e0fa5` で固定しています。
- コンパイラの SHA-256：`f33002fbf311d44a0c1d4df229dbcbed5bdb06e401a992fb12f615fdc35747e0`。action が、実行のたびに照合します。
- したがって、ここでの「証明した」は、このバイナリが Rattle のコンパイラとして正しく動いていることを前提にしています。自分でビルドしたコンパイラでの確認は、していません。

**CI**

[.github/workflows/ci.yml](.github/workflows/ci.yml) は、ブランチへの push で動き、`demo/verify-demo.sh` を実行します。マージは行いません。
正常な状態の証明と通常テスト、パッチで落ちる証明、反例テストを、すべてこのスクリプトで確かめます。
加えて、スクリプトが成功したときも失敗したときも、リポジトリの作業ツリーが変わらないことを確かめます。

所要時間は、標準ライブラリの証明結果がキャッシュにある状態で、スクリプトが約1〜2分、ジョブ全体が約2分半〜3分半でした。キャッシュがない状態での時間は、このスクリプトでは測っていません。参考として、このブランチの最初の実行（キャッシュなし。小さな仮の関数1つをビルドしただけのもの）は、ジョブ全体で約14分でした。

**手元で実行する場合**

条件を満たす Linux で、Rattle のソースと、コンパイラを用意します（Rattle の [README](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/README.md) を参照）。そのうえで、「デモ」の節のスクリプトか、手で試す手順を実行します。
Rattle の場所は、`MODULE.bazel` には書かず、`--override_module=rattle=…` で渡します。

## ほかの Rattle 製 Base64

「書き方が1通り」にあたる性質を証明したと書いている Rattle 製の Base64 は、ほかにもあります。次の2つは、README を読んで確かめたもので、実行はしていません。

- [jiayaoqijia/base64ct-rattle](https://github.com/jiayaoqijia/base64ct-rattle)：Rust の `base64ct` の移植です。8種類のアルファベットや、行で区切られたテキストを扱います。`decode` が受け付けるのは `encode` が書くテキストだけであることを証明した、と書いています。
- [jowharshamshiri/basilisk](https://github.com/jowharshamshiri/basilisk)：4種類の符号化、分割した入力、寛容な復号を備えたライブラリです。復号したものを符号化すると同じテキストに戻ることから、値ごとに書き方が1通りである、と書いています。

どちらも、実用のためのライブラリです。このリポジトリは、機能を標準アルファベット・パディング必須の1種類に絞った教材です。
新しさは主張しません。判定を1か所変えると T2 の証明だけが落ちることを、スクリプト1つと CI で再現できることと、その解説が成果です。

## ファイル構成

| 場所 | 内容 |
|---|---|
| [src/lib.rt](src/lib.rt) | 実装、契約、通常テスト |
| [specs/Lib.antt](specs/Lib.antt) | `encode` の参照仕様と、契約の文が使う言葉（長さの式、バイト列であること、末尾の `=` の数） |
| [proofs/](proofs/) | 証明。`Invariants.antt` はループの不変条件、`Spec.antt` は参照仕様についての補題、`Tables.antt` は表の証明、`Encode.antt`・`Decode.antt` は関数ごとの証明、`Canonical.antt` は T2 だけのための証明 |
| [demo/](demo/) | パッチ、検証スクリプト、ビルドAを作るスクリプト、反例テスト |
| [.github/workflows/ci.yml](.github/workflows/ci.yml) | CI |
| [docs/SPEC.md](docs/SPEC.md) | 設計書。9節に、CI で確かめたことを、コミットと実行つきで書いています |

## ライセンス

Apache-2.0（[LICENSE](LICENSE)）
