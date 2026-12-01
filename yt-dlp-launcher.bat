<# :
@echo off
setlocal
set "YTDL_SELF=%~f0"
set "YTDL_ARG=%~1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex ([IO.File]::ReadAllText($env:YTDL_SELF, [Text.Encoding]::UTF8))"
exit /b %errorlevel%
#>

# =====================================================================
#  yt-dlp ランチャー
#  ダブルクリックで起動 → URL をコピーして Enter を押すだけでダウンロード
#
#  先頭の <# : ～ #> は cmd 用の起動部分（PowerShell からはコメント扱い）。
#  cmd はそこで自分自身を PowerShell に渡して終了し、以降を PowerShell が実行する。
#  起動時の引数（ブラウザ連携の ytdl:～）は環境変数 YTDL_ARG で受け取る。
#  cmd 部分を壊さないよう、このファイルは BOM なし UTF-8 で保存すること。
# =====================================================================

# バージョン（リリース時に CI がタグの値に書き換える。手で書き換えない）
$LauncherVersion = 'dev'
$RepoUrl = 'https://github.com/kotaooka/yt-dlp-launcher'

# ===== 設定 =====
# 設定はこの .bat と同じフォルダの yt-dlp-launcher.json に保存する（初回起動時に作成）。
# .bat を新しい版に差し替えても設定は残る。[m][c][p] で切り替えた状態も保存される。
#   OutDir        : 保存先。空ならデスクトップ（OneDrive にリダイレクトされていても正しく解決される）
#                   %USERPROFILE% などの環境変数も使える。JSON なので \ は \\ と書くか / を使う
#   CookieBrowser : cookie を読むブラウザ（firefox 推奨。Windows 版 Chrome は暗号化の変更で読めないことが多い）
#   TitleBytes    : ファイル名のタイトル部分の上限（バイト）。Windows のファイル名長制限対策
#   Mode          : ダウンロードモード（下の $Modes のキー）
#   Cookies       : cookie を使うか（true / false）
#   Playlist      : 再生リストを全部落とすか（true / false）
$Defaults = [ordered]@{
    OutDir        = ''
    CookieBrowser = 'firefox'
    TitleBytes    = 80
    Mode          = '1'
    Cookies       = $false
    Playlist      = $false
}

# ===== ダウンロードモード =====
$Modes = [ordered]@{
    '1' = @{ Name = '最高画質 (mkv)';                Args = @('-f', 'bv*+ba/b', '--merge-output-format', 'mkv') }
    '2' = @{ Name = '互換性重視 (mp4 / H.264+AAC)';  Args = @('-S', 'vcodec:h264,res,acodec:aac', '--merge-output-format', 'mp4') }
    '3' = @{ Name = '音声のみ (mp3)';                Args = @('-x', '--audio-format', 'mp3', '--audio-quality', '0') }
    '4' = @{ Name = '音声のみ (元の形式・無変換)';   Args = @('-x', '--audio-format', 'best') }
}

# ===== 動画 URL の自動探索 =====
$Sniff = @{
    QuietMaster = 8      # master の m3u8 か mpd が見つかった後、新しい候補が出ないまま何秒たったら終えるか
    QuietOther  = 15     # それ以外の候補（単一画質の m3u8・動画ファイル）のときの秒数
    Timeout     = 180    # 候補が 1 つも見つからないとき、何秒であきらめるか
    Countdown   = 5      # 候補を選んでからダウンロードを始めるまでの秒数（その間に番号で選び直せる）
    AdSeconds   = 60     # これより短い単一画質の m3u8 は広告とみなして順位を下げる
    MinFileSize = 102400 # これより小さい動画ファイル（バイト）は候補にしない
}

$ErrorActionPreference = 'Continue'

# この .bat のあるフォルダ
$SelfDir = if ($env:YTDL_SELF) { Split-Path -Parent $env:YTDL_SELF } else { (Get-Location).Path }

# この .bat と同じフォルダを PATH の先頭に追加（yt-dlp.exe 等を同じフォルダに置くだけでも動くように）
$env:Path = $SelfDir + [IO.Path]::PathSeparator + $env:Path

$ConfigPath = Join-Path $SelfDir 'yt-dlp-launcher.json'

# ブラウザ連携で URL を受け取る名前付きパイプ（ユーザーごと）
$PipeName = 'yt-dlp-launcher-' + ([Environment]::UserName -replace '[^\w\-]', '_')

# ===== 実行時の状態 =====
$State = @{
    # このセッションでダウンロードに成功した URL（クリップボードの URL を二重に処理しないため）
    Done = New-Object 'System.Collections.Generic.HashSet[string]'
}
# 名前付きパイプの受信スレッドと共有するもの
$Shared = [hashtable]::Synchronized(@{
    Queue    = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    PipeBusy = $false
})
$WindowTitle = "yt-dlp ランチャー $LauncherVersion"
try { $Host.UI.RawUI.WindowTitle = $WindowTitle } catch { }

# ---------------------------------------------------------------------
# 共通関数
# ---------------------------------------------------------------------

# PATH を再読み込み（winget でインストールした直後に反映させるため）
function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$SelfDir;$machine;$user"
}

function Test-Command([string]$Name) {
    return [bool](Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue)
}

# コマンドの実体のフルパス（見つからなければ $null）
function Get-CommandSource([string]$Name) {
    $c = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source } else { return $null }
}

# そのファイルがこの .bat と同じフォルダにあるか
function Test-InSelfDir([string]$Path) {
    $dir = [IO.Path]::GetFullPath((Split-Path -Parent $Path)).TrimEnd('\')
    $self = [IO.Path]::GetFullPath($SelfDir).TrimEnd('\')
    return [string]::Equals($dir, $self, [StringComparison]::OrdinalIgnoreCase)
}

# 引数配列を Windows のコマンドライン文字列に変換（空白や " を含む引数を正しくクォート）
function ConvertTo-ArgString([string[]]$ArgList) {
    $quoted = foreach ($a in $ArgList) {
        if ($a -eq '') {
            '""'
        } elseif ($a -notmatch '[\s"]') {
            $a
        } else {
            '"' + (($a -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
        }
    }
    return ($quoted -join ' ')
}

# 外部コマンドをこのコンソールで直接実行し、終了コードを返す
# （PowerShell のパイプラインを通さないので、進捗バーがそのまま表示される）
function Invoke-Native([string]$Name, [string[]]$ArgList) {
    $exe = (Get-Command $Name -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = ConvertTo-ArgString $ArgList
    $psi.UseShellExecute = $false
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.WaitForExit()
    return $p.ExitCode
}

# yt-dlp を実行する。進捗（標準出力）はそのまま表示し、エラー出力は表示しながら控えておく。
# 終了コードと、エラー出力の全文を返す（Unsupported URL の判定に使う）
function Invoke-YtDlp([string[]]$ArgList) {
    $exe = (Get-Command 'yt-dlp' -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = ConvertTo-ArgString $ArgList
    $psi.UseShellExecute = $false
    $psi.RedirectStandardError = $true
    $psi.StandardErrorEncoding = New-Object Text.UTF8Encoding($false)
    # パイプにつないだエラー出力を UTF-8 で書かせる（既定だと Windows では cp932 になる）
    $psi.EnvironmentVariables['PYTHONIOENCODING'] = 'utf-8'
    $p = [System.Diagnostics.Process]::Start($psi)
    $lines = New-Object 'System.Collections.Generic.List[string]'
    while ($null -ne ($line = $p.StandardError.ReadLine())) {
        [void]$lines.Add($line)
        $color = if ($line -match '^ERROR') { 'Red' } elseif ($line -match '^WARNING') { 'Yellow' } else { 'Gray' }
        Write-Host $line -ForegroundColor $color
    }
    $p.WaitForExit()
    return [pscustomobject]@{ ExitCode = $p.ExitCode; ErrorText = ($lines -join "`n") }
}

function Write-Info([string]$Text) { Write-Host $Text -ForegroundColor Cyan }
function Write-Ok([string]$Text)   { Write-Host $Text -ForegroundColor Green }
function Write-Warn([string]$Text) { Write-Host $Text -ForegroundColor Yellow }
function Write-Err([string]$Text)  { Write-Host $Text -ForegroundColor Red }

# 押されたキーがあるか（入力がリダイレクトされているときは常に $false）
function Test-KeyAvailable {
    try {
        if ([Console]::IsInputRedirected) { return $false }
        return [Console]::KeyAvailable
    } catch { return $false }
}

# 設定ファイルを読み込む（無ければ既定値で作成）。足りない項目・おかしな値は既定値で補う
function Import-Config {
    $cfg = [ordered]@{}
    foreach ($k in $Defaults.Keys) { $cfg[$k] = $Defaults[$k] }

    $script:ConfigReadOnly = $false
    if (Test-Path -LiteralPath $ConfigPath) {
        try {
            $json = [IO.File]::ReadAllText($ConfigPath, [Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
            foreach ($p in $json.PSObject.Properties) {
                if ($cfg.Contains($p.Name) -and $null -ne $p.Value) { $cfg[$p.Name] = $p.Value }
            }
        } catch {
            # 書き損じた設定ファイルを上書きして消さないよう、このセッションでは保存しない
            Write-Warn ("設定ファイルを読めませんでした。既定値で起動し、設定は保存しません。")
            Write-Warn ("  {0}" -f $ConfigPath)
            Write-Warn ("  {0}" -f $_.Exception.Message)
            $script:ConfigReadOnly = $true
        }
    }

    $cfg.OutDir        = [string]$cfg.OutDir
    $cfg.CookieBrowser = ([string]$cfg.CookieBrowser).Trim()
    if (-not $cfg.CookieBrowser) { $cfg.CookieBrowser = $Defaults.CookieBrowser }
    $n = 0
    if (-not [int]::TryParse([string]$cfg.TitleBytes, [ref]$n) -or $n -lt 20) { $n = $Defaults.TitleBytes }
    $cfg.TitleBytes = $n
    $cfg.Mode = [string]$cfg.Mode
    if (-not $Modes.Contains($cfg.Mode)) { $cfg.Mode = $Defaults.Mode }
    # true / "true" のどちらで書かれていても受け付ける
    $cfg.Cookies  = ([string]$cfg.Cookies  -eq 'true')
    $cfg.Playlist = ([string]$cfg.Playlist -eq 'true')

    $script:Config = $cfg
    if (-not (Test-Path -LiteralPath $ConfigPath)) { Save-Config }
}

# 設定ファイルに保存（BOM なし UTF-8）
function Save-Config {
    if ($script:ConfigReadOnly) { return }
    try {
        $json = [pscustomobject]$Config | ConvertTo-Json
        [IO.File]::WriteAllText($ConfigPath, $json, (New-Object Text.UTF8Encoding($false)))
    } catch {
        Write-Warn ("設定を保存できませんでした: {0}" -f $_.Exception.Message)
        $script:ConfigReadOnly = $true
    }
}

# 保存先の実際のパス（空ならデスクトップ。環境変数を展開し、/ は \ に直す）
function Resolve-OutDir {
    $d = $Config.OutDir.Trim()
    if (-not $d) { return [Environment]::GetFolderPath('Desktop') }
    return ([Environment]::ExpandEnvironmentVariables($d) -replace '/', '\')
}

# 依存ツールの確認と、足りないものの winget インストール
function Initialize-Dependencies {
    $deps = @(
        @{ Cmd = 'yt-dlp.exe'; Id = 'yt-dlp.yt-dlp'; Desc = 'yt-dlp 本体';                      Required = $true  },
        @{ Cmd = 'ffmpeg.exe'; Id = 'Gyan.FFmpeg';   Desc = 'FFmpeg（映像と音声の結合・変換）';  Required = $false },
        @{ Cmd = 'deno.exe';   Id = 'DenoLand.Deno'; Desc = 'Deno（YouTube の JS チャレンジ用）'; Required = $false }
    )
    $missing = @($deps | Where-Object { -not (Test-Command $_.Cmd) })
    if ($missing.Count -eq 0) { return $true }

    Write-Warn '次のツールが見つかりません:'
    foreach ($d in $missing) { Write-Warn ("  - {0}" -f $d.Desc) }

    if (-not (Test-Command 'winget.exe')) {
        Write-Err 'winget がないため自動インストールできません。手動で入れてください。'
        return -not ($missing | Where-Object { $_.Required })
    }

    $ans = Read-Host 'winget でインストールしますか？ [Y/n]'
    if ($ans -match '^(n|no)$') {
        return -not ($missing | Where-Object { $_.Required })
    }
    foreach ($d in $missing) {
        Write-Info ("インストール中: {0}" -f $d.Id)
        [void](Invoke-Native 'winget.exe' @('install', '--id', $d.Id, '-e', '--accept-source-agreements', '--accept-package-agreements'))
    }
    Update-SessionPath
    if (-not (Test-Command 'yt-dlp.exe')) {
        Write-Err 'yt-dlp.exe がまだ見つかりません。このウィンドウを閉じて開き直してください。'
        return $false
    }
    return $true
}

# yt-dlp・Deno・FFmpeg をまとめて更新
# 実際に使われる exe の場所で更新方法を変える。
# （この .bat と同じフォルダの exe は PATH の先頭なので、winget で更新しても使われるのは古いまま）
function Update-Tools {
    $tools = @(
        @{ Cmd = 'yt-dlp.exe'; Id = 'yt-dlp.yt-dlp'; Name = 'yt-dlp' },
        @{ Cmd = 'deno.exe';   Id = 'DenoLand.Deno'; Name = 'Deno'   },
        @{ Cmd = 'ffmpeg.exe'; Id = 'Gyan.FFmpeg';   Name = 'FFmpeg' }
    )
    $hasWinget = Test-Command 'winget.exe'

    foreach ($t in $tools) {
        $src = Get-CommandSource $t.Cmd
        if (-not $src) {
            Write-Warn ("{0} が見つかりません（スキップ）" -f $t.Name)
            continue
        }
        if (Test-InSelfDir $src) {
            # 同じフォルダに置いた exe は自己更新するか、手動で差し替える
            switch ($t.Name) {
                'yt-dlp' { Write-Info 'yt-dlp を更新（同じフォルダの exe）'; [void](Invoke-Native $src @('-U')) }
                'Deno'   { Write-Info 'Deno を更新（同じフォルダの exe）';   [void](Invoke-Native $src @('upgrade')) }
                default  { Write-Warn ("{0} は同じフォルダの exe なので自動更新できません。新しい版を手動で差し替えてください。" -f $t.Name) }
            }
        } elseif ($hasWinget) {
            Write-Info ("更新確認: {0}" -f $t.Id)
            [void](Invoke-Native 'winget.exe' @('upgrade', '--id', $t.Id, '-e', '--accept-source-agreements', '--accept-package-agreements'))
        } elseif ($t.Name -eq 'yt-dlp') {
            [void](Invoke-Native $src @('-U'))
        } else {
            Write-Warn ("{0} は winget がないため自動更新できません。" -f $t.Name)
        }
    }
    Update-SessionPath
    $ver = Get-CommandSource 'yt-dlp.exe'
    if ($ver) { Write-Ok ('yt-dlp のバージョン: ' + (& $ver --version)) }
}

# 文字列から http(s) の URL を取り出す（空白・改行区切りで複数可、重複は除く）
# 「」や () で囲まれていたり、文末の 。 . , が付いていたりしても URL 部分だけを取る
function Get-UrlsFromText([string]$Text) {
    if (-not $Text) { return @() }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $urls = foreach ($m in [regex]::Matches($Text, 'https?://[^\s"''<>`「」『』【】（）＜＞、。，．！？]+')) {
        $u = $m.Value.TrimEnd('.', ',', ';', ':', '!', '?')
        # 末尾の ) は、URL 内に対応する ( がなければ外側の括弧とみなして外す
        while ($u.EndsWith(')') -and ($u.Split('(').Count -lt $u.Split(')').Count)) {
            $u = $u.Substring(0, $u.Length - 1).TrimEnd('.', ',', ';', ':', '!', '?')
        }
        if ($u -match '^https?://.+' -and $seen.Add($u)) { $u }
    }
    return @($urls)
}

# クリップボードから URL を取り出す
function Get-ClipboardUrls {
    try {
        $text = Get-Clipboard -Raw -ErrorAction Stop
    } catch {
        return @()
    }
    return Get-UrlsFromText $text
}

# 動画ファイルの直リンクか（ページ URL ではないか）
function Test-DirectMedia([string]$Url) {
    return ($Url -match '\.(m3u8|mpd|mp4|webm|mkv|m4a|mp3|ts)(\?|$)') -or ($Url -match 'X-Amz-Signature=')
}

# 署名付き URL（S3 形式）の有効期限を返す。該当しなければ $null
function Get-SignedUrlExpiry([string]$Url) {
    if ($Url -notmatch 'X-Amz-Date=(\d{8}T\d{6}Z)') { return $null }
    $date = $Matches[1]
    if ($Url -notmatch 'X-Amz-Expires=(\d+)') { return $null }
    $sec = [int]$Matches[1]
    $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
    $issued = [datetime]::ParseExact($date, "yyyyMMdd'T'HHmmss'Z'", [Globalization.CultureInfo]::InvariantCulture, $styles)
    return $issued.AddSeconds($sec).ToLocalTime()
}

function Show-Status {
    $mode = $Modes[$Config.Mode].Name
    $cookie = if ($Config.Cookies) { "ON（$($Config.CookieBrowser)）" } else { 'OFF' }
    $pl = if ($Config.Playlist) { 'ON（全部）' } else { 'OFF（1本だけ）' }
    $link = if (Get-ProtocolCommand) { '登録済み' } else { '未登録' }
    Write-Host ''
    Write-Host '──────────────────────────────────────────────' -ForegroundColor DarkGray
    Write-Host (" 保存先: {0}" -f $OutDir)
    Write-Host (" モード: {0}   cookie: {1}   再生リスト: {2}   ブラウザ連携: {3}" -f $mode, $cookie, $pl, $link)
    Write-Host ' [m]モード  [c]cookie  [p]再生リスト  [s]探索  [b]ブラウザ連携  [o]保存先を開く  [u]更新  [q]終了' -ForegroundColor DarkGray
    Write-Host '──────────────────────────────────────────────' -ForegroundColor DarkGray
}

function Select-Mode {
    foreach ($k in $Modes.Keys) {
        $mark = if ($k -eq $Config.Mode) { '*' } else { ' ' }
        Write-Host (" {0} [{1}] {2}" -f $mark, $k, $Modes[$k].Name)
    }
    $ans = (Read-Host '番号を入力（Enter で変更しない）').Trim()
    if ($Modes.Contains($ans)) {
        $Config.Mode = $ans
        Save-Config
        Write-Ok ("モード: {0}" -f $Modes[$ans].Name)
    }
}

# ファイル名に使えない文字を _ に置き換える
function Get-SafeFileName([string]$Name) {
    $s = ($Name -replace '[\\/:*?"<>|\x00-\x1f]', '_').Trim().TrimEnd('.', ' ')
    if ($s.Length -gt 120) { $s = $s.Substring(0, 120).TrimEnd('.', ' ') }
    return $s
}

# 保存先に同じ名前（拡張子違いを含む）があれば "名前 (2)" のように番号を付ける
function Get-UniqueBaseName([string]$Dir, [string]$Base) {
    $names = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $Dir) {
        foreach ($f in [IO.Directory]::EnumerateFiles($Dir)) {
            [void]$names.Add([IO.Path]::GetFileNameWithoutExtension($f))
        }
    }
    $cand = $Base
    $i = 2
    while ($names.Contains($cand)) {
        $cand = "$Base ($i)"
        $i++
    }
    return $cand
}

# どのダウンロードにも付ける yt-dlp の引数
function Get-CommonArgs([string]$OutTmpl) {
    $a = @()
    $a += $Modes[$Config.Mode].Args
    $a += @(
        '--embed-metadata', '--embed-thumbnail', '--embed-chapters',
        '--progress', '--console-title', '--windows-filenames',
        '-P', $OutDir,
        '-o', $OutTmpl
    )
    if ($Config.Playlist) { $a += '--yes-playlist' } else { $a += '--no-playlist' }
    return $a
}

# 1 本ダウンロードする。'ok'（成功）/ 'unsupported'（yt-dlp の非対応サイト）/ 'fail'（それ以外の失敗）を返す
function Invoke-Download([string]$Url) {
    $tb = $Config.TitleBytes
    $outTmpl = "%(title).${tb}B [%(id).20B].%(ext)s"

    $direct = Test-DirectMedia $Url
    $expiry = Get-SignedUrlExpiry $Url
    $ref = ''
    if ($direct) {
        Write-Warn '動画ファイルの直リンクです。'
        if ($expiry) {
            $left = [int][math]::Floor(($expiry - (Get-Date)).TotalMinutes)
            if ($left -lt 0) {
                Write-Err ("このURLは {0:yyyy-MM-dd HH:mm} に期限切れです。元ページからURLを取り直してください。" -f $expiry)
                return 'fail'
            }
            Write-Warn ("URLの有効期限: {0:yyyy-MM-dd HH:mm}（残り約 {1} 分）" -f $expiry, $left)
        }
        $ref = (Read-Host '元ページのURL（403 対策。不要なら Enter）').Trim().Trim('"')

        # 直リンクは URL の末尾（master.m3u8 なら master）がタイトルと ID になり、
        # 別の動画でも同じファイル名になって「ダウンロード済み」と判断され飛ばされる。
        # そのためファイル名をここで決め、既存ファイルと重ならないようにする。
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $name = Get-SafeFileName ((Read-Host ("ファイル名（拡張子なし。Enter で {0}）" -f $stamp)).Trim().Trim('"'))
        if (-not $name) { $name = $stamp }
        $name = Get-UniqueBaseName $OutDir $name
        # % は yt-dlp の出力テンプレートの記号なので %% にする
        $outTmpl = ($name -replace '%', '%%') + '.%(ext)s'
        Write-Info ("保存名: {0}" -f $name)
    }

    $ytArgs = Get-CommonArgs $outTmpl
    if ($Config.Cookies)  { $ytArgs += @('--cookies-from-browser', $Config.CookieBrowser) }
    if ($ref)             { $ytArgs += @('--referer', $ref) }

    Write-Info ("ダウンロード開始: {0}" -f $Url)
    $ytArgs += @('--', $Url)
    $r = Invoke-YtDlp $ytArgs

    if ($r.ExitCode -eq 0) {
        Write-Ok '完了しました。'
        return 'ok'
    }

    Write-Err ("失敗しました（終了コード {0}）。" -f $r.ExitCode)
    if (-not $direct -and $r.ErrorText -match 'Unsupported URL') {
        return 'unsupported'
    }
    if ($direct -and $expiry -and ((Get-Date) -gt $expiry)) {
        Write-Warn '・URLの期限が切れています。元ページからURLを取り直してください。'
    } elseif ($direct) {
        Write-Warn '・403 なら元ページのURLを入れて再試行、ログインが必要なページなら [c] で cookie を ON に。'
    } else {
        Write-Warn '・まず [u] で更新。年齢制限・会員限定なら [c] で cookie を ON に。'
        Write-Warn '・ブラウザで再生できているなら [s] で動画の URL を探せます。'
    }
    return 'fail'
}

# ---------------------------------------------------------------------
# 動画 URL の自動探索（Edge を Chrome DevTools Protocol で操作し、通信から .m3u8 などを拾う）
#
# F12 の開発者ツールは使わない。CDP の接続はページから見えるウィンドウの大きさを変えず、
# Debugger・Runtime の機能も有効にしないので、debugger 文での停止や console を使った検出も起こさない。
# ---------------------------------------------------------------------

# Edge の exe を探す（テスト用に環境変数 YTDL_BROWSER で別のブラウザを指定できる）
function Find-Edge {
    if ($env:YTDL_BROWSER -and (Test-Path -LiteralPath $env:YTDL_BROWSER)) { return $env:YTDL_BROWSER }
    foreach ($root in @('HKCU:', 'HKLM:')) {
        try {
            $p = (Get-ItemProperty -LiteralPath "$root\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe" -ErrorAction Stop).'(default)'
            if ($p -and (Test-Path -LiteralPath $p)) { return $p }
        } catch { }
    }
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LOCALAPPDATA)) {
        if (-not $base) { continue }
        $p = Join-Path $base 'Microsoft\Edge\Application\msedge.exe'
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

# ランチャー専用の Edge プロファイルの場所（普段使いの Edge とは別。ログイン状態はここに残る）
function Get-EdgeProfileDir {
    if ($env:YTDL_BROWSER_PROFILE) { return $env:YTDL_BROWSER_PROFILE }
    return (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'yt-dlp-launcher\edge-profile')
}

# 起動済みのブラウザのデバッグ用の接続先（ws://～）を返す。応答がなければ $null
function Get-DevToolsEndpoint([string]$ProfileDir) {
    $f = Join-Path $ProfileDir 'DevToolsActivePort'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try {
        $fs = New-Object IO.FileStream($f, 'Open', 'Read', 'ReadWrite')
        $sr = New-Object IO.StreamReader($fs)
        $lines = @($sr.ReadToEnd() -split "`r?`n")
        $sr.Dispose()
    } catch { return $null }
    if ($lines.Count -lt 2 -or $lines[0] -notmatch '^\d+$' -or -not $lines[1]) { return $null }
    $port = $lines[0].Trim()
    $path = $lines[1].Trim()
    try {
        $req = [Net.WebRequest]::Create("http://127.0.0.1:$port/json/version")
        $req.Proxy = $null
        $req.Timeout = 1500
        $req.GetResponse().Close()
    } catch { return $null }
    return "ws://127.0.0.1:$port$path"
}

# 探索用の Edge を起動し、デバッグ用の接続先を返す。失敗したら $null
function Start-SniffBrowser {
    $exe = Find-Edge
    if (-not $exe) {
        Write-Err 'Microsoft Edge が見つかりません。'
        return $null
    }
    $dir = Get-EdgeProfileDir
    # 前回の Edge が開いたままなら、それにつなぐ
    $ep = Get-DevToolsEndpoint $dir
    if ($ep) { return $ep }

    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Remove-Item -LiteralPath (Join-Path $dir 'DevToolsActivePort') -Force -ErrorAction SilentlyContinue
    # msImplicitSignin を切り、Windows の Microsoft アカウントへの自動サインイン（と同期）をさせない
    $bArgs = @('--remote-debugging-port=0', "--user-data-dir=$dir", '--no-first-run', '--no-default-browser-check', '--disable-features=msImplicitSignin')
    if ($env:YTDL_BROWSER_ARGS) { $bArgs += @($env:YTDL_BROWSER_ARGS -split '\s+' | Where-Object { $_ }) }
    $bArgs += 'about:blank'
    try {
        Start-Process -FilePath $exe -ArgumentList (ConvertTo-ArgString $bArgs) | Out-Null
    } catch {
        Write-Err ("Edge を起動できませんでした: {0}" -f $_.Exception.Message)
        return $null
    }
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        $ep = Get-DevToolsEndpoint $dir
        if ($ep) { return $ep }
    }
    Write-Err 'Edge に接続できませんでした。ランチャー用の Edge のウィンドウが開いていれば、閉じてからやり直してください。'
    return $null
}

# 探索用の Edge を閉じ、終わるまで待つ（次の探索で、終了途中の Edge につながないように）
function Close-SniffBrowser($Cdp) {
    try { [void](Invoke-Cdp $Cdp 'Browser.close' @{} '' 3000) } catch { }
    $dir = Get-EdgeProfileDir
    $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline -and (Get-DevToolsEndpoint $dir)) { Start-Sleep -Milliseconds 200 }
    Remove-Item -LiteralPath (Join-Path $dir 'DevToolsActivePort') -Force -ErrorAction SilentlyContinue
}

# --- CDP の通信 ---

# 解析するイベント（それ以外は量が多いので解析せずに捨てる）
$CdpWantedEvents = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($e in @('Network.requestWillBeSent', 'Network.responseReceived', 'Network.loadingFinished',
                 'Target.attachedToTarget', 'Target.detachedFromTarget', 'Target.targetDestroyed',
                 'Target.targetInfoChanged', 'Inspector.detached')) {
    [void]$CdpWantedEvents.Add($e)
}

function Connect-Cdp([string]$Url) {
    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    $ws.Options.Proxy = $null
    try {
        [void]$ws.ConnectAsync([Uri]$Url, [Threading.CancellationToken]::None).Wait(10000)
    } catch { }
    if ($ws.State -ne [Net.WebSockets.WebSocketState]::Open) {
        $ws.Dispose()
        throw 'Edge のデバッグ用の接続を開けませんでした。'
    }
    return @{
        Ws      = $ws
        Buf     = New-Object byte[] 65536
        Ms      = New-Object IO.MemoryStream
        Task    = $null
        NextId  = 0
        Events  = New-Object 'System.Collections.Generic.Queue[object]'
        Replies = @{}
        Ignore  = New-Object 'System.Collections.Generic.HashSet[int]'
    }
}

function Close-Cdp($Cdp) {
    if (-not $Cdp) { return }
    try { $Cdp.Ws.Dispose() } catch { }
}

# CDP の命令を送り、その id を返す
function Send-Cdp($Cdp, [string]$Method, $Params, [string]$SessionId) {
    $Cdp.NextId++
    if ($null -eq $Params) { $Params = @{} }
    $msg = [ordered]@{ id = $Cdp.NextId; method = $Method; params = $Params }
    if ($SessionId) { $msg.sessionId = $SessionId }
    $json = ConvertTo-Json -InputObject $msg -Depth 10 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $seg = [ArraySegment[byte]]::new($bytes)
    [void]$Cdp.Ws.SendAsync($seg, [Net.WebSockets.WebSocketMessageType]::Text, $true, [Threading.CancellationToken]::None).Wait(10000)
    return $Cdp.NextId
}

# 返事を待たない命令
function Send-CdpNoReply($Cdp, [string]$Method, $Params, [string]$SessionId) {
    $id = Send-Cdp $Cdp $Method $Params $SessionId
    [void]$Cdp.Ignore.Add($id)
}

# メッセージを 1 件受け取る。$TimeoutMs までに来なければ $null。接続が切れたら例外
function Receive-CdpMessage($Cdp, [int]$TimeoutMs) {
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ($true) {
        if (-not $Cdp.Task) {
            if ($Cdp.Ws.State -ne [Net.WebSockets.WebSocketState]::Open) { throw (New-Object IO.IOException 'CDP の接続が切れました。') }
            $Cdp.Task = $Cdp.Ws.ReceiveAsync([ArraySegment[byte]]::new($Cdp.Buf), [Threading.CancellationToken]::None)
        }
        $left = [int]($deadline - [DateTime]::UtcNow).TotalMilliseconds
        if ($left -lt 0) { $left = 0 }
        if (-not $Cdp.Task.Wait($left)) { return $null }
        $r = $Cdp.Task.Result
        $Cdp.Task = $null
        if ($r.MessageType -eq [Net.WebSockets.WebSocketMessageType]::Close) { throw (New-Object IO.IOException 'CDP の接続が切れました。') }
        $Cdp.Ms.Write($Cdp.Buf, 0, $r.Count)
        if ($r.EndOfMessage) {
            $s = [Text.Encoding]::UTF8.GetString($Cdp.Ms.GetBuffer(), 0, [int]$Cdp.Ms.Length)
            $Cdp.Ms.SetLength(0)
            return $s
        }
    }
}

# 1 件受け取り、返事なら Replies へ、必要なイベントなら Events へ入れる。何か受け取れば $true
function Read-Cdp($Cdp, [int]$TimeoutMs) {
    $s = Receive-CdpMessage $Cdp $TimeoutMs
    if ($null -eq $s) { return $false }
    $head = $s.Substring(0, [Math]::Min(100, $s.Length))
    if ($head -match '^\{"method":"([^"]+)"' -and -not $CdpWantedEvents.Contains($Matches[1])) { return $true }
    try { $o = $s | ConvertFrom-Json -ErrorAction Stop } catch { return $true }
    if ($null -ne $o.id) {
        $id = [int]$o.id
        if ($Cdp.Ignore.Remove($id)) { return $true }
        $Cdp.Replies[$id] = $o
    } elseif ($o.method) {
        $Cdp.Events.Enqueue($o)
    }
    return $true
}

# 命令を送って返事を待ち、result を返す。エラーや時間切れは例外
function Invoke-Cdp($Cdp, [string]$Method, $Params = $null, [string]$SessionId = '', [int]$TimeoutMs = 10000) {
    $id = Send-Cdp $Cdp $Method $Params $SessionId
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while (-not $Cdp.Replies.ContainsKey($id)) {
        $left = [int]($deadline - [DateTime]::UtcNow).TotalMilliseconds
        if ($left -le 0) { throw "CDP の返事がありません: $Method" }
        [void](Read-Cdp $Cdp ([Math]::Min($left, 500)))
    }
    $r = $Cdp.Replies[$id]
    $Cdp.Replies.Remove($id)
    if ($r.error) { throw ("CDP のエラー（{0}）: {1}" -f $Method, $r.error.message) }
    return $r.result
}

# --- 候補の判定 ---

# ヘッダーの値を大文字・小文字を区別せずに取り出す
function Get-HeaderValue($Headers, [string]$Name) {
    if ($null -eq $Headers) { return '' }
    foreach ($p in $Headers.PSObject.Properties) {
        if ($p.Name -ieq $Name) { return [string]$p.Value }
    }
    return ''
}

# URL と MIME タイプから、動画の候補の種類を返す（'m3u8' / 'mpd' / 'file'。候補でなければ $null）
function Get-MediaKind([string]$Url, [string]$Mime) {
    $path = ($Url -split '[?#]')[0].ToLowerInvariant()
    $m = ([string]$Mime).ToLowerInvariant()
    if ($path -match '\.m3u8$' -or $m -match 'mpegurl') { return 'm3u8' }
    if ($path -match '\.mpd$' -or $m -eq 'application/dash+xml') { return 'mpd' }
    # HLS・DASH の断片や字幕・鍵は候補にしない
    if ($path -match '\.(ts|m4s|m4f|m4v?s|aac|vtt|webvtt|srt|key)$' -or $m -match 'mp2t') { return $null }
    if ($path -match '\.(mp4|m4v|webm|mov|mkv|flv)$' -or $m -match '^video/') { return 'file' }
    return $null
}

function New-SniffCandidate([string]$Url, [string]$Kind) {
    return [pscustomobject]@{
        Url        = $Url
        Kind       = $Kind
        Referer    = ''
        Origin     = ''
        Size       = 0
        IsMaster   = $false
        Bandwidth  = 0
        Resolution = ''
        Duration   = $null
        Live       = $false
        Drm        = $false
        Variants   = @()
        BodyRead   = $false
        BodyTries  = 0
        LastTry    = [datetime]::MinValue
        Session    = ''
        RequestId  = ''
        Found      = Get-Date
        Order      = 0
    }
}

# m3u8 の中身から、master か・最大ビットレート・再生時間・DRM を読み取る
function Read-M3u8Info($Cand, [string]$Text) {
    if ($Text -notmatch '#EXTM3U') { return }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $lines = $Text -split "`r?`n"
    if ($Text -match '#EXT-X-STREAM-INF') {
        $Cand.IsMaster = $true
        $variants = @()
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -notmatch '^#EXT-X-STREAM-INF:(.*)$') { continue }
            $attr = $Matches[1]
            $bw = 0
            if ($attr -match '(?:^|,)BANDWIDTH=(\d+)') { $bw = [long]$Matches[1] }
            $res = ''
            if ($attr -match 'RESOLUTION=(\d+x\d+)') { $res = $Matches[1] }
            if ($bw -gt $Cand.Bandwidth) { $Cand.Bandwidth = $bw; $Cand.Resolution = $res }
            # 次の「#」で始まらない行がその画質の URI
            for ($j = $i + 1; $j -lt $lines.Count; $j++) {
                $u = $lines[$j].Trim()
                if (-not $u -or $u.StartsWith('#')) { continue }
                try { $variants += ([Uri]::new([Uri]$Cand.Url, $u)).AbsoluteUri } catch { }
                break
            }
        }
        $Cand.Variants = $variants
    } else {
        $sum = 0.0
        foreach ($m in [regex]::Matches($Text, '#EXTINF:\s*([\d.]+)')) {
            $sum += [double]::Parse($m.Groups[1].Value, $inv)
        }
        $Cand.Duration = $sum
        $Cand.Live = ($Text -notmatch '#EXT-X-ENDLIST')
    }
    if ($Text -match '#EXT-X-(SESSION-)?KEY:[^\r\n]*(METHOD=SAMPLE-AES|KEYFORMAT="(com\.widevine|com\.apple\.streamingkeydelivery|com\.microsoft\.playready|urn:uuid:))') {
        $Cand.Drm = $true
    }
}

# mpd の中身から、最大ビットレート・再生時間・DRM を読み取る
function Read-MpdInfo($Cand, [string]$Text) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    if ($Text -match '<(\w+:)?ContentProtection') { $Cand.Drm = $true }
    if ($Text -match 'type="dynamic"') { $Cand.Live = $true }
    if ($Text -match 'mediaPresentationDuration="P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:([\d.]+)S)?"') {
        $d = 0.0
        if ($Matches[1]) { $d += [double]$Matches[1] * 86400 }
        if ($Matches[2]) { $d += [double]$Matches[2] * 3600 }
        if ($Matches[3]) { $d += [double]$Matches[3] * 60 }
        if ($Matches[4]) { $d += [double]::Parse($Matches[4], $inv) }
        $Cand.Duration = $d
    }
    foreach ($m in [regex]::Matches($Text, '<(?:\w+:)?Representation\b[^>]*?\bbandwidth="(\d+)"')) {
        $bw = [long]$m.Groups[1].Value
        if ($bw -gt $Cand.Bandwidth) { $Cand.Bandwidth = $bw }
    }
}

# DRM のかかった単一画質の m3u8 があれば、それを含む master も DRM 扱いにする
function Update-DrmFlags($Cands) {
    $drmUrls = @($Cands | Where-Object { $_.Drm } | ForEach-Object { $_.Url })
    if ($drmUrls.Count -eq 0) { return }
    foreach ($c in $Cands) {
        if ($c.IsMaster -and -not $c.Drm) {
            foreach ($v in $c.Variants) { if ($drmUrls -contains $v) { $c.Drm = $true; break } }
        }
    }
}

# 候補の順位（大きいほど上）。Tier: 4 master m3u8 / 3 mpd / 2 本編らしい m3u8 / 1 その他 / 0 広告らしい m3u8
function Get-CandidateTier($c) {
    switch ($c.Kind) {
        'm3u8' {
            if ($c.IsMaster) { return 4 }
            if ($c.Live) { return 2 }
            if ($null -eq $c.Duration) { return 1 }
            if ($c.Duration -ge $Sniff.AdSeconds) { return 2 }
            return 0
        }
        'mpd'  { return 3 }
        default { return 1 }
    }
}

function Get-CandidateMetric($c) {
    switch ($c.Kind) {
        'm3u8' { if ($c.IsMaster) { return [double]$c.Bandwidth } elseif ($null -ne $c.Duration) { return [double]$c.Duration } else { return 0.0 } }
        'mpd'  { return [double]$c.Bandwidth }
        default { return [double]$c.Size }
    }
}

# 候補を順位の高い順に並べる。master の m3u8 に含まれる各画質の m3u8 は、master と重複するので外す
function Get-SortedCandidates($Cands) {
    $variants = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($c in @($Cands)) { foreach ($v in $c.Variants) { [void]$variants.Add($v) } }
    $Cands = @($Cands | Where-Object { $_.IsMaster -or -not $variants.Contains($_.Url) })
    return @($Cands | Sort-Object -Property `
        @{ Expression = { Get-CandidateTier $_ }; Descending = $true },
        @{ Expression = { Get-CandidateMetric $_ }; Descending = $true },
        @{ Expression = { $_.Order }; Descending = $false })
}

function Format-Duration([double]$Sec) {
    $t = [TimeSpan]::FromSeconds([math]::Round($Sec))
    return ('{0}:{1:00}:{2:00}' -f [int][math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds)
}

# 候補の説明（一覧の表示用）
function Format-Candidate($c) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $desc = switch ($c.Kind) {
        'm3u8' {
            if ($c.IsMaster) {
                $s = 'HLS 目録'
                if ($c.Resolution) { $s += ' ' + $c.Resolution }
                if ($c.Bandwidth)  { $s += ' / ' + ($c.Bandwidth / 1e6).ToString('0.0', $inv) + ' Mbps' }
                $s
            } elseif ($c.Live) {
                'HLS ライブ'
            } elseif ($null -ne $c.Duration) {
                $s = 'HLS ' + (Format-Duration $c.Duration)
                if ($c.Duration -lt $Sniff.AdSeconds) { $s += '（広告の可能性）' }
                $s
            } else {
                'HLS'
            }
        }
        'mpd' {
            $s = 'DASH'
            if ($null -ne $c.Duration) { $s += ' ' + (Format-Duration $c.Duration) }
            if ($c.Bandwidth) { $s += ' / ' + ($c.Bandwidth / 1e6).ToString('0.0', $inv) + ' Mbps' }
            if ($c.Live) { $s += ' ライブ' }
            $s
        }
        default {
            $s = 'ファイル'
            if ($c.Size) { $s += ' ' + ($c.Size / 1MB).ToString('0.0', $inv) + ' MB' }
            $s
        }
    }
    if ($c.Drm) { $desc += ' [DRM]' }
    return $desc
}

# 長い文字列を画面の幅に収まるよう切り詰める
function Limit-Text([string]$Text, [int]$Max) {
    if ($Max -lt 10) { $Max = 10 }
    if ($Text.Length -le $Max) { return $Text }
    return $Text.Substring(0, $Max - 1) + '…'
}

function Get-ConsoleWidth {
    try { $w = [Console]::WindowWidth; if ($w -gt 20) { return $w } } catch { }
    return 120
}

# --- 探索の本体 ---

# CDP のイベントを 1 件処理する
function Invoke-SniffEvent($Cdp, $S, $Ev) {
    $sid = [string]$Ev.sessionId
    $p = $Ev.params
    switch ($Ev.method) {
        'Target.attachedToTarget' {
            # iframe（別ドメイン）やワーカー。通信の監視を有効にしてから動かし始める
            # （ブラウザ全体への通知＝自分で接続したタブの通知は無視する。設定し直すと iframe の接続が切れるため）
            if (-not $sid) { return }
            $child = [string]$p.sessionId
            try { [void](Invoke-Cdp $Cdp 'Network.enable' @{} $child 5000) } catch { }
            try { [void](Invoke-Cdp $Cdp 'Target.setAutoAttach' @{ autoAttach = $true; waitForDebuggerOnStart = $true; flatten = $true } $child 5000) } catch { }
            try { Send-CdpNoReply $Cdp 'Runtime.runIfWaitingForDebugger' @{} $child } catch { }
        }
        'Target.detachedFromTarget' {
            if ([string]$p.sessionId -eq $S.PageSession) { $S.Closed = $true }
        }
        'Target.targetDestroyed' {
            if ([string]$p.targetId -eq $S.TargetId) { $S.Closed = $true }
        }
        'Target.targetInfoChanged' {
            if ([string]$p.targetInfo.targetId -eq $S.TargetId -and $p.targetInfo.title) { $S.Title = [string]$p.targetInfo.title }
        }
        'Inspector.detached' {
            if ($sid -eq $S.PageSession) { $S.Closed = $true }
        }
        'Network.requestWillBeSent' {
            $h = $p.request.headers
            $S.Req["$sid|$($p.requestId)"] = @{
                Referer = Get-HeaderValue $h 'Referer'
                Origin  = Get-HeaderValue $h 'Origin'
                Doc     = [string]$p.documentURL
            }
        }
        'Network.responseReceived' {
            $r = $p.response
            $url = [string]$r.url
            if ($url -notmatch '^https?://') { return }
            if ([int]$r.status -ge 400) { return }
            $kind = Get-MediaKind $url ([string]$r.mimeType)
            if (-not $kind) { return }

            # ファイルの大きさ（Range 指定の応答なら Content-Range の全体の大きさ）
            $size = [long]0
            $cr = Get-HeaderValue $r.headers 'Content-Range'
            if ($cr -match '/(\d+)\s*$') { $size = [long]$Matches[1] }
            else { [void][long]::TryParse((Get-HeaderValue $r.headers 'Content-Length'), [ref]$size) }

            $key = "$sid|$($p.requestId)"
            if ($S.Cands.Contains($url)) {
                $c = $S.Cands[$url]
                if ($size -gt $c.Size) { $c.Size = $size }
                $S.ByReq[$key] = $c
                return
            }
            if ($kind -eq 'file' -and $size -gt 0 -and $size -lt $Sniff.MinFileSize) { return }

            $c = New-SniffCandidate $url $kind
            $c.Size = $size
            $c.Session = $sid
            $c.RequestId = [string]$p.requestId
            $req = $S.Req[$key]
            if ($req) {
                $c.Referer = if ($req.Referer) { $req.Referer } else { $req.Doc }
                $c.Origin = $req.Origin
            }
            $S.Count++
            $c.Order = $S.Count
            $S.Cands[$url] = $c
            $S.ByReq[$key] = $c
            $S.LastNew = Get-Date
            Write-Host ('  見つけた: [{0}] {1}' -f $kind, (Limit-Text $url ((Get-ConsoleWidth) - 22))) -ForegroundColor DarkCyan
        }
        'Network.loadingFinished' {
            $c = $S.ByReq["$sid|$($p.requestId)"]
            if ($c) {
                $c.Session = $sid
                $c.RequestId = [string]$p.requestId
                [void](Read-CandidateBody $Cdp $S $c)
            }
        }
    }
}

# m3u8・mpd の中身を Edge から取り出して読む（読めたら $true）
function Read-CandidateBody($Cdp, $S, $c) {
    if ($c.Kind -eq 'file' -or $c.BodyRead -or -not $c.RequestId -or $c.BodyTries -ge 5) { return $false }
    $c.BodyTries++
    $c.LastTry = Get-Date
    try {
        $b = Invoke-Cdp $Cdp 'Network.getResponseBody' @{ requestId = $c.RequestId } $c.Session 5000
    } catch { return $false }
    $c.BodyRead = $true
    $text = [string]$b.body
    if ($b.base64Encoded) {
        try { $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($text)) } catch { return $false }
    }
    if ($c.Kind -eq 'm3u8') { Read-M3u8Info $c $text } else { Read-MpdInfo $c $text }
    Update-DrmFlags @($S.Cands.Values)
    return $true
}

# 読み込み完了の通知が来ない（ページが中身を読まない）候補も、少し待ってから中身を読みにいく
function Read-PendingBodies($Cdp, $S, [double]$MinAgeSec) {
    $now = Get-Date
    foreach ($c in @($S.Cands.Values)) {
        if (-not $c.BodyRead -and $c.Kind -ne 'file' -and ($now - $c.Found).TotalSeconds -ge $MinAgeSec -and
            ($MinAgeSec -eq 0 -or ($now - $c.LastTry).TotalSeconds -ge 1)) {
            [void](Read-CandidateBody $Cdp $S $c)
        }
    }
}

# 探索を終える条件を満たすまでイベントを処理する。
# 'done'（候補あり）/ 'none'（見つからない）/ 'abort'（q で中止）/ 'closed'（Edge が閉じられた）を返す
function Wait-Sniff($Cdp, $S, [bool]$Auto) {
    $start = Get-Date
    while ($true) {
        while ($Cdp.Events.Count -gt 0) {
            # 戻り値が混ざると判定を誤るので捨てる
            $null = Invoke-SniffEvent $Cdp $S $Cdp.Events.Dequeue()
        }
        $count = $S.Cands.Count
        if ($S.Closed) { if ($count -gt 0) { return 'done' } else { return 'closed' } }
        if ($count -gt 0) { Read-PendingBodies $Cdp $S 1.5 }

        while (Test-KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'Enter') {
                if ($count -gt 0) { return 'done' }
                return 'none'
            }
            if ($k.KeyChar -eq 'q') { return 'abort' }
        }

        $now = Get-Date
        if ($count -gt 0 -and $Auto) {
            $best = (Get-SortedCandidates @($S.Cands.Values))[0]
            $tier = Get-CandidateTier $best
            $quiet = ($now - $S.LastNew).TotalSeconds
            if ($tier -ge 3 -and $quiet -ge $Sniff.QuietMaster) { return 'done' }
            if ($tier -ge 1 -and $quiet -ge $Sniff.QuietOther) { return 'done' }
        }
        if (($now - $start).TotalSeconds -ge $Sniff.Timeout) {
            if ($count -gt 0) { return 'done' }
            return 'none'
        }
        try {
            [void](Read-Cdp $Cdp 200)
        } catch {
            # 接続が切れた＝Edge が閉じられた
            $S.Closed = $true
        }
    }
}

# 候補の一覧を表示し、数秒数えてから 1 位を選ぶ。その間に番号キーで選び直せる。
# 選んだ番号（0 始まり）/ -1（中止）/ -2（探索を続ける）を返す
function Select-SniffCandidate($List, [bool]$CanContinue) {
    $n = [Math]::Min($List.Count, 9)
    $width = Get-ConsoleWidth
    Write-Host ''
    Write-Info '見つかった動画の URL（上ほど有力）:'
    for ($i = 0; $i -lt $n; $i++) {
        $c = $List[$i]
        $d = Format-Candidate $c
        $color = if ($c.Drm) { 'DarkGray' } elseif ($i -eq 0) { 'White' } else { 'Gray' }
        Write-Host ('  [{0}] {1}' -f ($i + 1), $d) -ForegroundColor $color
        Write-Host ('      {0}' -f (Limit-Text $c.Url ($width - 7))) -ForegroundColor DarkGray
    }
    if ($List.Count -gt $n) { Write-Host ('  ほか {0} 件' -f ($List.Count - $n)) -ForegroundColor DarkGray }

    $keys = '番号キーで変更 / [Enter] すぐ開始'
    if ($CanContinue) { $keys += ' / [w] 探索を続ける' }
    $keys += ' / [q] 中止'
    Write-Host (' [1] を {0} 秒後にダウンロードします（{1}）' -f $Sniff.Countdown, $keys) -ForegroundColor Magenta
    $deadline = (Get-Date).AddSeconds($Sniff.Countdown)
    while ((Get-Date) -lt $deadline) {
        while (Test-KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'Enter') { return 0 }
            if ($k.KeyChar -eq 'q') { return -1 }
            if ($CanContinue -and $k.KeyChar -eq 'w') { return -2 }
            $d = 0
            if ([int]::TryParse([string]$k.KeyChar, [ref]$d) -and $d -ge 1 -and $d -le $n) { return ($d - 1) }
        }
        Start-Sleep -Milliseconds 50
    }
    return 0
}

# CDP の cookie を、yt-dlp の --cookies で読める Netscape 形式に変換する
function ConvertTo-NetscapeCookies($Cookies) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("# Netscape HTTP Cookie File`n")
    foreach ($c in @($Cookies)) {
        if ($null -eq $c) { continue }
        $domain = [string]$c.domain
        $name = ([string]$c.name) -replace '[\t\r\n]', ''
        $value = ([string]$c.value) -replace '[\t\r\n]', ''
        if (-not $domain) { continue }
        $prefix = if ($c.httpOnly) { '#HttpOnly_' } else { '' }
        $sub = if ($domain.StartsWith('.')) { 'TRUE' } else { 'FALSE' }
        $path = if ($c.path) { [string]$c.path } else { '/' }
        $secure = if ($c.secure) { 'TRUE' } else { 'FALSE' }
        $exp = [long]0
        if (-not $c.session -and [double]$c.expires -gt 0) { $exp = [long][math]::Floor([double]$c.expires) }
        [void]$sb.Append(("{0}{1}`t{2}`t{3}`t{4}`t{5}`t{6}`t{7}`n" -f $prefix, $domain, $sub, $path, $secure, $exp, $name, $value))
    }
    return $sb.ToString()
}

# 探索で見つけた URL を、Edge から取った Referer・User-Agent・cookie を付けて落とす。成功なら $true
function Invoke-SniffDownload($Cand, [string]$Title, [string]$UserAgent, $Cookies) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $name = Get-SafeFileName $Title
    if (-not $name) { $name = $stamp }
    $name = Get-UniqueBaseName $OutDir $name
    $outTmpl = ($name -replace '%', '%%') + '.%(ext)s'

    $ytArgs = Get-CommonArgs $outTmpl
    if ($Cand.Referer) { $ytArgs += @('--referer', $Cand.Referer) }
    if ($Cand.Origin)  { $ytArgs += @('--add-header', ('Origin:' + $Cand.Origin)) }
    if ($UserAgent)    { $ytArgs += @('--user-agent', $UserAgent) }

    $cookieFile = $null
    if (@($Cookies).Count -gt 0) {
        $cookieFile = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($cookieFile, (ConvertTo-NetscapeCookies $Cookies), (New-Object Text.UTF8Encoding($false)))
        $ytArgs += @('--cookies', $cookieFile)
    }
    try {
        Write-Info ("保存名: {0}" -f $name)
        Write-Info ("ダウンロード開始: {0}" -f $Cand.Url)
        $ytArgs += @('--', $Cand.Url)
        $r = Invoke-YtDlp $ytArgs
    } finally {
        if ($cookieFile) { Remove-Item -LiteralPath $cookieFile -Force -ErrorAction SilentlyContinue }
    }
    if ($r.ExitCode -eq 0) {
        Write-Ok '完了しました。'
        return $true
    }
    Write-Err ("失敗しました（終了コード {0}）。" -f $r.ExitCode)
    Write-Warn '・URL の期限が短いサイトがあります。もう一度 [s] で探索してください。'
    return $false
}

# ページを Edge で開いて動画の URL を探し、見つけたものを落とす。成功なら $true
function Invoke-Sniff([string]$PageUrl) {
    Write-Info 'Edge でページを開いて、動画の URL を探します。'
    $ep = Start-SniffBrowser
    if (-not $ep) { return $false }

    $cdp = $null
    $chosen = $null
    $title = ''
    $ua = ''
    $cookies = @()
    try {
        $cdp = Connect-Cdp $ep
        $ua = [string](Invoke-Cdp $cdp 'Browser.getVersion').userAgent

        $targetId = [string](Invoke-Cdp $cdp 'Target.createTarget' @{ url = 'about:blank' }).targetId
        # 起動時に開いた空のタブを閉じる
        foreach ($ti in @((Invoke-Cdp $cdp 'Target.getTargets').targetInfos)) {
            if ($ti.type -eq 'page' -and $ti.targetId -ne $targetId -and $ti.url -eq 'about:blank') {
                try { [void](Invoke-Cdp $cdp 'Target.closeTarget' @{ targetId = [string]$ti.targetId } '' 3000) } catch { }
            }
        }
        $sid = [string](Invoke-Cdp $cdp 'Target.attachToTarget' @{ targetId = $targetId; flatten = $true }).sessionId

        $S = @{
            Cands       = [ordered]@{}
            ByReq       = @{}
            Req         = @{}
            Count       = 0
            LastNew     = Get-Date
            PageSession = $sid
            TargetId    = $targetId
            Title       = ''
            Closed      = $false
        }
        [void](Invoke-Cdp $cdp 'Network.enable' @{} $sid)
        [void](Invoke-Cdp $cdp 'Target.setAutoAttach' @{ autoAttach = $true; waitForDebuggerOnStart = $true; flatten = $true } $sid)
        try { [void](Invoke-Cdp $cdp 'Target.activateTarget' @{ targetId = $targetId }) } catch { }
        [void](Invoke-Cdp $cdp 'Page.navigate' @{ url = $PageUrl } $sid 30000)

        Write-Host ' Edge でページを開きました。動画が始まらなければ、Edge で再生ボタンを押してください。' -ForegroundColor Magenta
        Write-Host ' ログインが必要なら、その Edge でログインしてください（次回からはログインしたままになります）。' -ForegroundColor DarkGray
        Write-Host ' [Enter] ここで探索を終える  [q] 中止' -ForegroundColor DarkGray

        $auto = $true
        while ($true) {
            $res = Wait-Sniff $cdp $S $auto
            if ($res -eq 'abort') { Write-Warn '中止しました。'; return $false }
            if ($res -eq 'closed') { Write-Warn 'Edge が閉じられました。'; return $false }
            if ($res -eq 'none') {
                Write-Err '動画の URL が見つかりませんでした。'
                Write-Warn '・Edge で動画が再生されていたか確かめてください。再生できないページでは探せません。'
                return $false
            }
            if (-not $S.Closed) { try { Read-PendingBodies $Cdp $S 0 } catch { } }
            $list = Get-SortedCandidates @($S.Cands.Values)
            $sel = Select-SniffCandidate $list (-not $S.Closed)
            if ($sel -eq -1) { Write-Warn '中止しました。'; return $false }
            if ($sel -eq -2) {
                Write-Host ' 探索を続けます。[Enter] で終える  [q] 中止' -ForegroundColor DarkGray
                $auto = $false
                continue
            }
            $chosen = $list[$sel]
            break
        }

        if ($chosen.Drm) {
            Write-Err 'この動画は DRM で保護されているため、ダウンロードできません。'
            return $false
        }

        if (-not $S.Closed) {
            try {
                $info = Invoke-Cdp $cdp 'Target.getTargetInfo' @{ targetId = $targetId } '' 3000
                if ($info.targetInfo.title) { $S.Title = [string]$info.targetInfo.title }
            } catch { }
        }
        $title = $S.Title
        # 断片が別のドメインから配られることがあるので、プロファイルの cookie をすべて渡す
        try { $cookies = @((Invoke-Cdp $cdp 'Storage.getCookies' @{} '' 5000).cookies) } catch { $cookies = @() }

    } catch {
        Write-Err ("探索に失敗しました: {0}" -f $_.Exception.Message)
        return $false
    } finally {
        # 成功・中止・失敗のどれでも Edge を閉じる（プロファイルとログイン状態は残る）
        if ($cdp) { Close-SniffBrowser $cdp }
        Close-Cdp $cdp
    }

    # ページのタイトルの末尾に付きがちなサイト名などはそのまま残す（削ると別の動画と区別しにくくなるため）
    return (Invoke-SniffDownload $chosen $title $ua $cookies)
}

# ---------------------------------------------------------------------
# ブラウザ連携（ytdl: のリンクとブックマークレット）
# ---------------------------------------------------------------------

$ProtocolKey = 'HKCU:\Software\Classes\ytdl'
$Bookmarklet = "javascript:location.href='ytdl:'+encodeURIComponent(location.href)"

# 起動時の引数（ytdl:https%3A%2F%2F～）から URL を取り出す。http(s) の URL でなければ $null
function ConvertFrom-LaunchArg([string]$Arg) {
    if (-not $Arg) { return $null }
    $s = $Arg.Trim().Trim('"')
    if ($s -match '^ytdl:(?://)?(.*)$') { $s = $Matches[1] }
    # エンコードが二重になっていても読めるよう、http(s):// になるまで最大 3 回デコードする
    for ($i = 0; $i -lt 3 -and $s -notmatch '^https?://'; $i++) {
        try { $s = [Uri]::UnescapeDataString($s) } catch { return $null }
    }
    # 空白・制御文字・" を含むものは捨てる
    if ($s -match '^https?://[^\s"\x00-\x1f]+$') { return $s }
    return $null
}

# 登録されている ytdl: の起動コマンド（未登録なら $null）
function Get-ProtocolCommand {
    try {
        return [string](Get-ItemProperty -LiteralPath "$ProtocolKey\shell\open\command" -ErrorAction Stop).'(default)'
    } catch {
        return $null
    }
}

function Get-ExpectedProtocolCommand {
    return ('"{0}" "%1"' -f $env:YTDL_SELF)
}

function Register-Protocol {
    New-Item -Path "$ProtocolKey\shell\open\command" -Force | Out-Null
    Set-ItemProperty -LiteralPath $ProtocolKey -Name '(default)' -Value 'URL:yt-dlp-launcher'
    New-ItemProperty -LiteralPath $ProtocolKey -Name 'URL Protocol' -Value '' -PropertyType String -Force | Out-Null
    Set-ItemProperty -LiteralPath "$ProtocolKey\shell\open\command" -Name '(default)' -Value (Get-ExpectedProtocolCommand)
}

function Unregister-Protocol {
    Remove-Item -LiteralPath $ProtocolKey -Recurse -Force -ErrorAction SilentlyContinue
}

# 登録先の .bat が無くなっていたら（.bat を移したら）、今の .bat に登録し直す
function Repair-ProtocolRegistration {
    if (-not $env:YTDL_SELF) { return }
    $cmd = Get-ProtocolCommand
    if (-not $cmd -or $cmd -eq (Get-ExpectedProtocolCommand)) { return }
    if ($cmd -match '^"([^"]+)"') {
        if (Test-Path -LiteralPath $Matches[1]) { return }
    }
    try {
        Register-Protocol
        Write-Info 'ブラウザ連携の登録先を、この .bat に更新しました。'
    } catch { }
}

# [b] キー：ブラウザ連携の登録・ブックマークレットのコピー・登録の解除
function Invoke-BrowserLinkMenu {
    if (-not $env:YTDL_SELF) {
        Write-Err '.bat から起動したときだけ登録できます。'
        return
    }
    $cmd = Get-ProtocolCommand
    if ($cmd) {
        Write-Info 'ブラウザ連携は登録済みです。'
        Write-Host (" 登録先: {0}" -f $cmd) -ForegroundColor DarkGray
        $ans = (Read-Host '[Enter] ブックマークレットをもう一度コピー  [r] 登録し直す  [d] 登録を解除').Trim()
        if ($ans -eq 'd') {
            Unregister-Protocol
            Write-Ok '登録を解除しました。ブラウザのブックマークレットも削除してください。'
            return
        }
        if ($ans -eq 'r') {
            try { Register-Protocol; Write-Ok '登録し直しました。' } catch { Write-Err ("登録できませんでした: {0}" -f $_.Exception.Message); return }
        }
    } else {
        try {
            Register-Protocol
            Write-Ok 'ブラウザ連携を登録しました（このユーザーだけ。管理者権限は使っていません）。'
        } catch {
            Write-Err ("登録できませんでした: {0}" -f $_.Exception.Message)
            return
        }
    }
    try { Set-Clipboard -Value $Bookmarklet } catch { }
    Write-Host ''
    Write-Info 'ブックマークレットをクリップボードにコピーしました。ブラウザに登録してください。'
    Write-Host '  1. ブラウザのお気に入りバー（ブックマークバー）を右クリック →「ページの追加」'
    Write-Host '     （表示されていなければ Ctrl+Shift+B で表示）'
    Write-Host '  2. 名前は「yt-dlp で落とす」など。URL の欄に Ctrl+V で貼り付けて保存'
    Write-Host '  3. 動画のページでそのお気に入りを押すと、ページの URL がこのランチャーに送られる'
    Write-Host '  4. 初回は「このサイトで yt-dlp-launcher を開きますか」と聞かれるので、'
    Write-Host '     「常に許可」にチェックを入れて「開く」を押す'
    Write-Host (" ブックマークレット: {0}" -f $Bookmarklet) -ForegroundColor DarkGray
}

# --- 開いているランチャーへ URL を渡す（名前付きパイプ） ---

# 開いているランチャーに URL を送る。送れたら $true
function Send-ToRunningLauncher([string]$Url) {
    $c = $null
    try {
        $c = New-Object System.IO.Pipes.NamedPipeClientStream('.', $PipeName, [IO.Pipes.PipeDirection]::Out)
        $c.Connect(1500)
        $w = New-Object IO.StreamWriter($c, (New-Object Text.UTF8Encoding($false)))
        $w.Write($Url)
        $w.Flush()
        $w.Dispose()
        return $true
    } catch {
        return $false
    } finally {
        if ($c) { try { $c.Dispose() } catch { } }
    }
}

# URL を受け取る名前付きパイプを、別スレッドで待ち受ける
function Start-PipeServer {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript({
        param($Name, $Shared)
        # 受け口を持つのは最初に起動したランチャーだけ（ミューテックスで決める）
        $created = $false
        $mutex = New-Object System.Threading.Mutex($true, "Local\$Name", [ref]$created)
        if (-not $created) {
            $mutex.Dispose()
            $Shared.PipeBusy = $true
            return
        }
        $Shared.Mutex = $mutex
        $new = { New-Object System.IO.Pipes.NamedPipeServerStream($Name, [IO.Pipes.PipeDirection]::In, 4) }
        $next = $null
        while ($true) {
            while (-not $next) {
                try { $next = & $new } catch { Start-Sleep -Milliseconds 200 }
            }
            $srv = $next
            $next = $null
            try {
                $srv.WaitForConnection()
                # 続けて送られても取りこぼさないよう、読む前に次の受け口を作っておく
                try { $next = & $new } catch { }
                $r = New-Object IO.StreamReader($srv, (New-Object Text.UTF8Encoding($false)))
                $text = $r.ReadToEnd()
                foreach ($l in ($text -split "`n")) {
                    $l = $l.Trim()
                    if ($l) { $Shared.Queue.Enqueue($l) }
                }
            } catch {
            } finally {
                $srv.Dispose()
            }
        }
    }).AddArgument($PipeName).AddArgument($Shared)
    $script:PipeServer = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

# 受け取った URL をすべて取り出す（http(s) の URL だけ）
function Get-InboxUrls {
    $urls = @()
    $item = $null
    while ($Shared.Queue.TryDequeue([ref]$item)) {
        $u = ConvertFrom-LaunchArg $item
        if ($u) { $urls += $u }
    }
    return $urls
}

# メインの入力欄。キー入力を 1 文字ずつ読みながら、ブラウザから届いた URL も待つ。
# @{ Text = 入力した文字列 } か @{ Inbox = $true }（ブラウザから届いた）を返す
function Read-MainInput([string]$Prompt) {
    try { $redirected = [Console]::IsInputRedirected } catch { $redirected = $true }
    if ($redirected) {
        $t = Read-Host $Prompt
        if ($null -eq $t) { return $null }
        return @{ Text = $t }
    }
    Write-Host ($Prompt + ': ') -NoNewline
    $sb = New-Object System.Text.StringBuilder
    $widths = New-Object 'System.Collections.Generic.List[int]'
    while ($true) {
        if ($sb.Length -eq 0 -and $Shared.Queue.Count -gt 0) {
            Write-Host ''
            return @{ Inbox = $true }
        }
        if (-not (Test-KeyAvailable)) {
            Start-Sleep -Milliseconds 50
            continue
        }
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Enter') {
            # 複数行の貼り付けは、続けて届いた改行を空白に置き換えて 1 回の入力にまとめる
            Start-Sleep -Milliseconds 30
            if (Test-KeyAvailable) {
                [void]$sb.Append(' ')
                $widths.Add(1)
                Write-Host ' ' -NoNewline
                continue
            }
            Write-Host ''
            return @{ Text = $sb.ToString() }
        }
        if ($k.Key -eq 'Backspace') {
            if ($sb.Length -gt 0) {
                $sb.Length--
                $w = $widths[$widths.Count - 1]
                $widths.RemoveAt($widths.Count - 1)
                Write-Host (("`b" * $w) + (' ' * $w) + ("`b" * $w)) -NoNewline
            }
            continue
        }
        if ($k.Key -eq 'Escape') {
            $w = 0
            foreach ($x in $widths) { $w += $x }
            Write-Host (("`b" * $w) + (' ' * $w) + ("`b" * $w)) -NoNewline
            $sb.Length = 0
            $widths.Clear()
            continue
        }
        $ch = $k.KeyChar
        if ([int]$ch -eq 0 -or [char]::IsControl($ch)) { continue }
        [void]$sb.Append($ch)
        # 全角文字は 2 マス分
        $widths.Add($(if ([int]$ch -ge 0x1100) { 2 } else { 1 }))
        Write-Host $ch -NoNewline
    }
}

# 1 件の URL を落とす。yt-dlp の非対応サイトなら自動で探索に切り替える。成功なら $true
function Invoke-UrlJob([string]$Url) {
    $res = Invoke-Download $Url
    if ($res -eq 'ok') { return $true }
    if ($res -eq 'unsupported') {
        Write-Warn 'yt-dlp が対応していないサイトです。ブラウザで動画の URL を探します。'
        return (Invoke-Sniff $Url)
    }
    return $false
}

# テストでは関数の定義だけを読み込む
if ($env:YTDL_TEST -eq '1') { return }

# ---------------------------------------------------------------------
# メイン
# ---------------------------------------------------------------------

# ブラウザ連携から起動されたとき：開いているランチャーがあれば URL を渡して終わる
$LaunchUrl = ConvertFrom-LaunchArg $env:YTDL_ARG
if ($env:YTDL_ARG -and -not $LaunchUrl) {
    Write-Err ("受け取った URL を読めませんでした: {0}" -f $env:YTDL_ARG)
}
if ($LaunchUrl -and (Send-ToRunningLauncher $LaunchUrl)) {
    exit 0
}

Import-Config
$OutDir = Resolve-OutDir

if (-not (Initialize-Dependencies)) {
    Read-Host 'Enter で終了'
    exit 1
}
if (-not (Test-Path -LiteralPath $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir | Out-Null
}

Start-PipeServer
Repair-ProtocolRegistration
if ($LaunchUrl) { $Shared.Queue.Enqueue($LaunchUrl) }

Write-Host (" yt-dlp ランチャー {0}  {1}" -f $LauncherVersion, $RepoUrl) -ForegroundColor DarkGray
Write-Ok 'URL をコピーしてから Enter を押すとダウンロードします（URL を直接貼り付けても可、複数可）。'
Write-Host (" 設定ファイル: {0}" -f $ConfigPath) -ForegroundColor DarkGray

$pipeWarned = $false
:main while ($true) {
    if ($Shared.PipeBusy -and -not $pipeWarned) {
        Write-Warn '別のランチャーが開いているため、ブラウザから送った URL はそちらで落とします。'
        $pipeWarned = $true
    }
    Show-Status

    # クリップボードの URL（このセッションでダウンロード済みのものは除く）
    $clipUrls = @(Get-ClipboardUrls | Where-Object { -not $State.Done.Contains($_) })
    if ($clipUrls.Count -gt 0) {
        $preview = $clipUrls[0]
        if ($preview.Length -gt 90) { $preview = $preview.Substring(0, 90) + '…' }
        Write-Host (" クリップボード: {0}" -f $preview) -ForegroundColor Magenta
        if ($clipUrls.Count -gt 1) { Write-Host ("   ほか {0} 件" -f ($clipUrls.Count - 1)) -ForegroundColor Magenta }
        $prompt = 'URL（Enter でクリップボードのURLを使う）'
    } else {
        $prompt = 'URL'
    }

    $inp = Read-MainInput $prompt
    if ($null -eq $inp) { break main }

    if ($inp.Inbox) {
        # ブラウザから届いた URL は、処理済みでもダウンロードする
        $urls = @(Get-InboxUrls)
        foreach ($u in $urls) { Write-Info ("ブラウザから受け取りました: {0}" -f $u) }
        if ($urls.Count -eq 0) { continue main }
    } else {
        $cmd = $inp.Text.Trim()

        # [s]：探索（「s URL」のように続けて書いてもよい）
        if ($cmd -match '^s(?:\s+(.*))?$') {
            $target = @(Get-UrlsFromText $Matches[1])
            if ($target.Count -eq 0) {
                if ($clipUrls.Count -gt 0) {
                    $ans = (Read-Host ("探索するページの URL（Enter で {0}）" -f (Limit-Text $clipUrls[0] 60))).Trim()
                    if ($ans) { $target = @(Get-UrlsFromText $ans) } else { $target = @($clipUrls[0]) }
                } else {
                    $target = @(Get-UrlsFromText (Read-Host '探索するページの URL'))
                }
            }
            if ($target.Count -eq 0) { continue main }
            if (Invoke-Sniff $target[0]) { [void]$State.Done.Add($target[0]) }
            try { $Host.UI.RawUI.WindowTitle = $WindowTitle } catch { }
            continue main
        }

        switch -Regex ($cmd) {
            '^q$' { break main }
            '^m$' { Select-Mode; continue main }
            '^c$' { $Config.Cookies  = -not $Config.Cookies;  Save-Config; continue main }
            '^p$' { $Config.Playlist = -not $Config.Playlist; Save-Config; continue main }
            '^b$' { Invoke-BrowserLinkMenu; continue main }
            '^o$' { Start-Process explorer.exe $OutDir; continue main }
            '^u$' { Update-Tools; continue main }
        }

        if ($cmd -eq '') {
            $urls = $clipUrls
            if ($urls.Count -eq 0) { continue main }
        } else {
            # 直接入力した URL は処理済みでもダウンロードする（やり直したいとき用）
            $urls = @(Get-UrlsFromText $cmd)
            if ($urls.Count -eq 0) {
                Write-Warn 'URL が見つかりません（http:// か https:// で始まるものを入れてください）。'
                continue main
            }
        }
    }

    $ok = 0
    foreach ($u in $urls) {
        # 成功したものだけ処理済みにする（失敗したものは [c] などで設定を変えて Enter で再試行できる）
        if (Invoke-UrlJob $u) {
            $ok++
            [void]$State.Done.Add($u)
        }
    }
    if ($urls.Count -gt 1) {
        Write-Info ("{0} 件中 {1} 件成功" -f $urls.Count, $ok)
    }
    try { $Host.UI.RawUI.WindowTitle = $WindowTitle } catch { }
}

# 受信スレッドが残っていても確実に終了する
[Environment]::Exit(0)
