# Claude 向けの作業規則

<!-- common-rules:begin kotaooka/kotaooka.github.io の rules/common.md から tools/sync_rules.py で同期する。この区画は直接直さない -->
## 共通の規則
- 返答は日本語。コード内コメントは書かない。
- 頼まれていない機能・画面要素・変更は足さない。範囲外の変更が必要なら、先に理由を添えて確認する。
- 作業中に依頼の範囲外の問題・改善点を見つけたら、直さずに Issue に起票して報告する。ラベルはリポジトリにあるもの（不具合・改善など）から選ぶ。`.github/ISSUE_TEMPLATE/` があれば、本文はその欄（現象・期待する動き・根拠・完了の条件など）に沿って書く。
- テストを通すために期待値・許容差を緩めたり、テストを消したり飛ばしたりしない。合わないときは原因を調べ、直せなければ報告する。
- Issue の「完了の条件」を満たしたことを確かめてから閉じる。満たせない点が残れば、Issue にコメントで書いて開いたままにする。
- コミットの作者・コミッタは `kotaooka <115392256+kotaooka@users.noreply.github.com>`。コミット前にこのリポジトリで次を実行する。
  ```
  git config user.name "kotaooka"
  git config user.email "115392256+kotaooka@users.noreply.github.com"
  ```
- Issue を直すコミットには `Fixes #番号` を付ける。1 つのコミットに複数の Issue の修正を混ぜない。
<!-- common-rules:end -->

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
