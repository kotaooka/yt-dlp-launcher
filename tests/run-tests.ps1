# ランチャーのテスト（開発用）
#
# PowerShell 7（Linux・Windows）と Windows PowerShell 5.1 で動く。Chromium 系のブラウザ、Python 3、FFmpeg、yt-dlp が要る。
#   pwsh -NoProfile -File tests/run-tests.ps1 -Browser /path/to/chrome
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1 -Browser "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" -BrowserArgs '--headless=new' -Python python
# このファイルは BOM 付き UTF-8 で保存する（5.1 は BOM が無いと Shift-JIS として読み、日本語が化ける）。
#
# ランチャーの .bat を関数だけ読み込み（環境変数 YTDL_TEST=1）、
# 単体テストと、テスト用サーバー（tests/server.py）のページを相手にした自動探索のテストを行う。
param(
    [Parameter(Mandatory = $true)][string]$Browser,
    [string]$BrowserArgs = '--headless=new --no-sandbox',
    [string]$Python = 'python3'
)

$ErrorActionPreference = 'Stop'
$RepoDir = Split-Path -Parent $PSScriptRoot
$Work = Join-Path ([IO.Path]::GetTempPath()) ('ytdl-test-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $Work | Out-Null
$Fx = Join-Path $Work 'fx'
New-Item -ItemType Directory -Path $Fx | Out-Null

$script:Pass = 0
$script:Fail = 0
function Assert([string]$Name, [bool]$Cond, [string]$Detail = '') {
    if ($Cond) {
        $script:Pass++
        Write-Host ("  合格: {0}" -f $Name) -ForegroundColor Green
    } else {
        $script:Fail++
        Write-Host ("  不合格: {0}  {1}" -f $Name, $Detail) -ForegroundColor Red
    }
}
function Section([string]$Name) { Write-Host ''; Write-Host "=== $Name ===" -ForegroundColor Cyan }

# BOM なし UTF-8 で書く（5.1 の Set-Content は既定で Shift-JIS になり、HTML の charset と食い違う）
function Write-Utf8([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding $false))
}

# ---------------------------------------------------------------------
# 素材を作る
# ---------------------------------------------------------------------
function New-Hls([string]$Dir, [string]$Size) {
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    & ffmpeg -hide_banner -loglevel error -f lavfi -i "testsrc=size=${Size}:rate=10" -f lavfi -i 'sine=frequency=440' `
        -t 6 -c:v libx264 -g 20 -c:a aac -shortest -f hls -hls_time 2 -hls_playlist_type vod `
        -hls_segment_filename (Join-Path $Dir 'seg%d.ts') (Join-Path $Dir 'index.m3u8')
}
New-Hls (Join-Path $Fx 'hls/v1') '320x240'
New-Hls (Join-Path $Fx 'hls/v2') '160x120'
$master = "#EXTM3U`n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=320x240`nv1/index.m3u8`n#EXT-X-STREAM-INF:BANDWIDTH=300000,RESOLUTION=160x120`nv2/index.m3u8`n"
Write-Utf8 (Join-Path $Fx 'hls/master.m3u8') $master
Copy-Item -Recurse (Join-Path $Fx 'hls') (Join-Path $Fx 'protected')

# 広告（15 秒）と本編（10 分）の単一画質の m3u8（順位のテスト用。中身の断片は使い回し）
$ad = "#EXTM3U`n#EXT-X-TARGETDURATION:5`n" + ((1..3 | ForEach-Object { "#EXTINF:5.0,`nhls/v1/seg0.ts`n" }) -join '') + "#EXT-X-ENDLIST`n"
$main = "#EXTM3U`n#EXT-X-TARGETDURATION:10`n" + ((1..60 | ForEach-Object { "#EXTINF:10.0,`nhls/v1/seg0.ts`n" }) -join '') + "#EXT-X-ENDLIST`n"
Write-Utf8 (Join-Path $Fx 'ad.m3u8') $ad
Write-Utf8 (Join-Path $Fx 'main.m3u8') $main

# DRM（SAMPLE-AES）
$drmMaster = "#EXTM3U`n#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360`ndrm_media.m3u8`n"
$drmMedia = "#EXTM3U`n#EXT-X-TARGETDURATION:10`n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=`"skd://key`",KEYFORMAT=`"com.apple.streamingkeydelivery`"`n#EXTINF:10.0,`nseg0.ts`n#EXT-X-ENDLIST`n"
Write-Utf8 (Join-Path $Fx 'drm_master.m3u8') $drmMaster
Write-Utf8 (Join-Path $Fx 'drm_media.m3u8') $drmMedia

# 動画ファイル（大きいものと、候補から外すべき小さいもの）
& ffmpeg -hide_banner -loglevel error -f lavfi -i 'testsrc=size=640x480:rate=25' -t 8 -c:v libx264 -preset ultrafast -crf 10 (Join-Path $Fx 'big.mp4')
& ffmpeg -hide_banner -loglevel error -f lavfi -i 'testsrc=size=64x48:rate=5' -t 1 -c:v libx264 (Join-Path $Fx 'small.mp4')

# ページ。URL は JavaScript で組み立て、yt-dlp の汎用抽出が HTML から直接見つけないようにする
function Set-Page([string]$Name, [string]$Body) {
    $html = "<!doctype html><html><head><meta charset='utf-8'><title>$($Name -replace '\.html$','') テスト</title></head><body>$Body</body></html>"
    Write-Utf8 (Join-Path $Fx $Name) $html
}
$ext = "'.m3' + 'u8'"
Set-Page 'plain.html' '<p>動画はありません</p>'
Set-Page 'page_basic.html' "<script>const get=u=>fetch(u).then(r=>r.text()); const e=$ext; get('/hls/master'+e).then(()=>get('/hls/v1/index'+e)).then(()=>get('/hls/v2/index'+e));</script>"
# 中身を読まないページ（読み込み完了の通知が来ない場合）
Set-Page 'page_noread.html' "<script>const e=$ext; fetch('/hls/master'+e);</script>"
Set-Page 'player.html' "<script>const get=u=>fetch(u).then(r=>r.text()); const e=$ext; get('/hls/master'+e).then(()=>get('/hls/v1/index'+e));</script>"
Set-Page 'page_protected.html' "<script>const get=u=>fetch(u).then(r=>r.text()); const e=$ext; get('/protected/master'+e).then(()=>get('/protected/v1/index'+e));</script>"
Set-Page 'page_ads.html' "<script>const get=u=>fetch(u).then(r=>r.text()); const e=$ext; get('/ad'+e).then(()=>get('/main'+e));</script>"
Set-Page 'page_drm.html' "<script>const get=u=>fetch(u).then(r=>r.text()); const e=$ext; get('/drm_master'+e).then(()=>get('/drm_media'+e));</script>"
Set-Page 'page_file.html' "<script>fetch('/big'+'.mp4'); fetch('/small'+'.mp4');</script>"
# 開発者ツールの検出：debugger 文で止まった時間・ウィンドウの大きさの差・console で Error を表示したときの stack の読み出し
Set-Page 'page_detect.html' @"
<div id="msg">checking</div>
<script>
let detected = '';
const t0 = performance.now(); debugger; if (performance.now() - t0 > 100) detected += 'debugger ';
if (window.outerWidth - window.innerWidth > 160 || window.outerHeight - window.innerHeight > 160) detected += 'size ';
const err = new Error(); Object.defineProperty(err, 'stack', { get() { detected += 'console '; return ''; } });
console.log(err);
setTimeout(() => {
  if (detected) { document.getElementById('msg').textContent = 'Sorry streaming service is unavailable'; fetch('/detected?' + detected); return; }
  const e = $ext; fetch('/hls/master' + e).then(r => r.text()).then(() => fetch('/hls/v1/index' + e)).then(r => r.text());
}, 300);
</script>
"@

# ---------------------------------------------------------------------
# サーバーを起動する
# ---------------------------------------------------------------------
function Get-FreePort {
    $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $l.Start(); $p = $l.LocalEndpoint.Port; $l.Stop(); return $p
}
$PortA = Get-FreePort
$PortB = Get-FreePort
$server = Start-Process -FilePath $Python -ArgumentList @('-I', (Join-Path $PSScriptRoot 'server.py'), $Fx, $PortA, $PortB) -PassThru
$env:NO_PROXY = 'localhost,127.0.0.1,127.0.0.2'
$env:no_proxy = $env:NO_PROXY
Start-Sleep -Seconds 1
$A = "http://127.0.0.1:$PortA"
$B = "http://127.0.0.2:$PortB"

try {
    # -----------------------------------------------------------------
    # ランチャーの関数を読み込む
    # -----------------------------------------------------------------
    $env:YTDL_TEST = '1'
    $env:YTDL_SELF = ''
    $env:YTDL_BROWSER = $Browser
    $env:YTDL_BROWSER_ARGS = $BrowserArgs
    $env:YTDL_BROWSER_PROFILE = Join-Path $Work 'profile'
    $copy = Join-Path $Work 'launcher.ps1'
    Copy-Item (Join-Path $RepoDir 'yt-dlp-launcher.bat') $copy
    # .bat の起動部分と同じく UTF-8 として読む（5.1 の . $copy は BOM なしを Shift-JIS として読む）
    . ([ScriptBlock]::Create([IO.File]::ReadAllText($copy, [Text.Encoding]::UTF8)))

    $script:Config = [ordered]@{ OutDir = ''; CookieBrowser = 'firefox'; TitleBytes = 80; Mode = '1'; Cookies = $false; Playlist = $false }
    $script:ConfigReadOnly = $true
    $OutDir = Join-Path $Work 'out'
    New-Item -ItemType Directory -Path $OutDir | Out-Null
    $Sniff.Countdown = 1
    $Sniff.QuietMaster = 2
    $Sniff.QuietOther = 3
    $Sniff.Timeout = 30

    # -----------------------------------------------------------------
    Section '既存の関数（8）'
    $u = @(Get-UrlsFromText '見て「https://example.com/a?b=1」と (https://ex.org/x_(y)) です。https://example.com/a?b=1')
    Assert 'URL を括弧・句読点から切り出し、重複を除く' (($u -join ' ') -eq 'https://example.com/a?b=1 https://ex.org/x_(y)') ($u -join ' ')
    Assert '直リンクの判定（m3u8）' (Test-DirectMedia 'https://cdn.example.com/x/master.m3u8?token=1')
    Assert '直リンクの判定（ページ）' (-not (Test-DirectMedia 'https://example.com/watch?v=1'))
    Assert '同名ファイルに番号を付ける' ((Get-UniqueBaseName $OutDir 'abc') -eq 'abc')

    # -----------------------------------------------------------------
    Section '起動時の引数（ytdl:）の読み取り（7）'
    Assert 'エンコードされた URL を戻す' ((ConvertFrom-LaunchArg 'ytdl:https%3A%2F%2Fexample.com%2Fwatch%3Fv%3D1%26t%3D2') -eq 'https://example.com/watch?v=1&t=2')
    Assert 'ytdl:// 形式も読む' ((ConvertFrom-LaunchArg 'ytdl://https%3A%2F%2Fexample.com%2F') -eq 'https://example.com/')
    Assert '二重エンコードも読む' ((ConvertFrom-LaunchArg 'ytdl:https%253A%252F%252Fexample.com%252Fa') -eq 'https://example.com/a')
    Assert 'http(s) 以外は捨てる' ($null -eq (ConvertFrom-LaunchArg 'ytdl:file%3A%2F%2F%2Fc%3A%2Fwindows'))
    Assert '" や空白を含むものは捨てる' ($null -eq (ConvertFrom-LaunchArg 'ytdl:https%3A%2F%2Fa.com%2F%22%20%26calc'))
    Assert '空なら $null' ($null -eq (ConvertFrom-LaunchArg ''))

    Section '名前付きパイプでの受け渡し（7）'
    Start-PipeServer
    Start-Sleep -Milliseconds 500
    Assert '開いているランチャーに送れる' (Send-ToRunningLauncher 'ytdl:https%3A%2F%2Fexample.com%2Fv%3F1')
    Assert '2 件目も送れる' (Send-ToRunningLauncher 'https://example.org/b')
    Start-Sleep -Milliseconds 500
    $got = @(Get-InboxUrls)
    Assert '受け取った URL を順に取り出せる' (($got -join ' ') -eq 'https://example.com/v?1 https://example.org/b') ($got -join ' ')
    $first = $script:PipeServer
    $Shared.PipeBusy = $false
    Start-PipeServer
    Start-Sleep -Milliseconds 800
    Assert '2 つ目のランチャーは受け口を使えないと分かる' ($Shared.PipeBusy)
    Assert '1 つ目のランチャーには引き続き送れる' (Send-ToRunningLauncher 'https://example.net/c')
    Start-Sleep -Milliseconds 300
    $got = @(Get-InboxUrls)
    Assert '1 つ目が受け取る' (($got -join ' ') -eq 'https://example.net/c') ($got -join ' ')

    # -----------------------------------------------------------------
    Section '候補の判定'
    Assert 'm3u8 を URL から判定' ((Get-MediaKind 'https://a/x/index.m3u8?t=1' '') -eq 'm3u8')
    Assert 'm3u8 を MIME から判定' ((Get-MediaKind 'https://a/playlist?f=hls' 'application/x-mpegURL') -eq 'm3u8')
    Assert 'mpd を判定' ((Get-MediaKind 'https://a/manifest.mpd' '') -eq 'mpd')
    Assert '断片 .ts は候補にしない' ($null -eq (Get-MediaKind 'https://a/seg1.ts' 'video/mp2t'))
    Assert '断片 .m4s は候補にしない' ($null -eq (Get-MediaKind 'https://a/chunk-1.m4s' 'video/iso.segment'))
    Assert '動画ファイルを判定' ((Get-MediaKind 'https://a/v.mp4' 'video/mp4') -eq 'file')
    Assert '画像は候補にしない' ($null -eq (Get-MediaKind 'https://a/i.png' 'image/png'))

    $c = New-SniffCandidate 'https://cdn.example.com/a/master.m3u8' 'm3u8'
    Read-M3u8Info $c $master
    Assert 'master を見分け、最大ビットレートを読む' ($c.IsMaster -and $c.Bandwidth -eq 800000 -and $c.Resolution -eq '320x240')
    Assert '各画質の URL を絶対 URL にする' (($c.Variants -join ' ') -eq 'https://cdn.example.com/a/v1/index.m3u8 https://cdn.example.com/a/v2/index.m3u8')
    $c2 = New-SniffCandidate 'https://cdn.example.com/main.m3u8' 'm3u8'
    Read-M3u8Info $c2 $main
    Assert '単一画質の再生時間を合計する' ($c2.Duration -eq 600 -and -not $c2.Live)
    $c3 = New-SniffCandidate 'https://cdn.example.com/drm_media.m3u8' 'm3u8'
    Read-M3u8Info $c3 $drmMedia
    Assert 'SAMPLE-AES を DRM と判定' ($c3.Drm)
    $c4 = New-SniffCandidate 'https://cdn.example.com/aes.m3u8' 'm3u8'
    Read-M3u8Info $c4 "#EXTM3U`n#EXT-X-KEY:METHOD=AES-128,URI=`"k.bin`"`n#EXTINF:4,`na.ts`n"
    Assert 'AES-128 は DRM ではない（yt-dlp で落とせる）' (-not $c4.Drm -and $c4.Live)

    $mpd = '<MPD type="static" mediaPresentationDuration="PT1H2M3.5S"><Period><AdaptationSet><Representation id="1" bandwidth="2500000"/><Representation id="2" bandwidth="500000"/></AdaptationSet></Period></MPD>'
    $d1 = New-SniffCandidate 'https://a/m.mpd' 'mpd'
    Read-MpdInfo $d1 $mpd
    Assert 'mpd の再生時間と最大ビットレートを読む' ($d1.Duration -eq 3723.5 -and $d1.Bandwidth -eq 2500000 -and -not $d1.Drm)
    $d2 = New-SniffCandidate 'https://a/m2.mpd' 'mpd'
    Read-MpdInfo $d2 '<MPD><Period><AdaptationSet><ContentProtection schemeIdUri="urn:uuid:edef8ba9-79d6-4ace-a3c8-27dcd51d21ed"/></AdaptationSet></Period></MPD>'
    Assert 'mpd の ContentProtection を DRM と判定' ($d2.Drm)

    $f1 = New-SniffCandidate 'https://a/v.mp4' 'file'; $f1.Size = 50MB; $f1.Order = 1
    $ad1 = New-SniffCandidate 'https://a/ad.m3u8' 'm3u8'; $ad1.Duration = 15; $ad1.Order = 2
    $c2.Order = 3; $d1.Order = 4; $c.Order = 5
    $sorted = Get-SortedCandidates @($f1, $ad1, $c2, $d1, $c)
    $v1 = New-SniffCandidate 'https://cdn.example.com/a/v1/index.m3u8' 'm3u8'; $v1.Duration = 600; $v1.Order = 6
    Assert 'master に含まれる画質は一覧から外す' (@(Get-SortedCandidates @($c, $v1)).Count -eq 1)
    Assert '順位: master → mpd → 本編 m3u8 → ファイル → 広告' ((($sorted | ForEach-Object { $_.Url }) -join ' ') -eq 'https://cdn.example.com/a/master.m3u8 https://a/m.mpd https://cdn.example.com/main.m3u8 https://a/v.mp4 https://a/ad.m3u8') ((($sorted | ForEach-Object { $_.Url }) -join ' '))

    $ck = ConvertTo-NetscapeCookies @(
        [pscustomobject]@{ domain = '.example.com'; path = '/'; secure = $true; httpOnly = $true; session = $false; expires = 1893456000.5; name = 'a'; value = 'x y' },
        [pscustomobject]@{ domain = 'localhost'; path = '/p'; secure = $false; httpOnly = $false; session = $true; expires = -1; name = 'b'; value = "1`t2" })
    $exp = "# Netscape HTTP Cookie File`n#HttpOnly_.example.com`tTRUE`t/`tTRUE`t1893456000`ta`tx y`nlocalhost`tFALSE`t/p`tFALSE`t0`tb`t12`n"
    Assert 'cookie を Netscape 形式にする' ($ck -eq $exp) $ck

    # -----------------------------------------------------------------
    Section 'yt-dlp の非対応サイトの判定'
    $r = Invoke-Download "$A/plain.html"
    Assert 'Unsupported URL を見分けて unsupported を返す' ($r -eq 'unsupported') $r

    # -----------------------------------------------------------------
    # 自動探索。ダウンロードの代わりに、選ばれた候補を控える
    $origDownload = ${function:Invoke-SniffDownload}
    function Invoke-SniffDownload($Cand, [string]$Title, [string]$UserAgent, $Cookies) {
        $script:Captured = @{ Cand = $Cand; Title = $Title; UA = $UserAgent; Cookies = @($Cookies) }
        return $true
    }

    Section '自動探索: 通常のページ（1）'
    $script:Captured = $null
    $ok = Invoke-Sniff "$A/page_basic.html"
    Assert '探索が成功する' ($ok)
    Assert '1 位に master.m3u8 を選ぶ' ($script:Captured -and $script:Captured.Cand.Url -eq "$A/hls/master.m3u8") $script:Captured.Cand.Url
    Assert 'master の画質を読み取っている' ($script:Captured.Cand.IsMaster -and $script:Captured.Cand.Bandwidth -eq 800000)
    Assert 'Referer にページの URL を入れる' ($script:Captured.Cand.Referer -eq "$A/page_basic.html") $script:Captured.Cand.Referer
    Assert 'ページのタイトルを取る' ($script:Captured.Title -eq 'page_basic テスト') $script:Captured.Title

    Section '自動探索: ページが中身を読まない m3u8'
    $script:Captured = $null
    $ok = Invoke-Sniff "$A/page_noread.html"
    Assert '読み込み完了の通知が来なくても見つける' ($ok -and $script:Captured.Cand.Url -eq "$A/hls/master.m3u8") $script:Captured.Cand.Url

    Section '自動探索: 別オリジンの iframe（2）'
    Set-Page 'page_iframe.html' "<iframe src='$B/player.html'></iframe>"
    $script:Captured = $null
    $ok = Invoke-Sniff "$A/page_iframe.html"
    Assert 'iframe 内の master.m3u8 を見つける' ($ok -and $script:Captured.Cand.Url -eq "$B/hls/master.m3u8") $script:Captured.Cand.Url
    Assert 'Referer は iframe のページ' ($script:Captured.Cand.Referer -eq "$B/player.html") $script:Captured.Cand.Referer

    Section '自動探索: 広告と本編（3）'
    $script:Captured = $null
    $ok = Invoke-Sniff "$A/page_ads.html"
    Assert '10 分の本編を 15 秒の広告より上にする' ($ok -and $script:Captured.Cand.Url -eq "$A/main.m3u8") $script:Captured.Cand.Url

    Section '自動探索: 動画ファイル'
    $script:Captured = $null
    $ok = Invoke-Sniff "$A/page_file.html"
    Assert '大きい動画ファイルを選ぶ' ($ok -and $script:Captured.Cand.Url -eq "$A/big.mp4") $script:Captured.Cand.Url

    Section '自動探索: DRM（5）'
    $script:Captured = $null
    $ok = Invoke-Sniff "$A/page_drm.html"
    Assert 'DRM を検出してダウンロードしない' ((-not $ok) -and $null -eq $script:Captured)

    Section '自動探索: 開発者ツールの検出があるページ（6）'
    Remove-Item -LiteralPath (Join-Path $Fx 'access.log') -ErrorAction SilentlyContinue
    $script:Captured = $null
    $ok = Invoke-Sniff "$A/page_detect.html"
    $log = if (Test-Path (Join-Path $Fx 'access.log')) { Get-Content -Raw (Join-Path $Fx 'access.log') } else { '' }
    Assert '検出されない（/detected への通信がない）' ($log -notmatch '/detected') (($log -split "`n" | Where-Object { $_ -match 'detected' }) -join ' ')
    Assert '検出されずに master.m3u8 を見つける' ($ok -and $script:Captured.Cand.Url -eq "$A/hls/master.m3u8") $script:Captured.Cand.Url

    Section '自動探索: Referer・User-Agent・cookie が要るサーバーから落とす（4）'
    Set-Item -Path function:Invoke-SniffDownload -Value $origDownload
    $before = @(Get-ChildItem -LiteralPath $OutDir).Count
    $code = & yt-dlp -q --no-warnings -o (Join-Path $Work 'neg.%(ext)s') "$B/protected/master.m3u8" 2>&1
    Assert '情報なしでは 403 になる（テスト用サーバーの確認）' ($LASTEXITCODE -ne 0)
    $ok = Invoke-Sniff "$B/page_protected.html"
    $files = @(Get-ChildItem -LiteralPath $OutDir)
    Assert 'Edge の情報を付けると落とせる' ($ok -and $files.Count -gt $before) (($files | ForEach-Object Name) -join ', ')
    Assert 'ファイル名がページのタイトルになる' (@($files | Where-Object { $_.BaseName -eq 'page_protected テスト' }).Count -eq 1) (($files | ForEach-Object Name) -join ', ')
    $tmpCookies = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Filter 'tmp*.tmp' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-2) -and (Get-Content -Raw $_.FullName -ErrorAction SilentlyContinue) -match 'Netscape' })
    Assert 'cookie の一時ファイルを消している' ($tmpCookies.Count -eq 0)

    Section 'URL を貼ったときの流れ（非対応サイト → 自動探索）'
    $script:Captured = $null
    function Invoke-SniffDownload($Cand, [string]$Title, [string]$UserAgent, $Cookies) {
        $script:Captured = @{ Cand = $Cand }
        return $true
    }
    $ok = Invoke-UrlJob "$A/page_detect.html"
    Assert 'yt-dlp が失敗したら探索に切り替えて見つける' ($ok -and $script:Captured.Cand.Url -eq "$A/hls/master.m3u8") $script:Captured.Cand.Url
} finally {
    try { Stop-Process -Id $server.Id -Force } catch { }
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Browser } | Stop-Process -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host ("合格 {0} 件 / 不合格 {1} 件" -f $script:Pass, $script:Fail) -ForegroundColor $(if ($script:Fail) { 'Red' } else { 'Green' })
Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
# 名前付きパイプの受信スレッドが残るので、明示的に終了する
[Environment]::Exit($(if ($script:Fail) { 1 } else { 0 }))
