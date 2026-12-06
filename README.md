<div align="center">

<h1>yt-dlpランチャー（yt-dlp-launcher）</h1>

<p><b><a href="https://github.com/yt-dlp/yt-dlp">yt-dlp</a> をダブルクリックで使うための Windows 用ランチャーです。</b><br>
ファイルは <code>.bat</code> ひとつだけです。</p>

<p>
<a href="https://github.com/kotaooka/yt-dlp-launcher/releases/latest"><b>ダウンロード</b></a> ·
<a href="#導入"><b>導入</b></a> ·
<a href="#使い方"><b>使い方</b></a>
</p>

<p>
<a href="https://github.com/kotaooka/yt-dlp-launcher/releases/latest"><img src="https://img.shields.io/github/v/release/kotaooka/yt-dlp-launcher?style=flat&color=C4302B" alt="Release"></a>
<img src="https://img.shields.io/badge/Windows-.bat-C4302B?style=flat" alt="Windows .bat">
<a href="LICENSE"><img src="https://img.shields.io/github/license/kotaooka/yt-dlp-launcher?style=flat&color=C4302B" alt="License"></a>
</p>

<p>
<img src="docs/images/main.png" width="720" alt="ランチャーの画面">
</p>

</div>

URL をコピーしてランチャーで Enter を押すだけで、最高画質でダウンロードできます。

## 機能

- **クリップボードの URL を自動で検出**: コピーしてから Enter を押すだけ。URL を直接貼り付けてもよく、空白や改行で区切れば複数件まとめて処理する
- **4 つのモードを切り替え**
  1. 最高画質（mkv）
  2. 互換性重視（mp4 / H.264+AAC）
  3. 音声のみ（mp3）
  4. 音声のみ（元の形式のまま・無変換）
- **cookie の ON/OFF**: 年齢制限や会員限定の動画向け。ブラウザの cookie を読み込む
- **再生リストの ON/OFF**: OFF なら、URL に `&list=` が付いていても 1 本だけ落とす
- **対応していないサイトでも、動画の URL を自動で探す**: yt-dlp が `Unsupported URL` で失敗したら、ランチャー専用の Edge でページを開き、通信から `.m3u8` などを見つけて落とす。F12 の開発者ツールは使わない（[動画の URL を自動で探す](#動画の-url-を自動で探す)）
- **ブラウザから送る**: ブックマークレットを押すと、見ているページの URL がランチャーに送られる（[ブラウザから送る](#ブラウザから送る)）
- **動画ファイルの直リンク（`.m3u8` / `.mp4` など）に対応**
  - 署名付き URL なら有効期限と残り時間を表示する
  - 403 対策として、元ページの URL（Referer）を入力できる
  - ファイル名を入力できる（Enter で日時）。同じ名前のファイルがあれば `名前 (2)` のように番号を付ける
- **ファイル名を自動で切り詰める**: Windows のファイル名長の制限で `[Errno 22]` になるのを防ぐ
- **依存ツールの確認と導入**: yt-dlp / FFmpeg / Deno がなければ、起動時に winget でインストールできる
- **[u] でまとめて更新**: yt-dlp / Deno / FFmpeg を一度に更新する
- **設定を保存**: 保存先やモード、cookie・再生リストの ON/OFF を `yt-dlp-launcher.json` に保存する。`.bat` を新しい版に差し替えても設定は残る

## 導入

### 1. ランチャーを入手する

次のどちらかの方法で入手し、`yt-dlp-launcher.bat` を好きな場所（デスクトップなど）に置きます。

- **[Releases](../../releases/latest) から入手（推奨）**: **Assets** にある `yt-dlp-launcher.bat` をダウンロードする
- **ZIP で入手**: このページの **Code → Download ZIP** でダウンロードし、展開する

> **ファイル一覧の画面から `yt-dlp-launcher.bat` を開き、Raw や Download raw file で保存したものは動きません。** この方法だと改行コードが LF のまま保存されるためで、cmd は CRLF でないと正しく読めません。Releases か ZIP から入手してください。

### 2. yt-dlp・FFmpeg・Deno を入れる

ランチャーを動かすには、次の 3 つのツールが必要です。

| ツール | 用途 | 必須か |
|---|---|---|
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | ダウンロード本体 | 必須 |
| [FFmpeg](https://ffmpeg.org/) | 映像と音声の結合、mp3 への変換、サムネの埋め込み | 実質必須（ないと最高画質の映像と音声が別ファイルのまま残る） |
| [Deno](https://deno.com/) | YouTube の JavaScript チャレンジを解く | YouTube を使うなら必須（2025-11 以降の yt-dlp で必要） |

方法は次の 3 通りです。どれか 1 つで構いません。

**A. ランチャーに任せる（いちばん簡単）**

`yt-dlp-launcher.bat` をダブルクリックで起動します。足りないツールがあれば「winget でインストールしますか？」と聞かれるので、`Y` を押します。

**B. 自分で winget を使って入れる**

PowerShell かターミナルで次のコマンドを実行します。

```powershell
winget install yt-dlp.yt-dlp
winget install Gyan.FFmpeg
winget install DenoLand.Deno
```

入れた後は、ターミナルを開き直してから次のコマンドで確認します（それぞれバージョンが表示されれば OK）。

```powershell
yt-dlp --version
ffmpeg -version
deno --version
```

**C. winget を使わずに入れる**

それぞれの配布ページから exe をダウンロードし、**`yt-dlp-launcher.bat` と同じフォルダ**に置きます。ランチャーは起動時に自分のフォルダを PATH に加えるので、PATH の設定は要りません。

- yt-dlp: [Releases](https://github.com/yt-dlp/yt-dlp/releases/latest) の `yt-dlp.exe`
- FFmpeg: [gyan.dev](https://www.gyan.dev/ffmpeg/builds/) の essentials ビルドを展開し、`bin` 内の `ffmpeg.exe` と `ffprobe.exe`
- Deno: [Releases](https://github.com/denoland/deno/releases/latest) の `deno-x86_64-pc-windows-msvc.zip` を展開した `deno.exe`

この方法で入れた場合、[u] キーでは yt-dlp（`yt-dlp -U`）と Deno（`deno upgrade`）を自動で更新します。FFmpeg は新しい exe に手動で置き換えてください。

### 3. 初回起動時の警告

インターネットから入手した `.bat` を初めて開くと、「Windows によって PC が保護されました」と表示されることがあります。その場合は **詳細情報 → 実行** で起動します。

毎回表示される場合は、ファイルを右クリック → **プロパティ** →「許可する」にチェックを入れて OK を押してください。

## 使い方

1. `yt-dlp-launcher.bat` をダブルクリックで起動する
2. 落としたい動画の URL をコピーし、ランチャーで Enter を押す

| キー | 動作 |
|---|---|
| Enter | クリップボードの URL をダウンロード（このウィンドウでダウンロード済みの URL は除く） |
| URL を貼り付けて Enter | その URL をダウンロード（複数可。ダウンロード済みでももう一度落とす） |
| `m` | モードを切り替え |
| `c` | cookie の ON/OFF |
| `p` | 再生リストの ON/OFF |
| `s` | 動画の URL を Edge で探してから落とす（`s URL` と続けて書いてもよい） |
| `b` | ブラウザ連携の登録・ブックマークレットのコピー・登録の解除 |
| `o` | 保存先フォルダを開く |
| `u` | yt-dlp / Deno / FFmpeg を更新 |
| `q` | 終了 |

## 動画の URL を自動で探す

yt-dlp が対応していないサイトでは、ランチャーが Edge でページを開き、通信から動画の URL を探して落とします。

```mermaid
flowchart TD
    A[URL を貼って Enter] --> B[yt-dlp で落とす]
    S["s で探索を指定"] --> E
    B -->|対応しているサイト| Z[保存先に保存]
    B -->|Unsupported URL| E[ランチャー専用の Edge でページを開く]
    E --> F["通信から .m3u8 / .mpd / 動画ファイルを拾う"]
    F --> G[候補に順位を付けて一覧を表示]
    G -->|5 秒待つ・番号キーで変更| H[Edge を閉じる]
    H --> I["yt-dlp で落とす（Referer・UA・cookie を付ける）"]
    I --> Z
```

![探索して落とすときの画面](docs/images/sniff.png)

（テスト用のページを相手にした例。yt-dlp が対応していないので探索に切り替わり、本編の master `.m3u8` を 1 位に、15 秒の `.m3u8` を広告の可能性ありとして下に並べ、5 秒後に 1 位を落としている）

1. 次のどちらかで始まる
   - URL を貼って Enter を押し、yt-dlp が `Unsupported URL` で失敗したとき（自動）
   - `s` を押してから URL を入れたとき（yt-dlp を使わずに最初から探す）
2. ランチャー専用の Edge が開き、そのページを表示する。動画が始まらなければ、Edge で再生ボタンを押す
3. 見つけた `.m3u8` / `.mpd` / 動画ファイルがランチャーに表示される
4. 候補が出そろうと（master の `.m3u8` なら 8 秒、それ以外は 15 秒、新しい候補が出なければ）、一覧を表示して 5 秒後に 1 位を落とす
   - 一覧の番号キーで別の候補に変えられる。`Enter` ですぐ開始、`w` で探索を続ける、`q` で中止
   - 探索中に `Enter` を押すと、その時点で探索を終える
5. 落とす URL が決まると、Edge は自動で閉じる（そのあと yt-dlp で落とす）。中止したときや見つからなかったときも閉じる

**候補の順位**: master の `.m3u8`（ビットレートが高い順） → `.mpd` → 単一画質の `.m3u8`（長い順。60 秒未満は広告とみなして下げる） → 動画ファイル（大きい順）

**自動で渡すもの**: Referer、Origin、User-Agent、cookie（Edge のもの）を yt-dlp に渡すので、403 になりにくくなります。ファイル名はページのタイトルになります。

**ログインが必要なサイト**: 開いた Edge でそのままログインしてください。ランチャー専用の Edge のプロファイル（`%LOCALAPPDATA%\yt-dlp-launcher\edge-profile`）に残るので、次回からはログインしたままになります。普段使いの Edge とは別物で、Windows にサインインしている Microsoft アカウントにも自動ではサインインしません（閲覧履歴などは同期されません）。

**DRM**: DRM（Widevine など）で保護された動画を見つけたときは、落とせないと表示して止めます。

**開発者ツールの検出について**: 探索は F12 の開発者ツールを開かず、Edge にデバッグ用の接続（Chrome DevTools Protocol）でつなぎます。開発者ツールを開いたときのウィンドウの大きさの変化や、`debugger` 文での停止が起きないので、それを手がかりに再生を止めるサイトでも探せます。ただし、自動操作されたブラウザかどうかを別の方法で見分けるサイトでは探せないことがあります。

## ブラウザから送る

ブラウザで動画を見ているときに、ブックマークレットを押すだけでランチャーへ URL を送れます。

```mermaid
flowchart LR
    A[ブラウザでブックマークレットを押す] --> B["ytdl:ページの URL"]
    B --> C[yt-dlp-launcher.bat]
    C -->|ランチャーが開いている| D[名前付きパイプで渡し<br>開いているランチャーの待ち行列へ]
    C -->|開いていない| E[新しいランチャーで落とす]
```

### 登録（初回だけ）

1. ランチャーで `b` を押す。Windows に `ytdl:` のリンクが登録され（このユーザーだけ。管理者権限は不要）、ブックマークレットがクリップボードにコピーされる
2. ブラウザのお気に入りバーを右クリック →「ページの追加」。名前を「yt-dlp で落とす」などにし、URL の欄に貼り付けて保存する
3. 初めて押したときに「このサイトで yt-dlp-launcher を開きますか」と聞かれたら、「常に許可」にチェックを入れて「開く」を押す

### 使い方

- 動画のページでブックマークレットを押す
- ランチャーが開いていれば、そのランチャーで順に落とす（ダウンロード中に送っても、終わってから続けて処理する）
- 開いていなければ、新しく起動して落とす
- 落とし方は URL を貼ったときと同じ（yt-dlp が対応していなければ自動で探索する）

`.bat` を別の場所へ移しても、次に起動したときに登録先を自動で直します。登録を解除するときは `b` → `d` を押してください。

## 設定

初回起動時に、`.bat` と同じフォルダに `yt-dlp-launcher.json` ができます。メモ帳などで書き換え、ランチャーを起動し直すと反映されます。`m` `c` `p` で切り替えた内容も自動で保存されるので、次回もその状態で起動します。

```json
{
    "OutDir":  "",
    "CookieBrowser":  "firefox",
    "TitleBytes":  80,
    "Mode":  "1",
    "Cookies":  false,
    "Playlist":  false
}
```

| 項目 | 既定値 | 内容 |
|---|---|---|
| `OutDir` | `""`（デスクトップ） | 保存先。`%USERPROFILE%\\Videos` のように環境変数も使える。JSON なので `\` は `\\` と書くか `/` を使う（例: `"D:/Videos"`） |
| `CookieBrowser` | `firefox` | cookie を読むブラウザ。Windows 版 Chrome は暗号化方式の変更により読めないことが多い |
| `TitleBytes` | `80` | ファイル名のタイトル部分の上限（バイト） |
| `Mode` | `"1"` | ダウンロードモード（`1`〜`4`） |
| `Cookies` | `false` | cookie を使うか |
| `Playlist` | `false` | 再生リストを全部落とすか |

JSON の書き方を間違えると、起動時に警告を出して既定値で動きます（書き損じたファイルは上書きしません）。

## 動作環境

- Windows 11（Windows 10 でも動く想定）
- Windows PowerShell 5.1（Windows に標準で入っているもの。PowerShell 7 は不要）
- yt-dlp / FFmpeg / Deno（[導入](#導入)を参照）

## うまくいかないとき

| 症状 | 対処 |
|---|---|
| `Sign in to confirm you're not a bot` / `HTTP Error 403` | まず [u] で更新する。直らなければ [c] で cookie を ON にする |
| `Unsupported URL` | そのサイトには yt-dlp が対応していない。自動で [Edge での探索](#動画の-url-を自動で探す)に切り替わる |
| 探索で「見つかりませんでした」 | Edge で動画が再生されていたか確かめる。再生ボタンを押さないと読み込まないサイトがある |
| 「Edge に接続できませんでした」 | ランチャー用の Edge のウィンドウが残っていれば閉じてから、もう一度 `s` で探す |
| ブックマークレットを押しても何も起きない | `b` で登録したか確かめる。`.bat` を移した直後なら、一度ランチャーを起動すると登録先が直る |
| 映像と音声が別ファイルのまま残る | FFmpeg が入っていない |
| YouTube だけ失敗する | Deno が入っていない、または yt-dlp が古い |
| cookie を ON にしても失敗する | Chrome の cookie は読めないことが多い。Firefox でログインし、`CookieBrowser` を `firefox` にする |

それでも原因が分からないときは、PowerShell で `yt-dlp -v "URL"` を実行すると詳しいログが見られます。

## 対応していないサイトから手で落とす

ふつうは[自動の探索](#動画の-url-を自動で探す)で足ります。自動の探索で見つからないときは、ページの中で再生されている**動画ファイルそのものの URL** を手で探して貼れば、たいていダウンロードできます。

### 手順（Chrome / Edge / Firefox 共通）

1. 動画のあるページを開き、**F12** を押して開発者ツールを開く
2. **ネットワーク（Network）** タブを選ぶ
3. フィルタ欄に `m3u8` と入力し、ページを再読み込みして動画を再生する
4. 出てきた行を右クリック → **コピー** → **URL をコピー**
5. ランチャーで Enter を押す（クリップボードの URL がそのまま使われる）
6. 「元ページの URL」を聞かれたら、動画のあったページの URL を貼る（403 対策。不要なら Enter）

`m3u8` で何も出ないときは、フィルタを `mpd` → `mp4` の順に変えて探します。

### 開発者ツールを開くと妨害されるとき

| 症状 | 対処 |
|---|---|
| F12 が効かない | `Ctrl+Shift+I` か、ブラウザのメニュー → その他のツール → 開発者ツール で開く |
| 開くとページが閉じる・移動する | 空のタブで先に開発者ツールを開き、ネットワークタブの「ログを保持（Preserve log）」に ✓ を入れてから、そのタブで動画のページを開く |
| 開くと `debugger` で止まり続ける | ソース（Sources）タブの「ブレークポイントを無効化」（`Ctrl+F8`）を押す |
| ウィンドウの大きさで検出される | 開発者ツールを別ウィンドウに切り離す（︙ → ドッキング位置 → 左端のアイコン） |
| それでも妨害される | Chrome・Edge の `chrome://net-export`（Edge は `edge://net-export`）で通信を記録し、記録したファイルを [netlog-viewer](https://netlog-viewer.appspot.com/) で開いて `m3u8` を検索する |

### どの URL を選ぶか

| 見つかったもの | 中身 | 扱い |
|---|---|---|
| `master.m3u8` / `playlist.m3u8` | HLS の目録（複数の画質をまとめたもの） | これが最適。`master` があれば最高画質を選べる |
| `index_720p.m3u8` など | 特定の画質だけの目録 | 落とせるが、画質は固定 |
| `.mpd` | DASH の目録 | 落とせる |
| `.mp4` / `.webm` | 動画ファイルそのもの | そのまま落とせる |
| `.ts` / `.m4s` が大量に並ぶ | 細切れにされた断片 | これ自体は使わない。同時に読み込まれている `.m3u8` か `.mpd` を探す |

### 注意

- **URL には有効期限があることが多い**: `X-Amz-Expires` などが付いた署名付き URL は、数分〜数時間で使えなくなります。ランチャーは期限を読み取れる URL なら残り時間を表示します。期限が切れて `403` になったら、ページを開き直して URL を取り直してください
- **ログインが必要なページ**: [c] で cookie を ON にしてから貼ってください
- **DRM がかかっている配信は落とせません**: `DRM protected` と出る場合や、ネットワークタブに `license` や `widevine` を含む通信がある場合は、DRM で保護されています

## 仕組み

`.bat` の先頭は cmd と PowerShell の両方が読める書き方（polyglot）になっています。

- cmd は先頭の数行だけを実行し、自分自身を PowerShell に渡して終了する
- PowerShell は先頭の `<# : ... #>` をコメントとして読み飛ばし、残りを実行する

cmd 部分を壊さないように、**BOM なし UTF-8** で保存してください。

### 追加の機能が使う場所

| 何を | どこに |
|---|---|
| 探索用の Edge のプロファイル（ログイン状態） | `%LOCALAPPDATA%\yt-dlp-launcher\edge-profile`。消してもログインし直すだけ |
| 探索で使う cookie の一時ファイル | `%TEMP%`。ダウンロードが終わったら消す |
| ブラウザ連携の登録 | `HKEY_CURRENT_USER\Software\Classes\ytdl` |

ブラウザから送った URL は、名前付きパイプでランチャーに渡します。外部のサーバーへの送信はしません（通信するのはダウンロード先のサイトだけ）。

## 開発

`tests/run-tests.ps1` で、関数の単体テストと、テスト用サーバーのページを相手にした自動探索のテストを行います。Python 3・FFmpeg・yt-dlp と、Chromium 系のブラウザが要ります。PowerShell 7（Linux の Chromium、Windows 11 の Edge）と Windows PowerShell 5.1（Windows 11 の Edge）で動作を確かめています。

```powershell
pwsh -NoProfile -File tests/run-tests.ps1 -Browser "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" -Python python
```

Windows PowerShell 5.1 で動かすときは次のようにします。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1 -Browser "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" -Python python
```

`tests/run-tests.ps1` は BOM 付き UTF-8 で保存してください（5.1 は BOM が無いと日本語を読み違えます）。

リリースは、リポジトリ直下の `VERSION`（例: `1.3.0`）を上げた PR を main にマージすると自動で行われます。その番号の Release がまだ無ければ、CI がタグ `v1.3.0` と Release を作り、`.bat` を添付します。番号を上げない PR（README の修正など）をマージしてもリリースされません。タグは手で打たないでください。

`.bat` の `$LauncherVersion = 'dev'` の行には、リリース時に CI が `v1.3.0` のような値を書き込みます。手で書き換えないでください。

## 注意

- DRM で保護された配信はダウンロードできません
- 著作権や各サイトの利用規約の範囲内で使ってください

## ライセンス

MIT License
