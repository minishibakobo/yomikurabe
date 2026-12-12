---
name: yomikurabe-target
description: yomikurabeで読み比べる原稿ごとの設定ファイル（YAML）を作る。新しい翻訳原稿をyomikurabeで開きたいとき、設定ファイルを作り直したいときに使う。
---

# yomikurabe-target

読み比べる原稿repoを1つ決め、yomikurabeの設定ファイルを`targets/<name>.yml`に書く。`targets/`はgitの管理外で、設定とデータを対象ごとに分けて置く場所。

## yomikurabeが読める原稿

yomikurabeは、Re:VIEWの原稿に英語原文を`#@#`コメント行で並べた対訳形式だけを読む。

```
#@# The drawer of the old wooden desk was open.
木の机の古い引き出しが開いていた。
```

- 章の並びはcatalogファイル（原稿repo直下の`config.yml`の`catalogfile`、なければ`catalog.yml`）にある。
- 英語原文の段落は`#@#`行で、その直後に日本語訳の段落が続く。
- `#@#`行のうち`[`で始まり`]`で終わる範囲は訳注として扱われる。
- `@<w>{}`の展開には`config.yml`の`words_file`が使われる。

## 手順

1. 原稿repoのpathを決める。userが挙げたpathを使い、なければ聞く。
2. 形式を確かめる。catalogファイルがあること、catalogに挙がった`.re`のうち少なくとも1つに`#@#`行と、その直後の日本語の行があることを見る。合わなければ、どこが合わないかを書いて止まる。
3. 起票先とbranchを確かめる。`git -C <source> remote get-url origin`がGitHubのrepoなら`repo`は省略でき、違えば`owner/name`を書く。`git -C <source> rev-parse --abbrev-ref HEAD`がbranch名なら`branch`は省略できる。issueのリンクを別のbranchに向けたいときだけ書く。
4. ガイドを選ぶ。原稿repoで、訳文の表記の規則、訳語の決定、レビューの観点を書いたファイル（例: `CLAUDE.md`、表記規則のdoc、チェックリスト）を探し、候補をuserに示して`guides`に入れるものを決めてもらう。ガイドは`claude -p`が判定の前に読むので、作業手順だけのファイルは入れない。
5. portを決める。既定は`4567`。同じ機械で別の対象のyomikurabeを同時に動かすなら、`lsof -nP -iTCP:<port> -sTCP:LISTEN`で空いているportを選ぶ。
6. `targets/<name>.yml`を書く。`<name>`は対象を表す短い名前で、データは既定で`targets/<name>/`に置かれる。`source`は設定ファイルのディレクトリからの相対pathか絶対pathで書く。
7. 起動して確かめる。`bin/yomikurabe targets/<name>.yml`をbackgroundで起動し、`curl -s http://127.0.0.1:<port>/chapters`で章の一覧が返り、`issues_error`が`null`であることを見る。確かめたら、起動したprocessを止める。

## 例

```yaml
source: ../../my-book-ja
guides:
  - STYLE.md
  - docs/review-checklist.md
port: 4568
```

この設定を`targets/my-book.yml`に置くと、原稿repoは`targets/`から見た`../../my-book-ja`、起票先は原稿repoの`origin`、リンクのbranchは原稿repoの現在のbranch、データは`targets/my-book/`になる。
