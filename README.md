# backmusic-auto

[backmusic](https://github.com/rolandyangg/backmusic_extension)(Spicetify 用カスタムアプリ)を、Windows で全自動導入し、Spotify を開くたびに自動更新・自動修復する PowerShell スクリプト集です。

## 特徴

- Spicetify が無ければ自動で導入し、backmusic を `CustomApps` に配置して `spicetify apply` まで実行
- Spotify の起動を常駐タスクが検知し、起動のたびに更新を確認
- 次のいずれかを検知したときだけ更新・再適用(Spotify の再起動は更新時のみ)
  - backmusic の GitHub に新しいコミットがある
  - Spotify 本体が更新された
  - Spotify 更新でパッチ(`xpui.spa`)が外れた
  - backmusic が Spicetify に未登録になっている
- `apply` が失敗したら `restore backup apply` で自動修復し、登録状態まで検証
- ログは `update.log` に出力

## ファイル

| ファイル | 役割 |
| --- | --- |
| `update.ps1` | 導入・更新・健全性チェック・自動修復の本体 |
| `watch.ps1` | Spotify の起動を検知して `update.ps1` を呼ぶ常駐スクリプト |
| `register-task.ps1` | ログオン時に `watch.ps1` を起動するタスク `backmusic-auto` を登録 |
| `install.ps1` | 初回の全部入りセットアップ(`update.ps1 -Force` + タスク登録) |

## インストール

通常の PowerShell(管理者ではない)で、このフォルダ内の `install.ps1` を実行します。

```powershell
powershell -ExecutionPolicy Bypass -File install.ps1
```

導入だけなら `update.ps1 -Force`、自動更新だけ追加するなら `register-task.ps1` を実行します。

## 制約

- Windows 専用。Spotify デスクトップ版と Spicetify が対象です。
- Spicetify は Spotify の利用規約に抵触するおそれがあります。自己責任で使用してください。
- 更新が走った回は Spotify が一度再起動します。

## ライセンス

Source-Available License (View Only)。閲覧と学習のみ可で、コピー・改変・再配布・フォークの公開・あらゆる利用に事前許可が必要です。詳細は [LICENSE](LICENSE) を参照してください。

Copyright (c) 2026 haizarakun. All rights reserved.
