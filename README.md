# Respice

Spicetify と、自分で入れた拡張機能・カスタムアプリを、**何もしなくても常に入った状態に保つ**ツールです。Spotify が自動アップデートで通常版に戻っても、裏で自動的に Spicetify 入りに戻します。

## 導入(最初の1回だけ)

Spotify デスクトップ版(公式サイト版)を入れたうえで、どちらかの方法で導入します。どちらも**管理者ではない**普通の権限で実行します。

**方法1:コマンド1行**

スタートメニューから「PowerShell」を開き、次を貼り付けて Enter を押します。

```powershell
irm https://raw.githubusercontent.com/haizarakun/Respice/main/install.ps1 | iex
```

**方法2:ダウンロードして実行**

1. このページの「Code」→「Download ZIP」でダウンロードし、展開します
2. 展開したフォルダの `setup.bat` をダブルクリックします

どちらも、Spicetify が無ければ導入し、常駐タスクを登録します。以後は全部自動です。途中で Spicetify のインストーラーから「Marketplace も入れるか」と聞かれたら、使うなら Y を選びます。

Spotify の中で動く拡張機能はファイルの書き換えやコマンドの実行ができず、Spicetify が外れると自分自身も動かなくなります。そのため Spotify の外で見張る役(`respice.ps1`)が必要ですが、実行するのは最初の1回だけです。

## アンインストール

どれか1つで削除できます。

- Windows の「設定」→「アプリ」→「インストールされているアプリ」で「Respice」をアンインストール
- PowerShell で次を実行
  ```powershell
  irm https://raw.githubusercontent.com/haizarakun/Respice/main/uninstall.ps1 | iex
  ```
- `%LOCALAPPDATA%\Spotify\Respice\uninstall.bat` をダブルクリック

常駐タスク・Respice 自身の拡張機能・`%LOCALAPPDATA%\Spotify\Respice` を削除します。Spicetify とほかの拡張機能はそのまま残ります(Spicetify ごと外すなら `spicetify restore` を実行します)。

## 間違って消しても大丈夫

Respice は最初の実行で自分自身を `%LOCALAPPDATA%\Spotify\Respice`(Spotify のデータの隣。Spotify のアップデートでは消えません)にコピーし、以後はそこから動きます。

- セットアップしたフォルダを消したり移動したりしても、Respice は止まりません
- セットアップしたフォルダの `addons\`・`extensions.json`・`translations.json` に追加・変更したものは、自動でそちらにもコピーされます
- 元のフォルダで間違って消したものは、コピー先からは消えません(本当に外したいときは `%LOCALAPPDATA%\Spotify\Respice\addons` から消します)
- Spicetify 側の拡張機能ファイルが消されたときも、コピー先から自動で入れ直します

## 自動でやること

- **通常の Spotify に戻ったら当て直す**:Spotify の更新でファイルが書き換わり、Spicetify が外れたら自動で `apply`(バックアップの不一致も `backup apply` で自動修復)
- **過去の拡張機能を自動で戻す**:最後に適用できたときの拡張機能・カスタムアプリの一覧を覚えておき、当て直したときに欠けているものを登録し直してから適用(Marketplace から入れたものは Spotify 内の保存情報から自動で読み込まれます)
- **アドオンの自動導入・復元**:`addons\` に置いたものを導入し、外れたり消えたりしても入れ直す
- **Marketplace の拡張機能を自動更新**:入れた拡張機能の GitHub を6時間ごとに確認し、新しい版があれば切り替えて「拡張機能を更新しました」と通知(次の Spotify 起動から新しい版)
- **手で入れた拡張機能を自動導入**:Spicetify の `Extensions` フォルダに直接置いた `.js` を見つけて自動で有効化し、`addons\` に控えを取って消えても戻す
- **URL から拡張機能を取得**:`extensions.json` に書いた拡張機能を、更新があれば取り直す
- **拡張機能の再接続**:Marketplace から入れて読み込まれていない拡張機能を Spotify 内で読み込み直す
- **お知らせ**:自動で当て直したときは、Spotify を開いたときに「Spicetify を当て直しました」「過去の拡張機能を適用しました: ○○」などを一度だけ通知
- **翻訳**:Spotify が日本語表示のとき、他の拡張機能・カスタムアプリの英語表示を日本語にする

PC を再起動しても、ログオン時に常駐タスクが自動で起動し、まず一度確認します(PC が止まっている間に Spotify が更新されていても、ここで当て直します)。常駐タスクは画面を一切出さず(`run-hidden.vbs`)、定期的な見回りもしません。Windows からの通知(Spotify の起動・ファイルの変更)が来たときだけ動くので、待機中の CPU 使用はありません。当て直したときだけ Spotify が一度再起動します。

## 自動か手動かを選ぶ(`settings.json`)

| 項目 | `"auto"`(初期設定) | `"manual"` |
| --- | --- | --- |
| `extensionUpdates` | Marketplace の拡張機能に更新があれば自動で更新 | 更新があることだけ通知。プロフィールメニューの「Respice: 拡張機能を今すぐ更新」で自分で更新 |
| `manualExtensions` | Spicetify の `Extensions` フォルダに手で置いた拡張機能を自動で有効化して控えを取る | 見つけたことだけ通知。有効にするかは自分で決める |

```json
{
    "extensionUpdates": "auto",
    "manualExtensions": "auto"
}
```

`extensionUpdates` は、Spotify のプロフィールメニューの「Respice: 拡張機能を自動で更新」(チェックの付け外し)でも切り替えられます。メニューで切り替えた場合はそちらが優先されます。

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
| `install.ps1` / `uninstall.ps1` | コマンド1行での導入 / 削除 |
| `setup.bat` / `uninstall.bat` | ダブルクリックでセットアップ / アンインストール |
| `run-hidden.vbs` | 常駐監視を画面なしで起動するランチャー |
| `addons\` / `extensions.json` / `translations.json` / `settings.json` | 自分で入れたいもの・翻訳の追加 |
| `%LOCALAPPDATA%\Spotify\Respice\respice.log` | ログ |

## 制約

- Windows 専用。Spotify デスクトップ版(公式サイト版)が対象で、Microsoft Store 版は非対応です。
- Spicetify は Spotify の利用規約に抵触するおそれがあります。自己責任で使用してください。

## 外部への通信と収集する情報

- 通信するのは Respice 自身のダウンロード(導入時)、Spicetify のインストーラー(未導入のときだけ)、Marketplace の拡張機能の更新確認(GitHub)、`extensions.json` に書いた URL だけです
- 名前・メールアドレス・Spotify のアカウント情報などの個人情報は、読み取りも保存も送信もしません
- 利用状況などの情報は一切送信しません。ログは自分の PC(`respice.log`)にだけ残ります

## 免責

- Respice は Spotify・Spicetify の公式ツールではなく、それぞれの開発元とは関係ありません

## English

Respice keeps Spicetify and your extensions installed with no manual steps. When a Spotify update resets the client to normal, Respice re-applies Spicetify in the background and restores your previous extensions.

- Setup (not as Administrator), run once: `irm https://raw.githubusercontent.com/haizarakun/Respice/main/install.ps1 | iex` in PowerShell, or download the ZIP and double-click `setup.bat`.
- Uninstall: Windows Settings > Apps > Installed apps > Respice, or `irm https://raw.githubusercontent.com/haizarakun/Respice/main/uninstall.ps1 | iex`.
- Add-ons: drop a `.js` (extension) or a folder with `manifest.json` + `index.js` (custom app) into `addons\`.
- Windows only, Spotify desktop (non-Store). Spicetify may violate Spotify's Terms of Service; use at your own risk.
- Not affiliated with Spotify or Spicetify. No telemetry.

## ライセンス

独自ライセンス(個人利用のみ可)。自分の環境へのインストールと個人での利用は自由です。コピー・改変・再配布・フォークの公開・商用利用には事前許可が必要です。詳細は [LICENSE](LICENSE) を参照してください。

Copyright (c) 2026 haizarakun. All rights reserved.
