---
name: yomikurabe-findings
description: 翻訳原稿のレビュー候補（findings）をyomikurabeの画面に重ねて表示する形式のJSONで書き出す。章を読んで訳文の引っかかる点を洗い出し、yomikurabeで読み比べながら却下か起票かを決めたいときに使う。
---

# yomikurabe-findings

原稿の章を読み、レビュー候補をyomikurabeのfindingsとして書き出す。yomikurabeは書き出されたJSONを該当行の右端にマーカーとして重ねて表示する。

## 対象の設定

yomikurabeは対象ごとの設定ファイル（YAML）で動く。書き出す前に、使う設定ファイルを読み、次の値を確かめる。

- `source`: 原稿repoのpath
- `guides`: 訳文のルールと決定済みの判断を書いたファイル（`source`からの相対path）
- `data`: データの置き場所。省略時は、設定ファイルと同じディレクトリにある、設定ファイル名から拡張子を除いた名前のディレクトリ

## 置き場所

`<data>/findings/<chapter>.json`（例: `<data>/findings/ch02.json`）。`<chapter>`は章のファイル名から拡張子を除いたもの。

## 形式

候補のオブジェクトの配列。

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
| `id` | 必須 | `<chapter>-<行3桁>-<a,b,...>`。同じ行に複数あれば`a` `b`と続ける |
| `file` | 必須 | 原稿のファイル名（`ch02.re`） |
| `line` | 必須 | 訳文の開始行（原稿ファイルの行番号） |
| `end_line` | 任意 | 訳文の終了行（`line`以上）。省略すると`line`と同じ |
| `current` | 必須 | 該当する現在の訳文。長いときは`…`で中略してよい |
| `original` | 任意 | 対応する英語 |
| `problem` | 必須 | 何が引っかかるか |
| `proposals` | 必須 | 変更案の配列 |
| `reason` | 任意 | 変更案のほうがよい理由。文字列 |
| `confidence` | 必須 | `high` / `medium` / `low` |
| `note` | 任意 | 根拠にした規則や型 |

`current`は行ずれの検出に使う。原稿が更新されて`line`の位置で見つからなくなると、yomikurabeは`current`の先頭20文字を同じファイル内で探して近い行に寄せる。見つからなければ「位置不明」として章の先頭に出す。`…`で区切った各断片が、その順に該当行に現れる文字列を書く。

## reasonの書き方

現訳の欠点でなく、変更案のほうがよい理由を肯定形で書く。主語は変更案（「〜とすると、〜が伝わる」）。1〜2文、常体。issueの`# 理由`にそのまま入る。

例: problemが「「古い」が「木」にかかるようにも読める。」、proposalsが`["木の机の古い引き出し"]`のとき、reasonは「「木の机の古い引き出し」とすると、「古い」が引き出しにかかることがはっきりする。」とする。

## 手順

1. 設定ファイルの`guides`に挙がったファイルを読む。決定済みと書かれた事項は候補にしない。
2. 対象の章の`.re`を読み、原文（`#@#`行）と訳文を対にして候補を洗い出す。行番号は`.re`ファイルの行番号を使う。
3. `<data>/findings/<chapter>.json`が既にあれば読み、同じ`id`の候補は上書き、新しい`id`は追記する。既存の別の`id`は残す。
4. JSONを書き出す。`<data>/findings/`がなければ作る。
5. `<data>/state.json`（却下、起票済みの状態）には触れない。状態はfinding idをkeyに保存されていて、書き出しの影響を受けない。

## 確かめること

- 配列のJSONとして構文が正しい。
- すべての候補に`id` `file` `line` `current` `problem` `proposals` `confidence`がある。
- 型が次のとおりである。型の違う候補は読み込み時に除外され、章の上部に「<id>: <理由>」の形でエラーが出る。
  - `id`は空でない文字列
  - `line`は整数
  - `end_line`は`line`以上の整数かnull、または省略
  - `current`は文字列
  - `problem`は文字列
  - `proposals`は文字列の配列（変更案がなければ空配列）
  - `reason`は、あれば文字列
  - `confidence`は`high`、`medium`、`low`のいずれか
- `id`が章の中で重複していない。
