<#
  run.ps1 - one-click DataInterview extraction.

  1. Asks what to extract (config.ps1): Questions, Coding, Coding playlists, Roadmap courses, Roadmap outlines.
  2. Opens Chromium with its own profile in %USERPROFILE%\.datainterview-browser.
     The first time, sign in to datainterview.com in that window; it stays signed in afterwards.
  3. Runs extract_datainterview.js in that window for each role x difficulty,
     showing progress here. Every item is saved to disk as it goes, so a stopped run resumes.
  4. Saves extraction_script\data\datainterview_<role>_<difficulty>.json and runs build_markdown.py,
     which writes Questions\<role>_<difficulty>\<topic>\*.md and Questions\<role>_<difficulty>.md.
     Roadmap courses (courses.ps1) are saved lesson by lesson as PDF and/or Markdown under
     <root>\Roadmaps\<roadmap>\<course>\.
     Roadmap outlines (outlines.ps1): each of your roadmaps on /roadmaps (summary, topics, Learn and
     Practice steps) as <root>\Roadmaps\<roadmap>\_roadmap.md and _roadmap.pdf.

  Start it with: pwsh -File run.ps1  (or right-click run.ps1 > Run with PowerShell).
  -UseSaved skips the questions and reuses config.json.
  -CheckOnly opens the browser, checks sign-in and the question count, and stops (extracts nothing).
  -Browser <path to chrome.exe> uses a specific Chromium build.
  -OutDir <folder> output root for this run (overrides the one saved by config.ps1; relative paths are
     taken from the media folder). Questions go to <root>\Questions\..., Coding to <root>\Coding\...
     Default: the folder that holds Questions (and Coding).
  -Refresh re-reads the question lists (to pick up new questions) even for lists already complete.
  -Rebuild writes the Markdown again from the records saved in extraction_script\data, without the site
     (no browser): every saved item of each chosen list goes into a new run folder, and all_runs.md is
     refreshed to point at it.
  -SetLogin saves your datainterview.com email and password (the password encrypted for your Windows
     account) in config.json, so the run can sign in again by itself when the session ends (login.ps1).
     -ClearLogin removes them. Google / GitHub sign-in accounts are not supported.
  -KeepBrowser leaves the browser open at the end. Otherwise a browser this run opened is closed when you press
     Enter to close (after a finish, a stop or an error); a browser that was already open is left alone.

  Output is incremental: each question's .md is written as soon as it is fetched, and the
  index <OutDir>\<role>_<difficulty>.md is refreshed every 10 questions and at the end.
  Resuming: every finished question is saved at once under extraction_script\data\<role>_<difficulty>\.
  Press Enter during a run to stop after the current question; Ctrl+C or closing the windows
  also loses nothing but the question in progress. Run again to continue where it stopped.
#>
#Requires -Version 7.0
[CmdletBinding()]
param(
    [switch]$UseSaved,
    [switch]$CheckOnly,
    [string]$Browser,
    [string]$OutDir,
    [switch]$Refresh,
    [switch]$Rebuild,
    [switch]$SetLogin,
    [switch]$ClearLogin,
    [switch]$KeepBrowser,
    [int]$Port = 9227
)

$ErrorActionPreference = 'Stop'
trap {
    Write-Host ""
    Write-Host "ERROR: $_" -ForegroundColor Red
    Read-Host 'Press Enter to close' | Out-Null
    try { Close-OwnBrowser } catch {}
    exit 1
}
$Here        = $PSScriptRoot
$Extractor   = Join-Path $Here 'extract_datainterview.js'
$Converter   = Join-Path $Here 'build_markdown.py'
$DataDir     = Join-Path $Here 'data'
$ProfileDir  = Join-Path $env:USERPROFILE '.datainterview-browser'   # kept off K: on purpose
$OutRoot     = Split-Path $Here -Parent       # default output root: the folder holding extraction_script, Questions and Coding
$Site        = 'https://www.datainterview.com'
. (Join-Path $Here 'common.ps1')                # Resolve-OutDir, Get-ConfigOutRoot, Find-Python, run-folder names

function Write-Step($msg) { Write-Host ""; Write-Host "== $msg" -ForegroundColor Cyan }
function Wait-Enter($msg) { Write-Host ""; Read-Host $msg | Out-Null }

. (Join-Path $Here 'login.ps1')                 # saved sign-in: -SetLogin / -ClearLogin, Invoke-AutoLogin
if ($SetLogin -or $ClearLogin) {
    if ($ClearLogin) { Clear-SavedLogin } else { Set-SavedLogin }
    exit 0
}

# ======================================================================== config
if ($CheckOnly) {
    $cfg = [pscustomobject]@{ Sections = @('questions'); Roles = @('data_engineer'); Difficulties = @('medium') }
} elseif ($UseSaved -and (Test-Path (Join-Path $Here 'config.json'))) {
    $cfg = Get-Content (Join-Path $Here 'config.json') -Raw | ConvertFrom-Json
} else {
    $cfg = & (Join-Path $Here 'config.ps1') | Select-Object -Last 1
}
# ---- output root: -OutDir, else config.json (OutRoot; older configs had OutDir = ...\Questions), else default
$cfgOutRoot = Get-ConfigOutRoot $cfg
if ($OutDir)         { $OutRoot = Resolve-OutDir $OutDir }
elseif ($cfgOutRoot) { $OutRoot = $cfgOutRoot }
if (Test-Path $OutRoot -PathType Leaf) { throw "Output folder is a file: $OutRoot" }
New-Item -ItemType Directory -Force $OutRoot | Out-Null
Write-Host "Output root: $OutRoot"

# ---- coding languages ('' = each problem's site default)
$CodeLang = if ($null -ne $cfg.CodeLang) { [string]$cfg.CodeLang } else { 'python' }
$DbLang   = if ($null -ne $cfg.DbLang)   { [string]$cfg.DbLang }   else { 'pandas' }

$sections = @($cfg.Sections | Where-Object { $_ }); if (-not $sections) { $sections = @('questions') }
$jobs = @(foreach ($sec in @($sections | Where-Object { $_ -notin 'playlists', 'courses', 'outlines' })) { foreach ($r in @($cfg.Roles)) { foreach ($d in @($cfg.Difficulties)) {
    [pscustomobject]@{ Section = $sec; Role = $r; Difficulty = $d; Playlist = '' } } } })
if ($sections -contains 'playlists') {
    foreach ($p in @($cfg.Playlists | Where-Object { $_ } | ForEach-Object { Get-PlaylistSlug $_ } | Select-Object -Unique)) {
        $jobs += [pscustomobject]@{ Section = 'coding'; Role = ''; Difficulty = ''; Playlist = $p }
    }
}
# Roadmap courses: lesson-by-lesson PDF / Markdown (courses.ps1)
$CourseFormat = if ($cfg.CourseFormat) { [string]$cfg.CourseFormat } else { 'both' }
. (Join-Path $Here 'courses.ps1')
if ($sections -contains 'courses') { $jobs += @(Get-CourseJobs $cfg) }
# Roadmap outlines: the /roadmaps page of each of your roadmaps (outlines.ps1); after the courses, so it links to their lessons
. (Join-Path $Here 'outlines.ps1')
if ($sections -contains 'outlines') { $jobs += [pscustomobject]@{ Section = 'outlines'; Role = ''; Difficulty = ''; Playlist = '' } }
if (-not $jobs) { throw 'Nothing selected.' }

# /questions filters roles by slug (data_engineer), /coding by display name (Data Engineer)
function Get-RoleLabel([string]$Slug) {
    ($Slug -split '_' | ForEach-Object { if ($_ -in 'ai', 'ml', 'bi') { $_.ToUpper() } else { $_.Substring(0, 1).ToUpper() + $_.Substring(1) } }) -join ' '
}
function Get-ListQuery($Job) {
    if ($Job.Playlist) { return 'difficulty=easy' }          # any coding list will do for the access check
    $role = if ($Job.Section -eq 'coding') { [Uri]::EscapeDataString((Get-RoleLabel $Job.Role)) } else { $Job.Role }
    $q = "roles=$role"
    if ($Job.Difficulty -ne 'all') { $q += "&difficulty=$($Job.Difficulty)" }
    $q
}
# Address of a job's list page; a list's name (folder / store), e.g. data_engineer_medium or playlist_data_engineering
function Get-ListUrl($Job) {
    if ($Job.Playlist) { return "$Site/coding/playlist/$($Job.Playlist)" }
    "$Site/$($Job.Section)?$(Get-ListQuery $Job)"
}
function Get-ListName($Job) {
    if ($Job.Playlist) { return 'playlist_' + (($Job.Playlist.ToLower() -replace '[^a-z0-9]+', '_').Trim('_')) }
    "$($Job.Role)_$($Job.Difficulty)"
}
function Get-SectionBase([string]$Section) { Join-Path $OutRoot $(if ($Section -eq 'coding') { 'Coding' } else { 'Questions' }) }
# Layout: <root>\Questions|Coding\<options>\<run>\...   (<run> = yyyy-MM-dd_HHmmss)
#   <options>  the list's chosen options joined, e.g. data_engineer_medium, ai_engineer_medium_python_pyspark,
#              playlist_meta_sql_python_postgres (Coding folders include both languages)
#   <run>      only the items captured in that run, with its own index <options>\<run>.md; runs of the same
#              options therefore hold mutually exclusive partial extracts side by side
$RunStamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
function Get-LangTag {
    $c = if ($CodeLang) { $CodeLang } else { 'sitedefault' }
    $d = if ($DbLang) { $DbLang } else { 'sitedefault' }
    "${c}_$d"
}
function Get-OptionName($Job) {
    $n = Get-ListName $Job
    if ($Job.Section -eq 'coding') { $n += '_' + (Get-LangTag) }
    $n
}

# ======================================================================== python
$Python = Find-Python
if (-not $Python) { throw 'Python was not found. Install it from https://www.python.org/ and run again.' }

# ======================================================================== browser
function Find-Browser {
    if ($Browser) {
        if (Test-Path $Browser) { return $Browser }
        throw "Browser not found: $Browser"
    }
    $candidates = @(
        "$env:LOCALAPPDATA\Chromium\Application\chrome.exe",          # winget install Hibbiki.Chromium
        "$env:ProgramFiles\Chromium\Application\chrome.exe",
        "${env:ProgramFiles(x86)}\Chromium\Application\chrome.exe"
    )
    foreach ($p in $candidates) { if ($p -and (Test-Path $p)) { return $p } }
    throw 'Chromium was not found. Install it with:  winget install --id Hibbiki.Chromium --scope user   (or pass -Browser <path>)'
}

function Test-DebugPort {
    try { Invoke-RestMethod "http://127.0.0.1:$Port/json/version" -TimeoutSec 2 | Out-Null; return $true } catch { return $false }
}

# Closes the browser if this run opened it (not with -KeepBrowser): asks it to close through DevTools, so it saves
# its profile (sign-in) normally; only if it is still open after 10 seconds are its processes ended.
$script:OpenedBrowser = $false
function Close-OwnBrowser {
    if (-not $script:OpenedBrowser -or $KeepBrowser) { return }
    $script:OpenedBrowser = $false
    try {
        $v = Invoke-RestMethod "http://127.0.0.1:$Port/json/version" -TimeoutSec 2
        $bws = New-Object System.Net.WebSockets.ClientWebSocket
        $null = $bws.ConnectAsync([Uri]$v.webSocketDebuggerUrl, [Threading.CancellationToken]::None).Wait(5000)
        $msg = [Text.Encoding]::UTF8.GetBytes('{"id":1,"method":"Browser.close"}')
        $seg = New-Object System.ArraySegment[byte] -ArgumentList (, $msg)
        $null = $bws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [Threading.CancellationToken]::None).Wait(5000)
    } catch {}
    $t0 = Get-Date
    while ((Test-DebugPort) -and ((Get-Date) - $t0).TotalSeconds -lt 10) { Start-Sleep -Milliseconds 500 }
    if (Test-DebugPort) {
        Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -match "--remote-debugging-port=$Port(\s|$)" } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    }
    Write-Host 'Browser closed.' -ForegroundColor DarkGray
}

if (-not $Rebuild) {
Write-Step 'Opening the browser'
if (-not (Test-DebugPort)) {
    $exe = Find-Browser
    New-Item -ItemType Directory -Force $ProfileDir | Out-Null
    Start-Process -FilePath $exe -ArgumentList @(
        "--remote-debugging-port=$Port",
        "--user-data-dir=`"$ProfileDir`"",
        '--no-first-run', '--no-default-browser-check',
        # keep full speed while the window is in the background, minimised or covered: otherwise Chrome
        # lets the page's timers run only once a minute after a few minutes, and each item takes 60 s
        '--disable-background-timer-throttling', '--disable-renderer-backgrounding',
        '--disable-backgrounding-occluded-windows', '--disable-features=IntensiveWakeUpThrottling,CalculateNativeWinOcclusion',
        "$Site/questions"
    ) | Out-Null
    $script:OpenedBrowser = $true
    $t0 = Get-Date
    while (-not (Test-DebugPort)) {
        if (((Get-Date) - $t0).TotalSeconds -gt 30) { throw "The browser did not open its debugging port ($Port)." }
        Start-Sleep -Milliseconds 500
    }
} else {
    Write-Host 'Using the browser that is already open. If items take about a minute each, close that browser and run again:' -ForegroundColor DarkGray
    Write-Host 'the run then reopens it with background slow-down turned off.' -ForegroundColor DarkGray
}
Write-Host "Browser ready (profile: $ProfileDir)"
}

# ======================================================================== minimal DevTools client
$script:ws = $null
$script:msgId = 0

function Connect-Page {
    $targets = Invoke-RestMethod "http://127.0.0.1:$Port/json/list"
    $page = $targets | Where-Object { $_.type -eq 'page' -and $_.url -like '*datainterview.com*' } | Select-Object -First 1
    if (-not $page) { $page = $targets | Where-Object { $_.type -eq 'page' } | Select-Object -First 1 }
    if (-not $page) { $page = Invoke-RestMethod -Method Put "http://127.0.0.1:$Port/json/new?$Site/questions" }
    if ($script:ws) { try { $script:ws.Dispose() } catch {} }
    $script:ws = New-Object System.Net.WebSockets.ClientWebSocket
    $script:ws.Options.KeepAliveInterval = [TimeSpan]::FromSeconds(20)
    $null = $script:ws.ConnectAsync([Uri]$page.webSocketDebuggerUrl, [Threading.CancellationToken]::None).Wait(15000)
    if ($script:ws.State -ne [System.Net.WebSockets.WebSocketState]::Open) { throw 'Could not connect to the browser page.' }
    try { Invoke-Cdp 'Emulation.setFocusEmulationEnabled' @{ enabled = $true } | Out-Null } catch {}   # page acts as focused
}

# Gives up after $TimeoutSec: a connection dropped while the PC slept never answers, and waiting for it hung
# a run overnight. The longest normal calls (a big lesson's PDF, scrolling a long lesson) take well under this.
function Receive-Message([int]$TimeoutSec = 300) {
    $buffer = New-Object byte[] 1048576
    $ms = New-Object System.IO.MemoryStream
    $cts = New-Object Threading.CancellationTokenSource ([TimeSpan]::FromSeconds($TimeoutSec))
    do {
        $seg = New-Object System.ArraySegment[byte] -ArgumentList (, $buffer)
        try { $res = $script:ws.ReceiveAsync($seg, $cts.Token).GetAwaiter().GetResult() }
        catch [OperationCanceledException] { throw "The browser did not answer for $TimeoutSec s." }
        if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { throw 'Browser connection closed.' }
        $ms.Write($buffer, 0, $res.Count)
    } while (-not $res.EndOfMessage)
    [Text.Encoding]::UTF8.GetString($ms.ToArray())
}

# Sends one DevTools command and returns its result. If the connection is lost (e.g. the PC slept) or the
# browser stops answering, connects to the page again and sends the command once more.
function Invoke-Cdp([string]$Method, [hashtable]$Params = @{}) {
    for ($try = 1; ; $try++) {
        $script:msgId++
        $id = $script:msgId
        $json = @{ id = $id; method = $Method; params = $Params } | ConvertTo-Json -Depth 10 -Compress
        $bytes = [Text.Encoding]::UTF8.GetBytes($json)
        $seg = New-Object System.ArraySegment[byte] -ArgumentList (, $bytes)
        $msg = $null
        try {
            if ($script:ws.State -ne [System.Net.WebSockets.WebSocketState]::Open) { throw 'Browser connection closed.' }
            $script:ws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [Threading.CancellationToken]::None).GetAwaiter().GetResult()
            do { $msg = Receive-Message | ConvertFrom-Json } while ($msg.id -ne $id)
        } catch {
            if ($try -ge 2) { throw }
            Write-Host "  Lost the connection to the browser ($($_.Exception.Message)); reconnecting..." -ForegroundColor DarkYellow
            Start-Sleep -Seconds 3
            Connect-Page
            continue
        }
        if ($msg.error) { throw "DevTools error: $($msg.error.message)" }   # the browser answered with an error
        return $msg.result
    }
}

# Evaluate JS in the page; returns the value (strings / numbers / booleans / JSON-able objects).
function Invoke-Js([string]$Expression, [switch]$Await) {
    $r = Invoke-Cdp 'Runtime.evaluate' @{ expression = $Expression; returnByValue = $true; awaitPromise = [bool]$Await }
    if ($r.exceptionDetails) {
        $d = $r.exceptionDetails
        $text = if ($d.exception -and $d.exception.description) { $d.exception.description } else { $d.text }
        throw "Page script error: $text"
    }
    $r.result.value
}

function Open-Url([string]$Url) {
    Invoke-Cdp 'Page.navigate' @{ url = $Url } | Out-Null
    $t0 = Get-Date
    while ($true) {
        Start-Sleep -Milliseconds 700
        try {
            $ok = Invoke-Js "document.readyState === 'complete' && !!(window.next && window.next.router)"
            if ($ok) { Start-Sleep -Seconds 2; return }
        } catch {}
        if (((Get-Date) - $t0).TotalSeconds -gt 45) { throw "Page did not load: $Url" }
    }
}

if (-not $Rebuild) {
    Connect-Page
    # Keep the PC from going to sleep on its own while this window runs (closing the lid or choosing Sleep still
    # works); Windows drops the request when the script ends. A run that is interrupted anyway reconnects.
    try {
        Add-Type -Namespace DI -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
        $null = [DI.Power]::SetThreadExecutionState([uint32]'0x80000001')     # ES_CONTINUOUS | ES_SYSTEM_REQUIRED
    } catch {}
}
$extractorSource = Get-Content $Extractor -Raw -Encoding UTF8

# ======================================================================== sign-in / access
function Show-Browser { try { Invoke-Cdp 'Page.bringToFront' | Out-Null } catch {} }

# Opens the first question of a list and checks that the full question renders.
# Returns 'ok', 'signed-out' or 'no-access'.
function Test-Access([string]$Section, [string]$ListQuery) {
    Open-Url "$Site/$Section`?$ListQuery&page=1&limit=20"
    $href = $null
    for ($i = 0; $i -lt 20 -and -not $href; $i++) {
        $href = Invoke-Js "(() => { for (const r of document.querySelectorAll('tbody tr')) { if (/Question of the day/i.test(r.innerText)) continue; const a = r.querySelector('a[href*=""/$Section/""]'); if (a) return a.getAttribute('href'); } return ''; })()"
        if (-not $href) { Start-Sleep -Milliseconds 700 }
    }
    if (-not $href) { throw "The list for '$ListQuery' shows no questions." }
    Open-Url "$Site$href"
    for ($i = 0; $i -lt 15; $i++) {
        $stmtSel = if ($Section -eq 'coding') { '.text-fg.leading-relaxed' } else { '.markdown-prose' }
        $ok = Invoke-Js "(() => { const p = document.querySelector('[role=tabpanel][data-state=active]'); const st = p && p.querySelector('$stmtSel'); return !!(st && st.textContent.trim().length > 0 && !/part of Premium/i.test(p.innerText)); })()"
        if ($ok) { return 'ok' }
        Start-Sleep -Seconds 1
    }
    if (Invoke-Js $SignedOutJs) { return 'signed-out' }
    return 'no-access'
}

# Sends the browser to the login page and signs in with the saved login (run.ps1 -SetLogin), or else
# waits until the user has signed in there.
function Invoke-Login {
    $loginUrl = "$Site/login?redirect=" + [Uri]::EscapeDataString('/questions')
    Invoke-Cdp 'Page.navigate' @{ url = $loginUrl } | Out-Null
    if (Invoke-AutoLogin) { Write-Host 'Signed in (saved login).' -ForegroundColor Green; return }
    Show-Browser
    Write-Host ''
    Write-Host 'Sign in to datainterview.com in the Chromium window (opened on the login page).' -ForegroundColor Yellow
    Write-Host 'This continues by itself once you are signed in. Press Enter to re-check now, Ctrl+C to quit.' -ForegroundColor DarkGray
    $t0 = Get-Date
    $canRead = $true; try { $null = [Console]::KeyAvailable } catch { $canRead = $false }
    while ($true) {
        Start-Sleep -Seconds 2
        $done = $false
        try { $done = Invoke-Js $SignedInJs } catch { try { Connect-Page } catch {} }
        if ($done) { Start-Sleep -Seconds 2; if (-not (Invoke-Js $SignedOutJs)) { break } }
        if ($canRead -and [Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'Enter') { break }
        }
        if (((Get-Date) - $t0).TotalMinutes -gt 20) { throw 'Timed out waiting for sign-in (20 min).' }
    }
    Write-Host 'Signed in.' -ForegroundColor Green
}

# Makes sure the browser can see full questions; logs in when needed.
function Confirm-Access([string]$Section, [string]$ListQuery) {
    Write-Step 'Checking sign-in and access'
    for ($round = 1; ; $round++) {
        $a = Test-Access $Section $ListQuery
        if ($a -eq 'ok') { Write-Host 'Signed in, full questions visible.' -ForegroundColor Green; return }
        if ($a -eq 'signed-out') { Invoke-Login; continue }
        # signed in, but the content is still locked
        Write-Host 'Signed in, but full questions are still locked - this account may not have Premium access.' -ForegroundColor Yellow
        if ($round -ge 3) { throw 'No access to full questions with this account.' }
        Show-Browser
        Wait-Enter 'Sign in with an account that has access (or check the browser), then press Enter to re-check'
    }
}

# access check on a list page; for a courses / outlines-only run, any Questions list will do
$firstJob = $jobs | Where-Object { $_.Section -notin 'courses', 'outlines' } | Select-Object -First 1
if (-not $firstJob) { $firstJob = [pscustomobject]@{ Section = 'questions'; Role = 'data_engineer'; Difficulty = 'medium'; Playlist = '' } }
$firstQuery = Get-ListQuery $firstJob
if (-not $Rebuild) { Confirm-Access $firstJob.Section $firstQuery }

if ($CheckOnly -and -not $Rebuild) {
    Open-Url "$Site/$($firstJob.Section)`?$firstQuery"
    Start-Sleep -Seconds 3
    $count = Invoke-Js "(document.body.innerText.match(/(\d+) results/) || [])[1] || '?'"
    Write-Host ("Connected. {0} {1}/{2} list shows {3} items. Output root: {4}" -f $firstJob.Section, $firstJob.Role, $firstJob.Difficulty, $count, $OutRoot) -ForegroundColor Green
    Close-OwnBrowser
    exit 0
}

# ======================================================================== resumable storage
# Every finished question is written at once to extraction_script\data\<name>\q_<slug>.json
# (err_<slug>.json while it keeps failing), so stopping at any point loses nothing.
$Utf8 = New-Object Text.UTF8Encoding($false)

function Get-StoreDir([string]$Name) { Join-Path $DataDir $Name }

# Returns @{ Rec = record; Path = file written (null when a good copy was kept instead) }.
# A list's record folder name: coding records are kept per language pair, so another language is a
# separate extract.
function Get-StoreKey($Job) {
    $n = Get-ListName $Job
    if ($Job.Section -eq 'coding') { "coding_${n}_$(Get-LangTag)" } else { $n }
}
# The record folder for a list. Coding records saved before stores were split by language are adopted
# (moved into the language-tagged folder) when they were saved with the languages now chosen.
function Resolve-Store([string]$Section, [string]$Name, [string]$StoreKey) {
    $store = Get-StoreDir $StoreKey
    if ($Section -eq 'coding' -and -not (Test-Path $store)) {
        $oldStore = Get-StoreDir "coding_$Name"
        $oldMeta = Join-Path $oldStore '_meta.json'
        if ((Test-Path $oldMeta) -and -not (Get-ChildItem $DataDir -Directory -Filter "coding_${Name}_*" -ErrorAction SilentlyContinue)) {
            $ol = (Get-Content $oldMeta -Raw -Encoding UTF8 | ConvertFrom-Json).lang
            if ($ol -and "$($ol.code)" -eq "$CodeLang" -and "$($ol.db)" -eq "$DbLang") {
                Move-Item -LiteralPath $oldStore -Destination $store
                Write-Host "  Using the $((Get-ChildItem $store -Filter 'q_*.json').Count) records already saved with these languages."
            }
        }
    }
    $store
}

function Save-Record([string]$Dir, [string]$Json) {
    $rec = $Json | ConvertFrom-Json
    $slug = $rec.slug
    if (-not $slug) { return $null }
    if ($rec.error) {
        if (Test-Path (Join-Path $Dir "q_$slug.json")) { return [pscustomobject]@{ Rec = $rec; Path = $null } }   # keep the good copy
        $path = Join-Path $Dir "err_$slug.json"
    } else {
        $path = Join-Path $Dir "q_$slug.json"
        Remove-Item (Join-Path $Dir "err_$slug.json") -ErrorAction SilentlyContinue
    }
    [IO.File]::WriteAllText($path, $Json, $Utf8)
    [pscustomobject]@{ Rec = $rec; Path = $path }
}

# Writes the Markdown for one saved question, and refreshes the list's index.
function Write-QuestionMarkdown([string]$RecordPath) {
    & $Python -I $Converter --one $RecordPath --folder $RunStamp --out $script:ListOut | Out-Null
}
function Update-Index([string]$StoreKey, [string]$Dir) {
    # the combined JSON for an index refresh goes to %TEMP%, so refreshing after every item stays quick on slow drives
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "datainterview_index_$StoreKey.json"
    & $Python -I $Converter (Write-Combined $StoreKey $Dir $tmp $script:RunSlugs) --index-only --out $script:ListOut --folder $RunStamp --run-note | Out-Null
}

# Combined index <options>\all_runs.md over everything saved for this list, linking into each run folder
# (and into older-layout folders <section>\<run>\<list>\ from before options folders existed).
function Update-AllRuns([string]$Section, [string]$StoreKey, [string]$Dir, [string]$ListName) {
    if (-not (Get-ChildItem $Dir -Filter '*_*.json' -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(q|err)_' })) { return }
    $search = @()
    foreach ($r in Get-ChildItem (Get-SectionBase $Section) -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{4}-\d\d-\d\d_\d{4}(\d\d)?$' }) {
        $old = Join-Path $r.FullName $ListName
        if (Test-Path $old) { $search += @('--search', $old) }
    }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "datainterview_all_$StoreKey.json"
    $idx = & $Python -I $Converter (Write-Combined $StoreKey $Dir $tmp) --all-runs --out $script:ListOut @search
    if ($LASTEXITCODE -eq 0 -and $idx) { Write-Host "  Combined index: $idx" }
}

# True when all_runs.md needs no refresh: it is newer than every saved record and run index of the list, and
# every run folder it links to still exists. Rebuilding it reads every record, which is slow on cloud drives.
function Test-AllRunsCurrent([string]$Dir) {
    $all = Get-Item -LiteralPath (Join-Path $script:ListOut 'all_runs.md') -ErrorAction SilentlyContinue
    if (-not $all) { return $false }
    $newest = @(Get-ChildItem -LiteralPath $Dir -File -Filter '*.json' -ErrorAction SilentlyContinue) + @(Get-RunIndexes $script:ListOut) |
        Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
    if ($newest -and $newest.LastWriteTimeUtc -gt $all.LastWriteTimeUtc) { return $false }
    $runs = [regex]::Matches([IO.File]::ReadAllText($all.FullName, $Utf8), '· run (\S+) ·') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    foreach ($r in $runs) { if (-not (Test-Path -LiteralPath (Join-Path $script:ListOut $r) -PathType Container)) { return $false } }
    $true
}

# Run folders: $RunNameRe and Get-RunBase (common.ps1).
function Get-RunIndexes([string]$ListOut) {
    @(Get-ChildItem -LiteralPath $ListOut -Filter '*.md' -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -match $RunNameRe })
}
function Test-CompleteIndex($File) { (Get-Content -LiteralPath $File.FullName -TotalCount 1 -Encoding UTF8 -ErrorAction SilentlyContinue) -match ' · complete ' }

# True when the newest run folder of a finished list is not a complete copy (none was made yet, or a later run,
# e.g. with -Refresh, captured items the last complete copy lacks). Lists finished in a single run get one too,
# so every finished list has a <run>_complete folder: renaming the run's own folder instead is not safe on
# cloud-mounted drives right after writing it.
function Test-NeedsComplete([string]$ListOut) {
    $idx = Get-RunIndexes $ListOut
    if ($idx.Count -lt 1) { return $false }
    $newest = $idx | Sort-Object { Get-RunBase $_.BaseName }, { $_.BaseName -like '*_complete' } -Descending | Select-Object -First 1
    -not (Test-CompleteIndex $newest)
}

# Renames a run folder and its index, and points the index's links at the new folder name.
function Rename-RunFolder([string]$ListOut, [string]$From, [string]$To) {
    $src = Join-Path $ListOut $From
    if (-not (Test-Path -LiteralPath $src -PathType Container) -or (Test-Path -LiteralPath (Join-Path $ListOut $To))) { return $false }
    Rename-Item -LiteralPath $src -NewName $To
    $idx = Join-Path $ListOut "$From.md"
    if (Test-Path -LiteralPath $idx) {
        $text = [IO.File]::ReadAllText($idx, $Utf8).Replace("]($From/", "]($To/")
        $new = Join-Path $ListOut "$To.md"
        Remove-Item -LiteralPath $new -ErrorAction SilentlyContinue
        [IO.File]::WriteAllText($new, $text, $Utf8)
        if ((Get-Item -LiteralPath $new).Length -gt 0) { Remove-Item -LiteralPath $idx }
    }
    $true
}

# Gives the newest complete copy of the list the _complete suffix and takes it off any older one, so exactly
# one folder per list has it. Returns $true when something was renamed (all_runs.md then needs refreshing).
function Update-CompleteSuffix([string]$ListOut) {
    $complete = @(Get-RunIndexes $ListOut | Where-Object { (Test-CompleteIndex $_) -and (Test-Path -LiteralPath (Join-Path $ListOut $_.BaseName) -PathType Container) })
    if (-not $complete) { return $false }
    $latest = $complete | Sort-Object { Get-RunBase $_.BaseName } -Descending | Select-Object -First 1
    $changed = $false
    foreach ($f in $complete) {
        if ($f.FullName -ne $latest.FullName -and $f.BaseName -like '*_complete') {
            if (Rename-RunFolder $ListOut $f.BaseName (Get-RunBase $f.BaseName)) { $changed = $true }
        }
    }
    if ($latest.BaseName -notlike '*_complete') {
        $to = "$($latest.BaseName)_complete"
        if (Rename-RunFolder $ListOut $latest.BaseName $to) {
            Write-Host "  Newest complete copy: $ListOut\$to" -ForegroundColor Green
            $changed = $true
        }
    }
    $changed
}
# A complete list whose items came from several runs: writes every item into a new folder <run>_complete beside
# this run's own folder (index marked "complete"), keeping the boxes ticked so far, and points all_runs.md at it.
# It is written under its final name: renaming a folder just after writing hundreds of files into it splits it
# on cloud-mounted drives (rclone keeps uploading files still queued to the old name).
function Write-CompleteFolder([string]$Section, [string]$StoreKey, [string]$Dir, [string]$ListName) {
    $json = Join-Path ([IO.Path]::GetTempPath()) "datainterview_complete_$StoreKey.json"
    $ticks = @(); $all = Join-Path $script:ListOut 'all_runs.md'
    if (Test-Path $all) { $ticks = @('--ticks-from', $all) }
    & $Python -I $Converter (Write-Combined $StoreKey $Dir $json) --out $script:ListOut --folder "$($RunStamp)_complete" --complete-note @ticks | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Host '  build_markdown.py failed writing the complete folder.' -ForegroundColor Red; return }
    Write-Host "  The list is complete: all of it is now in one folder." -ForegroundColor Green
    $null = Update-CompleteSuffix $script:ListOut          # an older complete copy gets its plain name back
    Update-AllRuns $Section $StoreKey $Dir $ListName
}

# One-time split of an older single-file result (datainterview_<name>.json) into per-question files.
function Import-OldResult([string]$Name, [string]$Dir) {
    $old = Join-Path $DataDir "datainterview_$Name.json"
    if ((Get-ChildItem $Dir -Filter '*.json' -ErrorAction SilentlyContinue) -or -not (Test-Path $old)) { return }
    $data = Get-Content $old -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($q in $data.questions) { Save-Record $Dir ($q | ConvertTo-Json -Depth 20 -Compress) | Out-Null }
    $meta = [ordered]@{ role = $data.role; difficulty = $data.difficulty; name = $Name; filters = $data.filters; total = $data.total; slugs = @($data.questions.slug) }
    [IO.File]::WriteAllText((Join-Path $Dir '_meta.json'), ($meta | ConvertTo-Json -Depth 5), $Utf8)
    Write-Host "  Imported $(@($data.questions).Count) questions from $old"
}

function Get-DoneSlugs([string]$Dir) {
    @(Get-ChildItem $Dir -Filter 'q_*.json' -ErrorAction SilentlyContinue | ForEach-Object { $_.BaseName.Substring(2) })
}

# Joins the per-question files into datainterview_<name>.json (the converter's input). No re-parsing.
function Write-Combined([string]$Name, [string]$Dir, [string]$OutFile = '', $Only = $null) {
    $metaPath = Join-Path $Dir '_meta.json'
    $meta = if (Test-Path $metaPath) { Get-Content $metaPath -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
    $files = @(Get-ChildItem $Dir -Filter 'q_*.json')
    $done = @{}; foreach ($f in $files) { $done[$f.BaseName.Substring(2)] = $true }
    $files += @(Get-ChildItem $Dir -Filter 'err_*.json' | Where-Object { -not $done[$_.BaseName.Substring(4)] })
    if ($meta -and $meta.slugs) {                                   # only questions still in the list
        $inList = @{}; foreach ($x in $meta.slugs) { $inList[$x] = $true }
        $files = @($files | Where-Object { $inList[($_.BaseName -replace '^(q|err)_', '')] })
    }
    if ($null -ne $Only) {                                          # just these items (one run's captures)
        $want = @{}; foreach ($x in $Only) { $want[[string]$x] = $true }
        $files = @($files | Where-Object { $want[($_.BaseName -replace '^(q|err)_', '')] })
    }
    $head = [ordered]@{
        source = 'datainterview.com'; section = $meta.section; playlist = $meta.playlist; role = $meta.role; difficulty = $meta.difficulty
        name = $(if ($meta -and $meta.name) { $meta.name } else { $Name -replace '^coding_', '' })
        filters = $meta.filters; capturedAt = (Get-Date).ToUniversalTime().ToString('o')
        total = if ($meta) { $meta.total } else { $files.Count }
        order = if ($meta -and $meta.slugs) { @($meta.slugs) } else { @() }      # display order -> file positions
    } | ConvertTo-Json -Depth 5 -Compress
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append($head.Substring(0, $head.Length - 1)).Append(',"questions":[')
    for ($i = 0; $i -lt $files.Count; $i++) {
        if ($i) { [void]$sb.Append(',') }
        [void]$sb.Append([IO.File]::ReadAllText($files[$i].FullName, $Utf8))
    }
    [void]$sb.Append(']}')
    $out = if ($OutFile) { $OutFile } else { Join-Path $DataDir "datainterview_$Name.json" }
    [IO.File]::WriteAllText($out, $sb.ToString(), $Utf8)
    $out
}

# Enter in this window = stop after the current question (only when there is a real console).
$script:canReadKeys = Test-Interactive
function Test-EnterPressed {
    if (-not $script:canReadKeys) { return $false }
    while ([Console]::KeyAvailable) { if ([Console]::ReadKey($true).Key -eq 'Enter') { return $true } }
    return $false
}

# ======================================================================== -Rebuild: Markdown from saved records
if ($Rebuild) {
    Write-Step "Rebuilding Markdown from saved records (the site is not used)"
    $results = @()
    foreach ($job in $jobs) {
        if ($job.Section -eq 'outlines') {
            if (-not (Test-Path $OutlineRecord)) {
                Write-Host "  Roadmap outlines - nothing saved yet ($OutlineRecord)" -ForegroundColor DarkYellow
                $results += [pscustomobject]@{ List = 'Roadmaps (outlines)'; Saved = 0; Failed = 0; Status = 'nothing saved' }
                continue
            }
            Write-Host '  Roadmap outlines (Markdown; the PDFs are left as they are)'
            foreach ($row in @(Write-RoadmapOutlines (Get-Content $OutlineRecord -Raw -Encoding UTF8 | ConvertFrom-Json) -NoPdf)) {
                $results += [pscustomobject]@{ List = $row.List; Saved = $row.Saved; Failed = 0; Status = 'rebuilt' }
            }
            continue
        }
        if ($job.Section -eq 'courses') {
            $label = Get-CourseLabel $job
            $cstore = Get-StoreDir (Get-CourseStoreKey $job)
            $n = @(Get-ChildItem $cstore -Filter 'q_*.json' -ErrorAction SilentlyContinue).Count
            if (-not $n) {
                Write-Host "  $label - no saved lesson records (PDF-only exports keep none)" -ForegroundColor DarkYellow
                $results += [pscustomobject]@{ List = $label; Saved = 0; Failed = 0; Status = 'nothing saved' }
                continue
            }
            Write-Host "  $label - $n lesson(s) -> $(Get-CourseOut $job)"
            Update-CourseMarkdown $job $cstore -AllLessons
            $results += [pscustomobject]@{ List = $label; Saved = $n; Failed = 0; Status = 'rebuilt' }
            continue
        }
        $section = $job.Section
        $name = Get-ListName $job
        $optName = Get-OptionName $job
        $storeKey = Get-StoreKey $job
        $store = Resolve-Store $section $name $storeKey
        $script:ListOut = Join-Path (Get-SectionBase $section) $optName
        $label = "$(if ($section -eq 'coding') { 'Coding' } else { 'Questions' })/$optName"
        $saved = @(Get-ChildItem $store -Filter 'q_*.json' -ErrorAction SilentlyContinue).Count
        $failed = @(Get-ChildItem $store -Filter 'err_*.json' -ErrorAction SilentlyContinue).Count
        if (-not ($saved + $failed)) {
            Write-Host "  $label - no saved records in $store" -ForegroundColor DarkYellow
            $results += [pscustomobject]@{ List = $label; Saved = 0; Failed = 0; Status = 'nothing saved' }
            continue
        }
        Write-Host "  $label - $saved saved, $failed failed -> $script:ListOut\$RunStamp"
        $runJson = Join-Path ([IO.Path]::GetTempPath()) "datainterview_rebuild_$storeKey.json"
        & $Python -I $Converter (Write-Combined $storeKey $store $runJson) --out $script:ListOut --folder $RunStamp --rebuild-note | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "build_markdown.py failed for $label." }
        Update-AllRuns $section $storeKey $store $name
        $results += [pscustomobject]@{ List = $label; Saved = $saved; Failed = $failed; Status = 'rebuilt' }
    }
    Write-Step 'Summary'
    $results | Format-Table -AutoSize | Out-String | Write-Host
    Write-Host "Rebuilt Markdown is in the $RunStamp folders inside each list's folder (course lessons: in their course folders)."

    Wait-Enter 'Press Enter to close'
    exit 0
}

# ======================================================================== extract each list
New-Item -ItemType Directory -Force $DataDir | Out-Null
$results = @()
$stopAll = $false
if ($script:canReadKeys) { Write-Host ''; Write-Host 'Tip: press Enter at any time to stop after the current question (run again to resume).' -ForegroundColor DarkGray }

foreach ($job in $jobs) {
    if ($stopAll) { break }
    if ($job.Section -eq 'courses') { $results += Export-Course $job; continue }
    if ($job.Section -eq 'outlines') { $results += @(Export-RoadmapOutlines); continue }
    $section = $job.Section
    $name = Get-ListName $job                                         # e.g. data_engineer_medium, playlist_data_engineering
    $optName = Get-OptionName $job                                    # folder named after the chosen options
    $storeKey = Get-StoreKey $job
    $query = Get-ListQuery $job
    $script:ListOut = Join-Path (Get-SectionBase $section) $optName  # holds one folder per run
    $script:RunSlugs = New-Object System.Collections.Generic.List[string]
    Write-Step ("Extracting {0}: {1}" -f $(if ($job.Playlist) { 'Coding playlist' } elseif ($section -eq 'coding') { 'Coding' } else { 'Questions' }), $(if ($job.Playlist) { $job.Playlist } else { $name }))
    if ($section -eq 'coding') { Write-Host "  Languages: $(if ($CodeLang) { $CodeLang } else { 'site default' }) (coding), $(if ($DbLang) { $DbLang } else { 'site default' }) (database)" }

    $store = Resolve-Store $section $name $storeKey
    New-Item -ItemType Directory -Force $store | Out-Null
    Import-OldResult $storeKey $store

    # ---- already complete? (use -Refresh to look for new questions)
    $metaPath = Join-Path $store '_meta.json'
    $doneSlugs = Get-DoneSlugs $store
    if (-not $Refresh -and (Test-Path $metaPath)) {
        $meta = Get-Content $metaPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $have = @{}; foreach ($x in $doneSlugs) { $have[$x] = $true }
        $missing = @($meta.slugs | Where-Object { -not $have[$_] })
        if ($meta.slugs -and $missing.Count -eq 0) {
            Write-Host "  All $($meta.total) questions already saved - skipping (use -Refresh to check for new ones)." -ForegroundColor Green
            Write-Host "  Their Markdown is in the run folders under $script:ListOut"
            if (-not (Test-AllRunsCurrent $store)) { Update-AllRuns $section $storeKey $store $name }
            if (Test-NeedsComplete $script:ListOut) { Write-CompleteFolder $section $storeKey $store $name }
            elseif (Update-CompleteSuffix $script:ListOut) { Update-AllRuns $section $storeKey $store $name }   # e.g. a complete copy made before the suffix
            $results += [pscustomobject]@{ List = "$section/$optName"; Questions = $meta.total; Saved = $meta.total; Failed = 0; Status = 'already complete' }
            continue
        }
    }
    if ($doneSlugs.Count) { Write-Host "  Resuming: $($doneSlugs.Count) already saved by earlier runs (their Markdown stays in those runs' folders)." }
    Write-Host "  This run's folder: $script:ListOut\$RunStamp"

    $newCount = 0
    $sinceIndex = 0
    $attempt = 0
    $lockRounds = 0
    while ($true) {
        $attempt++
        Open-Url (Get-ListUrl $job)
        $skipJson = ConvertTo-Json -InputObject @($doneSlugs) -Compress
        $refreshJs = if ($Refresh -and $attempt -eq 1) { 'true' } else { 'false' }
        Invoke-Js "window.DI_NO_DOWNLOAD = true; window.DI_SKIP = $skipJson; window.DI_REFRESH_LIST = $refreshJs; window.DI_CODING_LANG = { db: '$DbLang', code: '$CodeLang' }; window.__DI_STATE = null; window.__DI_OUT = null; window.__DI_META = null; delete window.DI_CONFIG; delete window.DI_TEST; true" | Out-Null
        Invoke-Js ($extractorSource + "`n;true") | Out-Null

        $lostSince = $null
        $state = $null
        $fetched = 0
        $metaSaved = $false
        while ($true) {
            Start-Sleep -Seconds 2
            if (-not $stopAll -and (Test-EnterPressed)) {
                $stopAll = $true
                Write-Host '  Stopping after the current question...' -ForegroundColor Yellow
                try { Invoke-Js 'window.DI && window.DI.stop(); true' | Out-Null } catch {}
            }
            try { $state = Invoke-Js "window.__DI_STATE ? JSON.stringify(window.__DI_STATE) : ''" } catch { try { Connect-Page } catch {}; $state = '' }
            if (-not $state) {
                # the page reloaded and lost the script; everything finished so far is on disk, so restart it
                if (-not $lostSince) { $lostSince = Get-Date }
                if (((Get-Date) - $lostSince).TotalSeconds -gt 20) { break }
                continue
            }
            $lostSince = $null
            $s = $state | ConvertFrom-Json

            # ---- list info, once
            if (-not $metaSaved) {
                $m = Invoke-Js 'window.__DI_META ? JSON.stringify(window.__DI_META) : ""'
                if ($m) { [IO.File]::WriteAllText($metaPath, $m, $Utf8); $metaSaved = $true }
            }
            # ---- copy newly finished questions to disk
            $n = [int](Invoke-Js 'window.__DI_OUT ? window.__DI_OUT.length : 0')
            while ($fetched -lt $n) {
                $json = Invoke-Js "JSON.stringify(window.__DI_OUT[$fetched])"
                $r = Save-Record $store $json
                # one line per finished question: count after it, its title, and any problem
                if ($r -and $r.Rec -and $r.Rec.slug) {
                    $line = "  [$($doneSlugs.Count + $fetched + 1)/$($s.total)] #$($r.Rec.num) $($r.Rec.title)"
                    if ($r.Rec.error) { Write-Host "$line  (failed: $($r.Rec.error))" -ForegroundColor DarkYellow }
                    else { Write-Host $line }
                }
                if ($r -and $r.Rec -and $r.Rec.slug -and -not $script:RunSlugs.Contains([string]$r.Rec.slug)) { $script:RunSlugs.Add([string]$r.Rec.slug) }
                if ($r -and $r.Path) {
                    Write-QuestionMarkdown $r.Path          # the .md appears right away
                    if (-not $r.Rec.error) { $newCount++ }
                    $sinceIndex++
                }
                $fetched++
            }
            if ($sinceIndex -gt 0) { Update-Index $storeKey $store; $sinceIndex = 0 }   # index refreshed after every item

            if ($s.phase -eq 'list') {
                Write-Progress -Activity "Extracting $name" -Status 'Collecting the question list...'
            } elseif ($s.phase -eq 'questions' -and $s.total -gt 0) {
                $pct = [math]::Min(100, [int](100 * ($s.done + $s.errors) / $s.total))
                Write-Progress -Activity "Extracting $name" -Status ("{0}/{1} saved, {2} failed - {3}" -f $s.done, $s.total, $s.errors, $s.current) -PercentComplete $pct
            }
            if ($s.finished -and $fetched -ge $n) { break }
        }
        Write-Progress -Activity "Extracting $name" -Completed

        if (-not $state) {
            if ($attempt -ge 5) { throw "Extraction for $name kept stopping." }
            Write-Host '  The page reloaded; resuming...' -ForegroundColor DarkYellow
            $doneSlugs = Get-DoneSlugs $store
            continue
        }
        if ($s.phase -eq 'failed') { throw "Extraction for $name failed: $($s.message)" }
        if ($s.locked -and -not $stopAll) {
            Write-Host '  Content became locked (signed out?).' -ForegroundColor Yellow
            $lockRounds++
            if ($lockRounds -ge 3) {                # signed in, yet items stay locked: this account cannot open them
                Write-Host "  Items of $name stay locked after signing in again; stopping this list (run again later to retry)." -ForegroundColor Yellow
                break
            }
            Confirm-Access $section $query          # signs in again (saved login, or in the window), then resumes
            $doneSlugs = Get-DoneSlugs $store
            continue
        }
        break
    }

    # ---- combine and convert whatever is on disk (also after a stop)
    $jsonPath = Write-Combined $storeKey $store                      # everything saved so far, for your records
    Write-Host "  Saved $jsonPath"
    if ($script:RunSlugs.Count) {                                    # this run's folder: only what it captured
        $runJson = Join-Path ([IO.Path]::GetTempPath()) "datainterview_run_$storeKey.json"
        & $Python -I $Converter (Write-Combined $storeKey $store $runJson $script:RunSlugs) --out $script:ListOut --folder $RunStamp --run-note
        if ($LASTEXITCODE -ne 0) { throw "build_markdown.py failed for $name." }
    } else { Write-Host '  Nothing new captured in this run, so no run folder was made.' }
    Update-AllRuns $section $storeKey $store $name
    $saved = (Get-DoneSlugs $store).Count
    $total = if (Test-Path $metaPath) { (Get-Content $metaPath -Raw | ConvertFrom-Json).total } else { $s.total }
    $status = if ($stopAll) { 'stopped - run again to resume' } elseif ($saved -lt $total) { 'some failed - run again to retry' } else { 'complete' }
    if ($status -eq 'complete' -and $total -gt 0 -and (Test-NeedsComplete $script:ListOut)) { Write-CompleteFolder $section $storeKey $store $name }
    elseif (Update-CompleteSuffix $script:ListOut) { Update-AllRuns $section $storeKey $store $name }
    $results += [pscustomobject]@{ List = "$section/$optName"; Questions = $total; Saved = $saved; Failed = $total - $saved; Status = $status }
}

Write-Step $(if ($stopAll) { 'Stopped' } else { 'Done' })
$results | Format-Table -AutoSize | Out-String | Write-Host
if ($jobs | Where-Object { $_.Section -notin 'courses', 'outlines' }) { Write-Host "Markdown from this run is in the $RunStamp folders inside each list's folder under $OutRoot\Questions and $OutRoot\Coding" }
if ($jobs | Where-Object { $_.Section -eq 'courses' }) { Write-Host "Course lessons are in their course folders under $OutRoot\Roadmaps" }
if ($jobs | Where-Object { $_.Section -eq 'outlines' }) { Write-Host "Roadmap outlines are in $OutRoot\Roadmaps\<roadmap>\_roadmap.md and _roadmap.pdf" }
if ($stopAll -or ($results | Where-Object { $_.Failed -gt 0 })) {
    Write-Host 'Run run.ps1 again to resume: saved questions are skipped, the rest are fetched.' -ForegroundColor Cyan
}
Wait-Enter 'Press Enter to close'
Close-OwnBrowser
