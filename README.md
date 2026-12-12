# yomikurabe

Re:VIEWで書かれた翻訳原稿の英語原文と日本語訳を左右に並べて読み比べ、行を選んでGitHub issueの下書きを作り、GitHubの新規issue画面を開くローカルWebツール。訳文のレビュー候補（以下、findings）をJSONで置くと、該当行に重ねて表示する。

## 必要なもの

- Ruby（版は`.ruby-version`）とBundler
- git
- GitHub CLI（`gh`）。既存issueの一覧を取るのに使う。起票先のrepoを読める権限で`gh auth login`しておく。
- Claude Code（`claude`）。画面の「Claudeに聞く」と「原文と照合」で使う。使わないなら不要。

## 原稿の形式

Re:VIEWの原稿repoで、英語原文を`#@#`で始まるコメント行に置き、その直後に日本語訳を置く対訳形式を読む。

```
#@#== The Old Desk
== 古い机

#@# The drawer of the old wooden desk was open.
#@# [訳注：ここに訳者のメモを書ける。
#@# 複数行にまたがってよい。]
木の机の古い引き出しが開いていた。
```

- 空行で区切られたまとまりを段落とし、`#@#`行の段落と、その直後の訳文の段落を1つの組にする。
- `#@#`行のうち、`[`で始まる行から`]`で終わる行までは訳注として扱い、原文に含めない。
- 章の並びはcatalogファイルから読む。catalogファイルは、原稿repo直下の`config.yml`の`catalogfile`、なければ`catalog.yml`。章番号は、catalogの`CHAPS`（部の下の章を含む）に並んだ順に数える。
- `@<w>{}`と`@<wb>{}`は、`config.yml`の`words_file`に書かれたCSV（1列目がキー、2列目が展開後の文字列）で展開する。`words_file`がなければ展開しない。
- 章のidは、章のファイル名から拡張子を除いたもの（`ch02.re`なら`ch02`）。

## インストール

```
git clone https://github.com/minishibakobo/yomikurabe.git
cd yomikurabe
bundle config set --local path vendor/bundle
bundle install
```

## 対象の設定ファイル

読み比べる原稿ごとにYAMLの設定ファイルを1つ作る。置き場所は自由で、yomikurabeのrepo直下に`targets/`を作って置くと、gitの管理外になる。

```
mkdir targets
```

`targets/my-book.yml`の例:

```yaml
source: ../../my-book-ja
guides:
  - STYLE.md
  - docs/review-checklist.md
```

| キー | 必須 | 内容 |
|---|---|---|
| `source` | 必須 | 原稿repoのpath |
| `repo` | 任意 | 起票先のGitHub repo（`owner/name`）。省略すると、原稿repoの`origin`から決める |
| `branch` | 任意 | issue本文の行リンクに使うbranch。省略すると、原稿repoの現在のbranch |
| `guides` | 任意 | 訳文の表記の規則や決定済みの判断を書いたファイル（`source`からの相対path）。「Claudeに聞く」と「原文と照合」で、Claudeが判断の前に読む |
| `port` | 任意 | 待ち受けるport。既定は`4567` |
| `data` | 任意 | findings、状態、下書きを置くディレクトリ。省略すると、設定ファイルと同じディレクトリにある、設定ファイル名から拡張子を除いた名前のディレクトリ（例では`targets/my-book/`） |

`source`と`data`の相対pathは、設定ファイルのあるディレクトリから解決する。Claude Codeでこのrepoを開いているなら、`yomikurabe-target`のskillで設定ファイルを作れる。

## 起動

```
bin/yomikurabe targets/my-book.yml
```

標準出力に出るURL（例: `http://127.0.0.1:4567/`）をブラウザで開く。

## 画面の使い方

### 読み比べる

- 左のサイドバーで章を選ぶ。本文は左が英語、右が日本語。
- サイドバーには章ごとに、未処理のfindingsの件数（橙）、原稿が変わって位置を見失ったfindingsの件数（赤）、タイトルに`[<章のid>]`を含むissueの件数（灰）を出す。
- 既存のissue（open、closedの両方）が触れている行に`#番号`のバッジを出す。行の手がかりは、issueの本文に含まれる訳文、本文の行の参照（`ch02.re:48-49`や`ch02.re#L48-L49`）、「」で引かれた訳文の一部。closedのバッジは灰色。

### issueの下書きを作って起票する

1. 行番号をクリックして行を選ぶ。shift+クリックで範囲を広げる。選択はURLのhash（例: `#ch02:117-119`）に残る。
2. 右ペインに下書きが開く。タイトルは`[<章のid>] `で始まる。本文は`# 内容`（章、節、行範囲へのリンク、訳文のどの箇所か）、`# 変更案`、`# 理由`、`# 現状`（選んだ訳文）の4節で、どれも編集できる。
3. 「プレビュー」で本文を確かめ、「起票」で確認画面を出し、「GitHubで開く」でGitHubの新規issue画面を新しいタブで開く。タイトルと本文は入力済みになる。本文が長すぎてURLに入らないときは、本文をクリップボードにコピーするので、GitHubの本文欄に貼り付ける。
4. GitHubでissueを作ったあと、サイドバーの「再読込」を押す。タイトルが同じで、本文に同じ行へのリンクがあるissueが見つかると、下書きは起票済みになり、元のfindingも起票済みになる。

開いた下書きは`<data>/drafts/`に残り、サイドバーの「未送信の下書き」に並ぶ。クリックすると章と行範囲を選び直してフォームに戻り、「下書きを保存」「GitHubで開き直す」「破棄」ができる。

### Claudeに聞く

「Claudeに聞く」は、選んだ範囲の原文と訳文を`claude -p`に渡し、引っかかる点と変更案を右ペインに出す。回答は本文に自動では入らない。

### 原稿の更新に追う

- 「原稿を更新」は、原稿repoで`git pull --ff-only`を実行し、前後の版（commit）を「aaa1111 → bbb2222（3 commits）」の形で出す。
- 章を初めて開いたときの版を、その章の基準の版として記録する。基準の版から変わった行は色付きで示し、章の上部に変わった行数、「次の差分」、「既読にする」を出す。「既読にする」で基準が現在の版になる。

## findings

findingsは任意で、置かなくても読み比べと起票はできる。`<data>/findings/<章のid>.json`に、次の形式の配列を置く。

```json
[
  {
    "id": "ch02-078-a",
    "file": "ch02.re",
    "line": 78,
    "end_line": 78,
    "current": "その日、…古い木の机の引き出し…",
    "original": "the drawer of the old wooden desk",
    "problem": "「古い」が「木」にかかるようにも読める。",
    "reason": "「木の机の古い引き出し」とすると、「古い」が引き出しにかかることがはっきりする。",
    "proposals": ["木の机の古い引き出し"],
    "confidence": "high",
    "note": "修飾語の位置"
  }
]
```

| キー | 必須 | 内容 |
|---|---|---|
| `id` | 必須 | 章の中で重複しない文字列 |
| `file` | 必須 | 原稿のファイル名 |
| `line` | 必須 | 訳文の開始行（原稿ファイルの行番号） |
| `end_line` | 任意 | 訳文の終了行（`line`以上）。省略すると`line`と同じ |
| `current` | 必須 | 該当する現在の訳文。`…`で中略してよく、区切った各断片がその順に該当行に現れる |
| `original` | 任意 | 対応する英語 |
| `problem` | 必須 | 何が引っかかるか |
| `proposals` | 必須 | 変更案の配列。なければ空配列 |
| `reason` | 任意 | 変更案のほうがよい理由。下書きの`# 理由`に入る |
| `confidence` | 必須 | `high` / `medium` / `low` |
| `note` | 任意 | 根拠にした規則など |

- 該当行の右端にconfidence色のマーカーを出す。クリックで問題、変更案、理由を表示し、「この候補で下書き」「原文と照合」「却下」を選べる。「この候補で下書き」は、行範囲を選び、タイトル、変更案、理由、現状を埋めた下書きを作る。
- 「原文と照合」と章の上部の「この章の未処理を照合」は、findingが原文に照らして妥当かを`claude -p`に判定させ、マーカーに印を付ける（妥当は緑の輪、根拠が弱いものは灰色の輪、誤りは灰色の取り消し線、判定できないものは橙の輪）。
- 原稿の更新で`current`が元の行に見つからないときは、同じファイルの近い行に寄せて「行が移動」と出す。どこにも見つからないときは「原稿が変わった（直された可能性）」として章の先頭に並べる。
- 状態（未処理、却下、起票済み）はfindingの`id`ごとに記録する。却下したものは「未処理に戻す」で戻せる。
- Claude Codeでこのrepoを開いているなら、`yomikurabe-findings`のskillでfindingsを書き出せる。

## データの置き場所

設定ファイルの`data`のディレクトリに、次のものを置く。

| path | 内容 |
|---|---|
| `findings/<章のid>.json` | findings |
| `state.json` | findingsの状態 |
| `verifications.json` | 「原文と照合」の結果 |
| `reading.json` | 章ごとの基準の版 |
| `drafts/` | 開いた下書き（`<id>.json`と`<id>.md`） |

同じ`data`を使うyomikurabeは同時に1つだけ起動できる。

## 安全のための制約

- `127.0.0.1`だけで待ち受け、`Host`が`127.0.0.1:<port>`か`localhost:<port>`でない要求は拒否する。状態を変える要求は、`Content-Type: application/json`であること、画面に埋め込まれた起動ごとのトークンを持つこと、Originがあれば同じOriginであることを求める。
- 原稿repoへの書き込みは`git pull --ff-only`だけ。
- `claude -p`には、ファイルを読むツールだけを許し、読める範囲を一時ディレクトリと原稿repoに限る。MCPサーバー、session保存、userの設定は使わない。

## テスト

```
bundle exec rake test
```

`public/app.js`のtestにNode.jsを使う。
