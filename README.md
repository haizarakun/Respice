# backmusic-auto

[backmusic](https://github.com/rolandyangg/backmusic_extension)(Spicetify 用カスタムアプリ)の状態を Spotify 内で確認する Spicetify 拡張機能です。Marketplace の Extensions に表示されます。実際の自動導入・自動更新・自動修復は、同梱の PowerShell スクリプトが担当します。

## 拡張機能(Marketplace)

Spotify を開いて15秒後と、その後10分ごとに次を確認します。問題がなければ何も表示しません。メニューと通知は Spotify の表示言語に合わせて日本語・英語で切り替わります。

- backmusic が Spotify に適用されているか、GitHub に新しいコミットがあるか
- Marketplace から入れた各拡張機能について、保存情報が壊れていないか、スクリプトのURLに繋がるか、実際に読み込まれているか
- 読み込まれていないがURLには繋がる拡張機能は、スクリプトを再注入して再接続します(Marketplace がスクリプトタグで読み込んでいると確認できた場合のみ。二重実行を避けるため)

「更新あり」の通知は新しいコミットごとに1回だけ出ます(適用は次回の Spotify 起動時に常駐タスクが行います)。GitHub に繋がらないときは更新確認だけを省き、拡張機能のチェックは続けます。

プロフィールメニューの「backmusic-auto: 今すぐチェック」(英語表示のときは「backmusic-auto: Check now」)で、いつでも手動確認できます。

インストールは Marketplace の Extensions タブで「backmusic-auto」を探して追加します。

## 自動導入・自動更新・自動修復(`scripts/`)

Spotify 内で動く拡張機能は、ファイルの置き換えや `spicetify apply` を実行できません。そのため適用処理は Windows 側のスクリプトで行います。

- Spicetify が無ければ `install.ps1` 実行時に導入し(常駐タスクからは導入せず、ログに記録するだけ)、backmusic を `CustomApps` に配置して `spicetify apply` まで実行
- Spotify の起動を常駐タスクが検知し、起動のたびに更新を確認
- Spotify のファイルが書き換わったら確認し、通常の Spotify に戻っていたら自動で Spicetify を当て直す(失敗したら10分おいて再試行)
- 常駐スクリプトは定期的な見回りをせず、Windows からの通知(プロセス起動・ファイル変更)が来るまで待機するだけなので、待機中の CPU 使用はありません
- 次のいずれかを検知したときだけ更新・再適用(Spotify の再起動は更新時のみ)
  - backmusic の GitHub に新しいコミットがある
  - Spotify 本体が更新された
  - Spotify 更新で通常の Spotify に戻った(`Apps\xpui\index.html` から Spicetify の読み込みが消えた)
  - `scripts/extensions.json` に書いた拡張機能に新しい版がある、または未登録
  - `extensions\`・`apps\` に置いたファイルが追加・変更された、または Spicetify から外れた・消えた
  - backmusic が Spicetify に未登録になっている
- `apply` が失敗したら `restore backup apply` で自動修復し、登録状態まで検証
- ログは `update.log` に出力

| ファイル | 役割 |
| --- | --- |
| `scripts/update.ps1` | 導入・更新・健全性チェック・自動修復の本体 |
| `scripts/watch.ps1` | Spotify の起動と、起動中に通常の Spotify へ戻ったことを検知して `update.ps1` を呼ぶ常駐スクリプト |
| `scripts/run-hidden.vbs` | `watch.ps1` をウィンドウなしで起動するランチャー(黒い画面を出さないため) |
| `scripts/register-task.ps1` | ログオン時に `run-hidden.vbs` 経由で `watch.ps1` を起動するタスク `backmusic-auto` を登録 |
| `scripts/extensions.json` | 自動取得・自動更新する拡張機能の一覧(`name` と `.js` の直リンク `url`) |
| `scripts/install.ps1` | 初回の全部入りセットアップ(`update.ps1 -Force` + タスク登録) |

通常の PowerShell(管理者ではない)で実行します。

```powershell
powershell -ExecutionPolicy Bypass -File scripts\install.ps1
```

### ファイルを直接置く拡張機能・カスタムアプリ

Marketplace に無く、ファイルを置かないと使えないものは、このフォルダに入れるだけで自動で導入されます。置いた瞬間に導入・登録・適用まで行い、あとで外れたり消えたりしても自動で入れ直します。

| 置き場所 | 中身 |
| --- | --- |
| `extensions\` | 拡張機能の `.js` ファイル |
| `apps\<アプリ名>\` | カスタムアプリ(`manifest.json` と `index.js` を含むフォルダごと) |

### URL から取得する拡張機能

自動取得したい拡張機能は `scripts/extensions.json` に追加します。起動のたびにダウンロードして中身を比べ、変わっていれば Spicetify の `Extensions` に配置・登録して再適用します。

```json
[
    { "name": "fullAppDisplay", "url": "https://raw.githubusercontent.com/spicetify/cli/main/Extensions/fullAppDisplay.js" }
]
```

導入だけなら `scripts\update.ps1 -Force`、自動更新だけ追加するなら `scripts\register-task.ps1` を実行します。

## 制約

- Windows 専用。Spotify デスクトップ版(公式サイト版)と Spicetify が対象です。Microsoft Store 版は非対応です。
- Spicetify は Spotify の利用規約に抵触するおそれがあります。自己責任で使用してください。
- 更新が走った回は Spotify が一度再起動します。

## ライセンス

独自ライセンス(個人利用のみ可)。自分の環境へのインストールと個人での利用は自由です。コピー・改変・再配布・フォークの公開・商用利用には事前許可が必要です。詳細は [LICENSE](LICENSE) を参照してください。

Copyright (c) 2026 haizarakun. All rights reserved.
