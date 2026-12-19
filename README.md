# Respice

Spicetify・[backmusic](https://github.com/rolandyangg/backmusic_extension)・自分で入れた拡張機能/カスタムアプリを、**何もしなくても常に入った状態に保つ**ツールです。Spotify が自動アップデートで通常版に戻っても、裏で自動的に Spicetify 入りに戻します。

## 使い方(最初の1回だけ)

Spotify の中で動く拡張機能はファイルの書き換えやコマンドの実行ができず、Spicetify が外れると自分自身も動かなくなります。そのため Spotify の外で見張る役(`respice.ps1`)が必要ですが、実行するのは最初の1回だけです。

普通の PowerShell(管理者ではない)で実行します。

```powershell
powershell -ExecutionPolicy Bypass -File respice.ps1
```

Spicetify が無ければ導入し、backmusic とアドオンを入れて適用し、常駐タスクを登録します。以後は全部自動です。

## 間違って消しても大丈夫

Respice は最初の実行で自分自身を `%LOCALAPPDATA%\Spotify\Respice`(Spotify のデータの隣。Spotify のアップデートでは消えません)にコピーし、以後はそこから動きます。

- セットアップしたフォルダを消したり移動したりしても、Respice は止まりません
- セットアップしたフォルダの `addons\`・`extensions.json`・`translations.json` に追加・変更したものは、自動でそちらにもコピーされます
- 元のフォルダで間違って消したものは、コピー先からは消えません(本当に外したいときは `%LOCALAPPDATA%\Spotify\Respice\addons` から消します)
- Spicetify 側の拡張機能ファイルが消されたときも、コピー先から自動で入れ直します

## 自動でやること

- **通常の Spotify に戻ったら当て直す**:Spotify の更新でファイルが書き換わり、Spicetify が外れたら自動で `apply`(バックアップの不一致も `backup apply` で自動修復)
- **過去の拡張機能を自動で戻す**:最後に適用できたときの拡張機能・カスタムアプリの一覧を覚えておき、当て直したときに欠けているものを登録し直してから適用(Marketplace から入れたものは Spotify 内の保存情報から自動で読み込まれます)
- **backmusic の更新**:GitHub に新しいコミットがあれば入れ替え
- **アドオンの自動導入・復元**:`addons\` に置いたものを導入し、外れたり消えたりしても入れ直す
- **URL から拡張機能を取得**:`extensions.json` に書いた拡張機能を、更新があれば取り直す
- **拡張機能の再接続**:Marketplace から入れて読み込まれていない拡張機能を Spotify 内で読み込み直す
- **お知らせ**:自動で当て直したときは、Spotify を開いたときに「Spicetify を当て直しました」「過去の拡張機能を適用しました: ○○」などを一度だけ通知
- **翻訳**:Spotify が日本語表示のとき、他の拡張機能・カスタムアプリの英語表示を日本語にする

常駐タスクは画面を一切出さず(`run-hidden.vbs`)、定期的な見回りもしません。Windows からの通知(Spotify の起動・ファイルの変更)が来たときだけ動くので、待機中の CPU 使用はありません。当て直したときだけ Spotify が一度再起動します。

## アドオン(`addons\`)

置くだけで中身を自動で判別して導入します。

| 置くもの | 扱い |
| --- | --- |
| `.js` ファイル | 拡張機能 |
| `manifest.json` と `index.js` が入ったフォルダ | カスタムアプリ(フォルダ名がアプリ名) |

## URL から取得する拡張機能(`extensions.json`)

```json
[
    { "name": "fullAppDisplay", "url": "https://raw.githubusercontent.com/spicetify/cli/main/Extensions/fullAppDisplay.js" }
]
```

## 翻訳(`translations.json`)

よく使われる UI の言葉(Settings、Save、Cancel など)は最初から入っています。足りない言葉は `translations.json` に「英語: 日本語」で追加すると、自動で反映されます。

```json
{
    "Show lyrics": "歌詞を表示"
}
```

文字列が完全に一致したものだけを置き換えます。曲名・アーティスト名・アルバム・歌詞の部分は翻訳しません。

## Spotify 内のメニュー

プロフィールメニューの「Respice: 今すぐチェック」(英語表示では「Check now」)で状態を確認できます。メニューと通知は Spotify の表示言語に合わせて日本語・英語で切り替わります。

## ファイル

| ファイル | 役割 |
| --- | --- |
| `respice.ps1` | 本体。初回セットアップ・更新・修復・常駐監視をすべて担当 |
| `respice.js` | Spotify 内で動く部分(確認・再接続・翻訳)。`respice.ps1` が自動で入れます |
| `run-hidden.vbs` | 常駐監視を画面なしで起動するランチャー |
| `addons\` / `extensions.json` / `translations.json` | 自分で入れたいもの・翻訳の追加 |
| `%LOCALAPPDATA%\Spotify\Respice\respice.log` | ログ |

## 制約

- Windows 専用。Spotify デスクトップ版(公式サイト版)が対象で、Microsoft Store 版は非対応です。
- Spicetify は Spotify の利用規約に抵触するおそれがあります。自己責任で使用してください。

## ライセンス

独自ライセンス(個人利用のみ可)。自分の環境へのインストールと個人での利用は自由です。コピー・改変・再配布・フォークの公開・商用利用には事前許可が必要です。詳細は [LICENSE](LICENSE) を参照してください。

Copyright (c) 2026 haizarakun. All rights reserved.
