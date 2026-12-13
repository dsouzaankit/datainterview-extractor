<#
  cleanup_all.ps1 - full cleanup: remove everything these tools have made, or the parts you choose.

  What it can remove (you pick; nothing else is touched):
    1  Markdown output   every run folder, run index and all_runs.md under <root>\Questions and <root>\Coding,
                         older-layout run folders too, and list folders left empty; course lesson Markdown and
                         _index.md, and roadmap outlines' _roadmap.md, under <root>\Roadmaps (PDFs are kept). Only what these tools wrote:
                         a folder holding anything else is left alone, and so are your own folders (e.g. ign).
    2  Saved records     extraction_script\data: what run.ps1 resumes from and -Rebuild writes Markdown from.
                         After this, every list is extracted from the start again.
    3  Settings          extraction_script\config.json (picker choices) and cleanup.json (cleanup's keep count).
    4  Temp files        datainterview_*.json the runner leaves in %TEMP%.
    5  Browser profile   %USERPROFILE%\.datainterview-browser (Chromium's profile): signs you out of the site.

  It shows everything it would remove and asks first. Everything runs on Enter presses: Enter at the menu
  picks the full cleanup, Enter at the confirmation deletes (N cancels), Enter closes the window.
  Removed items are deleted permanently by default. -RecycleBin sends them to the Recycle Bin instead,
  where the drive has one (a network or removable drive, e.g. a mapped cloud drive, has none).

  Usage: right-click cleanup_all.ps1 > Run with PowerShell, or
      pwsh -File cleanup_all.ps1 [-Markdown] [-Records] [-Settings] [-Temp] [-BrowserProfile] [-All]
                                 [-OutRoot <folder>] [-RecycleBin] [-Yes] [-WhatIf]
  With no part named it asks which to remove; Enter there means the full cleanup, parts 1-4 (the browser
  profile only when asked for). -All means parts 1-4 too.
#>
[CmdletBinding()]
param(
    [switch]$Markdown,
    [switch]$Records,
    [switch]$Settings,
    [switch]$Temp,
    [switch]$BrowserProfile,
    [switch]$All,
    [string]$OutRoot,
    [switch]$RecycleBin,      # Recycle Bin instead of permanent deletion, where the drive has one
    [switch]$Yes,
    [switch]$WhatIf
)
$ErrorActionPreference = 'Stop'
$Interactive = $true; try { $Interactive = -not [Console]::IsInputRedirected } catch { $Interactive = $false }
function Wait-Close { if ($Interactive) { Write-Host ""; Read-Host 'Press Enter to close' | Out-Null } }
trap {
    Write-Host ""
    Write-Host "ERROR: $_" -ForegroundColor Red
    Wait-Close
    exit 1
}

$Here       = $PSScriptRoot
$DataDir    = Join-Path $Here 'data'
$ProfileDir = Join-Path $env:USERPROFILE '.datainterview-browser'
$GenMarker  = 'build_markdown.py -->'      # matches the old (_tools/...) and new (extraction_script/...) marks
$FolderMark = '.datainterview-extract'
$StampRe    = '^\d{4}-\d\d-\d\d_\d{4}(\d\d)?(_complete)?$'   # _complete: a list's newest full copy

# ---------------------------------------------------------------- output root
if (-not $OutRoot) {
    $cfgPath = Join-Path $Here 'config.json'
    if (Test-Path $cfgPath) {
        try {
            $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
            if ($cfg.OutRoot) { $OutRoot = [string]$cfg.OutRoot }
            elseif ($cfg.OutDir) {
                $OutRoot = [string]$cfg.OutDir
                if ((Split-Path $OutRoot -Leaf) -ieq 'Questions') { $OutRoot = Split-Path $OutRoot -Parent }
            }
        } catch {}
    }
    if (-not $OutRoot) { $OutRoot = Split-Path $Here -Parent }
}
$OutRoot = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($OutRoot))

# ---------------------------------------------------------------- which parts
$parts = [ordered]@{
    Markdown       = "Markdown output under $OutRoot\Questions, \Coding and \Roadmaps (course and outline PDFs are kept)"
    Records        = "Saved records in $DataDir (lists are extracted from the start again)"
    Settings       = 'Settings: config.json (picker choices) and cleanup.json'
    Temp           = "Temp files: datainterview_*.json in $([IO.Path]::GetTempPath().TrimEnd('\'))"
    BrowserProfile = "Browser profile $ProfileDir (signs you out of the site)"
}
$chosen = @()
if ($All) { $chosen = @('Markdown', 'Records', 'Settings', 'Temp') }
foreach ($k in $parts.Keys) { if ((Get-Variable $k -ValueOnly) -and $chosen -notcontains $k) { $chosen += $k } }
if (-not $chosen) {
    if (-not $Interactive) { throw 'No console to ask in: name the parts to remove (-Markdown -Records -Settings -Temp -BrowserProfile, or -All).' }
    Write-Host "Full cleanup. Output root: $OutRoot" -ForegroundColor Cyan
    Write-Host ""
    $keys = @($parts.Keys)
    for ($i = 0; $i -lt $keys.Count; $i++) { Write-Host ("  {0}  {1}" -f ($i + 1), $parts[$keys[$i]]) }
    Write-Host ""
    while ($true) {
        $ans = Read-Host 'Remove which? Enter = full cleanup (1-4), or numbers separated by commas, Q = quit'
        if ($ans.Trim() -match '^[qQ]$') { Write-Host 'Cancelled; nothing removed.'; Wait-Close; exit 0 }
        if (-not $ans.Trim() -or $ans.Trim() -match '^[aA]$') { $chosen = @('Markdown', 'Records', 'Settings', 'Temp'); break }
        $nums = @($ans -split '[,\s]+' | Where-Object { $_ })
        if ($nums -and -not ($nums | Where-Object { $_ -notmatch '^[1-5]$' })) {
            $chosen = @($nums | ForEach-Object { $keys[[int]$_ - 1] } | Select-Object -Unique); break
        }
        Write-Host '  Type numbers from 1 to 5, e.g. 1,4' -ForegroundColor Yellow
    }
}

# ---------------------------------------------------------------- collect what to remove
$items = New-Object System.Collections.Generic.List[object]    # Part, Path, IsDir
$skipped = New-Object System.Collections.Generic.List[object]
function Add-Item([string]$Part, [string]$Path) { $items.Add([pscustomobject]@{ Part = $Part; Path = $Path; IsDir = (Test-Path -LiteralPath $Path -PathType Container) }) }
function Test-Ours([string]$File) { (Test-Path -LiteralPath $File) -and (Select-String -LiteralPath $File -SimpleMatch $GenMarker -Quiet) }

# '' when everything in a run folder was written by these tools, else why not
function Test-OwnFolder([IO.DirectoryInfo]$Dir) {
    if (Test-Path (Join-Path $Dir.FullName $FolderMark)) {
        foreach ($f in Get-ChildItem $Dir.FullName -Recurse -File -Force) {
            if ($f.Name -ne $FolderMark -and $f.Extension -ine '.md') { return "unexpected file '$($f.FullName.Substring($Dir.FullName.Length + 1))'" }
        }
        return ''
    }
    foreach ($item in Get-ChildItem $Dir.FullName -Force) {
        if ($item.PSIsContainer) {
            if (-not (Test-Path (Join-Path $item.FullName $FolderMark))) { return "folder '$($item.Name)' was not made by these tools" }
        } elseif ($item.Extension -ieq '.md' -and $item.Name -notlike '*.extracted.md') {
            if (-not (Test-Ours $item.FullName)) { return "file '$($item.Name)' was not made by these tools" }
        } else { return "unexpected file '$($item.Name)'" }
    }
    ''
}
function Add-RunFolder([IO.DirectoryInfo]$d) {
    $why = Test-OwnFolder $d
    if ($why) { $skipped.Add([pscustomobject]@{ Path = $d.FullName; Reason = $why }) } else { Add-Item 'Markdown' $d.FullName }
}

$listDirs = @()     # options folders that may be left empty
if ($chosen -contains 'Markdown') {
    foreach ($section in 'Questions', 'Coding') {
        $base = Join-Path $OutRoot $section
        if (-not (Test-Path $base)) { continue }
        foreach ($f in Get-ChildItem $base -File -Filter '*.md' -Force) {                       # older run indexes <section>\<run>.md
            if ($f.BaseName -match $StampRe -and (Test-Ours $f.FullName)) { Add-Item 'Markdown' $f.FullName }
        }
        foreach ($d in Get-ChildItem $base -Directory -Force) {
            if ($d.Name -match $StampRe) { Add-RunFolder $d; continue }                         # older layout <section>\<run>
            $runDirs = @(Get-ChildItem $d.FullName -Directory -Force -ErrorAction SilentlyContinue |
                         Where-Object { $_.Name -match $StampRe -and (Test-Path (Join-Path $_.FullName $FolderMark)) })
            # only run indexes (<run>.md) and the combined index, and only when these tools wrote them
            $mds = @(Get-ChildItem $d.FullName -File -Filter '*.md' -Force -ErrorAction SilentlyContinue |
                     Where-Object { ($_.BaseName -match $StampRe -or $_.Name -eq 'all_runs.md') -and (Test-Ours $_.FullName) })
            if (-not ($runDirs -or $mds)) { continue }                                           # not ours (e.g. ign)
            foreach ($r in $runDirs) { Add-RunFolder $r }
            foreach ($m in $mds) { Add-Item 'Markdown' $m.FullName }
            $listDirs += $d.FullName
        }
    }
}
if ($chosen -contains 'Markdown') {
    # course lessons: <root>\Roadmaps\<roadmap>\<course>\NN - Title.md and _index.md, when these tools wrote them
    $rbase = Join-Path $OutRoot 'Roadmaps'
    if (Test-Path $rbase) {
        foreach ($f in Get-ChildItem $rbase -Recurse -File -Filter '*.md' -Force -ErrorAction SilentlyContinue) {
            if ($f.Directory.Parent.Parent.FullName -ne $rbase) { continue }        # only <roadmap>\<course>\*.md
            if (($f.Name -eq '_index.md' -or $f.Name -match '^\d+ - .+\.md$') -and (Test-Ours $f.FullName)) { Add-Item 'Markdown' $f.FullName }
        }
        # roadmap outlines: <root>\Roadmaps\<roadmap>\_roadmap.md (outlines.ps1)
        foreach ($f in Get-ChildItem $rbase -Recurse -File -Filter '_roadmap.md' -Force -ErrorAction SilentlyContinue) {
            if ($f.Directory.Parent.FullName -eq $rbase -and (Select-String -LiteralPath $f.FullName -SimpleMatch 'outlines.ps1 -->' -Quiet)) { Add-Item 'Markdown' $f.FullName }
        }
    }
}
if ($chosen -contains 'Records' -and (Test-Path $DataDir)) {
    foreach ($x in Get-ChildItem $DataDir -Force) {
        $ours = if ($x.PSIsContainer) {
            -not (Get-ChildItem $x.FullName -File -Force | Where-Object { $_.Name -notmatch '^(q_|err_).+\.json$|^_meta(_pdfs)?\.json$|^outlines\.json$' })
        } else { $x.Name -match '^datainterview_.+\.json$' }
        if ($ours) { Add-Item 'Records' $x.FullName } else { $skipped.Add([pscustomobject]@{ Path = $x.FullName; Reason = 'not a saved-records file or folder' }) }
    }
}
if ($chosen -contains 'Settings') {
    foreach ($n in 'config.json', 'cleanup.json') { $p = Join-Path $Here $n; if (Test-Path $p) { Add-Item 'Settings' $p } }
}
if ($chosen -contains 'Temp') {
    foreach ($f in Get-ChildItem ([IO.Path]::GetTempPath()) -File -Filter 'datainterview_*.json' -ErrorAction SilentlyContinue) { Add-Item 'Temp' $f.FullName }
}
if ($chosen -contains 'BrowserProfile' -and (Test-Path $ProfileDir)) { Add-Item 'BrowserProfile' $ProfileDir }

# ---------------------------------------------------------------- show and confirm
Write-Host ""
if ($skipped.Count) {
    Write-Host "Left alone (contain files these tools did not write):" -ForegroundColor Yellow
    foreach ($x in $skipped) { Write-Host "  $($x.Path)  - $($x.Reason)" -ForegroundColor Yellow }
    Write-Host ""
}
if (-not $items.Count) { Write-Host "Nothing to remove for: $($chosen -join ', ')." -ForegroundColor Green; Wait-Close; exit 0 }

function Test-NoBin([string]$Path) {
    if ($Path.StartsWith('\\')) { return $true }
    try { ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($Path))).DriveType -ne 'Fixed' } catch { $true }
}
$rows = foreach ($it in $items) {
    $files = if ($it.IsDir) { @(Get-ChildItem -LiteralPath $it.Path -Recurse -File -Force -ErrorAction SilentlyContinue) } else { @(Get-Item -LiteralPath $it.Path -Force) }
    $perm = -not $RecycleBin -or (Test-NoBin $it.Path)
    $it | Add-Member -NotePropertyName Perm -NotePropertyValue $perm -PassThru |
        Add-Member -NotePropertyName Files -NotePropertyValue $files.Count -PassThru |
        Add-Member -NotePropertyName MB -NotePropertyValue ([Math]::Round((($files | Measure-Object Length -Sum).Sum) / 1MB, 1)) -PassThru
}
Write-Host "To be removed:" -ForegroundColor Cyan
foreach ($part in $chosen) {
    $p = @($rows | Where-Object Part -eq $part)
    if (-not $p) { Write-Host ("  {0}: nothing found" -f $part); continue }
    Write-Host ("  {0}: {1} item(s), {2} files, {3} MB" -f $part, $p.Count, ($p | Measure-Object Files -Sum).Sum, [Math]::Round(($p | Measure-Object MB -Sum).Sum, 1))
    foreach ($r in $p | Select-Object -First 12) { Write-Host "      $($r.Path)" }
    if ($p.Count -gt 12) { Write-Host "      ... and $($p.Count - 12) more" }
}
$permRows = @($rows | Where-Object Perm)
Write-Host ""
if ($permRows.Count -eq $rows.Count) { Write-Host 'All of it is DELETED PERMANENTLY: it cannot be restored.' -ForegroundColor Yellow }
elseif ($permRows) { Write-Host "$($permRows.Count) item(s) are DELETED PERMANENTLY (no Recycle Bin on their drive); the rest go to the Recycle Bin." -ForegroundColor Yellow }
else { Write-Host 'Everything goes to the Recycle Bin.' }
if ($chosen -contains 'Markdown' -and $chosen -notcontains 'Records') { Write-Host 'Saved records are kept, so run.ps1 -Rebuild can write the Markdown again.' }
if ($chosen -contains 'Records') { Write-Host 'Saved records are removed: every list will be extracted from the start again (about 10 seconds per item).' -ForegroundColor Yellow }

if ($WhatIf) { Write-Host ""; Write-Host '-WhatIf: nothing was removed.'; Wait-Close; exit 0 }
if (-not $Yes) {
    if (-not $Interactive) { throw 'Not asking without a console: run with -Yes to remove, or -WhatIf to preview.' }
    Write-Host ""
    $verb = if ($permRows) { 'delete' } else { 'remove' }
    $ans = Read-Host "Press Enter to $verb all of the above, or N to cancel"
    if ($ans.Trim() -and $ans.Trim() -notmatch '^(y|yes)$') { Write-Host 'Cancelled; nothing removed.'; Wait-Close; exit 0 }
}

# ---------------------------------------------------------------- remove
if ($chosen -contains 'BrowserProfile' -and (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Name -match 'chrom|msedge' } |
        Where-Object { try { (Get-CimInstance Win32_Process -Filter "ProcessId=$($_.Id)").CommandLine -like "*$ProfileDir*" } catch { $false } })) {
    Write-Host 'The extraction browser is still open: close its window first, then run this again.' -ForegroundColor Yellow
    Wait-Close; exit 1
}
Add-Type -AssemblyName Microsoft.VisualBasic
$done = 0; $failed = 0
foreach ($r in $rows) {
    try {
        if ($r.Perm) { Remove-Item -LiteralPath $r.Path -Recurse -Force }
        elseif ($r.IsDir) {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($r.Path, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
        } else {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($r.Path, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
        }
        $done++
    } catch { $failed++; Write-Host "  Could not remove $($r.Path): $($_.Exception.Message)" -ForegroundColor Red }
}
foreach ($d in $listDirs) {     # list folders left empty
    if ((Test-Path $d) -and -not (Get-ChildItem $d -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $d -Force }
}
Write-Host ""
Write-Host "Removed $done of $($rows.Count) item(s)$(if ($failed) { "; $failed failed" })." -ForegroundColor $(if ($failed) { 'Yellow' } else { 'Green' })
Wait-Close
