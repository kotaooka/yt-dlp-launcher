# Claude 向けの作業規則

## 作業の規則
- 作業の進め方・確かめ方・Issue・コミットの規則は app-dev-workflow スキルに従う。ここにはこのリポジトリ固有のことだけを書く。
- コミットの作者・コミッタは `kotaooka <115392256+kotaooka@users.noreply.github.com>`。コミット前にこのリポジトリで次を実行する。
  ```
  git config user.name "kotaooka"
  git config user.email "115392256+kotaooka@users.noreply.github.com"
  ```

## 作業の前に
- 機能と使い方は `README.md` にある。挙動を変えたら README も同じコミットで直す。
- 設定ファイル `yt-dlp-launcher.json` の既存のキーは消さない・意味を変えない（`.bat` を差し替えても設定が残ることが前提）。

## .bat の取り扱い
- 改行は CRLF、文字コードは BOM なし UTF-8 のまま保つ（LF や BOM 付きにすると cmd が正しく読めない）。編集後に `grep -c $'\r$'` の行数がファイルの行数と一致するか確かめる。
- 動作環境は Windows 11。PowerShell からの実行とエクスプローラーからのダブルクリックの両方で動くようにする。
- クラウドのセッションでは実行できないので、動作確認が必要な変更は「何をどう確かめてほしいか」を最後に書いて渡す。

## 公開
- main にマージすると `.github/workflows/release.yml` が `VERSION` の番号の Release があるか調べ、無ければ CRLF を確認してからタグ `v<番号>` と Release を作り `.bat` を載せる。リリースは `VERSION` を上げた PR をマージすることで行い、タグは手で打たない。
- `VERSION` は機能追加なら 2 桁目、不具合修正なら 3 桁目を上げる。ドキュメントだけの変更では上げない。
