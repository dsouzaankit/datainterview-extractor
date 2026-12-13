<#
  cleanup.ps1 - delete old run folders, keeping the newest N runs of each list.

  Every run of run.ps1 writes its Markdown into a timestamped folder inside each list's folder:
      <root>\Questions\<options>\<yyyy-MM-dd_HHmmss>\   (+ its index <yyyy-MM-dd_HHmmss>.md beside it)
      <root>\Coding\<options>\<yyyy-MM-dd_HHmmss>\
  (Older runs used <root>\Questions\<yyyy-MM-dd_HHmmss>\<list>\...; those are found too.)
  Each run folder holds only the items captured in that run, so removing it removes the only Markdown copy
  of them (the records in extraction_script\data stay). A list's newest complete copy (<stamp>_complete\)
  holds all of it.

  This script keeps the newest N run folders of each list, and each list's complete copy, and removes the
  older run folders, after showing them and asking. (Lists are counted separately: a later run of another
  list never pushes out a list's newest runs.)
  - Only folders named like a run timestamp are considered.
  - A folder is removed only if everything in it was written by these tools (marker file in each
    list folder, generated index files); anything else makes it skip that folder and say why.
  - Removed folders go to the Recycle Bin unless -Permanent is given. On a drive with no Recycle Bin
    (network or removable, e.g. a mapped cloud drive) they are deleted permanently, and it says so first.
  - The saved records in extraction_script\data (used for resuming) are never touched.

  Usage: right-click cleanup.ps1 > Run with PowerShell, or
      pwsh -File cleanup.ps1 [-Keep N] [-OutRoot <folder>] [-Permanent] [-Yes] [-WhatIf]
#>
[CmdletBinding()]
param(
    [int]$Keep = -1,          # runs to keep; asked for when not given (Enter keeps the last answer, default 3)
    [string]$OutRoot,         # default: OutRoot from config.json, else the folder above Questions
    [switch]$Permanent,       # delete instead of moving to the Recycle Bin
    [switch]$Yes,             # do not ask for confirmation
    [switch]$WhatIf           # only show what would be removed
)
$ErrorActionPreference = 'Stop'
trap {
    Write-Host ""
    Write-Host "ERROR: $_" -ForegroundColor Red
    try { if (-not [Console]::IsInputRedirected) { Read-Host 'Press Enter to close' | Out-Null } } catch {}
    exit 1
}

$Here       = $PSScriptRoot
$StatePath  = Join-Path $Here 'cleanup.json'
$GenMarker  = 'build_markdown.py -->'      # matches the old (_tools/...) and new (extraction_script/...) marks
$FolderMark = '.datainterview-extract'
$StampRe    = '^\d{4}-\d\d-\d\d_\d{4}(\d\d)?(_complete)?$'   # _complete: a list's newest full copy (always kept)
$Interactive = $true; try { $Interactive = -not [Console]::IsInputRedirected } catch { $Interactive = $false }

function Wait-Close { if ($Interactive) { Write-Host ""; Read-Host 'Press Enter to close' | Out-Null } }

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
    if (-not $OutRoot) { $OutRoot = Split-Path $Here -Parent }      # the folder holding extraction_script
}
$OutRoot = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($OutRoot))
Write-Host "Output root: $OutRoot" -ForegroundColor Cyan

# ---------------------------------------------------------------- find run folders
$lists = [ordered]@{}     # list folder -> its run folders (older layout: <section> -> its <run> folders)
function Get-RunBase([string]$Name) { $Name -replace '_complete$', '' }
function Add-Run([IO.DirectoryInfo]$d) { $k = $d.Parent.FullName; if (-not $lists.Contains($k)) { $lists[$k] = @() }; $script:lists[$k] += $d }
foreach ($section in 'Questions', 'Coding') {
    $base = Join-Path $OutRoot $section
    if (-not (Test-Path $base)) { continue }
    foreach ($d in Get-ChildItem $base -Directory -Force) {
        if ($d.Name -match $StampRe) { Add-Run $d; continue }                    # older layout: <section>\<run>
        foreach ($r in Get-ChildItem $d.FullName -Directory -Force -ErrorAction SilentlyContinue |    # <section>\<options>\<run>
                 Where-Object { $_.Name -match $StampRe -and (Test-Path (Join-Path $_.FullName $FolderMark)) }) { Add-Run $r }
    }
}
if (-not $lists.Count) { Write-Host "No run folders found under $OutRoot\Questions or $OutRoot\Coding."; Wait-Close; exit 0 }
foreach ($k in @($lists.Keys)) { $lists[$k] = @($lists[$k] | Sort-Object { Get-RunBase $_.Name } -Descending) }   # newest first
function Get-ListLabel([string]$Path) { $Path.Substring($OutRoot.TrimEnd('\').Length + 1) }

Write-Host ""
Write-Host "Run folders per list, newest first:"
foreach ($k in $lists.Keys) { Write-Host ("  {0}  ({1}): {2}" -f (Get-ListLabel $k), $lists[$k].Count, (($lists[$k] | ForEach-Object Name) -join ', ')) }

# ---------------------------------------------------------------- how many to keep
if ($Keep -lt 0) {
    $last = 3
    if (Test-Path $StatePath) { try { $v = (Get-Content $StatePath -Raw | ConvertFrom-Json).Keep; if ($null -ne $v) { $last = [int]$v } } catch {} }
    if ($Interactive) {
        while ($true) {
            $ans = Read-Host "Keep how many of the newest runs of each list? (Enter = $last)"
            if (-not $ans.Trim()) { $Keep = $last; break }
            if ($ans.Trim() -match '^\d+$' -and [int]$ans -ge 1) { $Keep = [int]$ans; break }
            Write-Host "  Enter a whole number, 1 or more." -ForegroundColor Yellow
        }
    } else { $Keep = $last }
}
if ($Keep -lt 1) { throw 'Keep must be at least 1 (the newest run is always kept).' }
@{ Keep = $Keep } | ConvertTo-Json | Set-Content $StatePath -Encoding UTF8

$old = @(foreach ($k in $lists.Keys) { $lists[$k] | Select-Object -Skip $Keep })
if (-not $old) { Write-Host ""; Write-Host "Nothing to remove: no list has more than $Keep run(s)." -ForegroundColor Green; Wait-Close; exit 0 }

# ---------------------------------------------------------------- safety check: only our own output
# Returns '' when every item in the run folder was written by these tools, else the reason it is not.
function Test-OwnFolder([IO.DirectoryInfo]$Dir) {
    if (Test-Path (Join-Path $Dir.FullName $FolderMark)) {
        # current layout: the run folder is itself a list folder: topic folders of question files
        foreach ($f in Get-ChildItem $Dir.FullName -Recurse -File -Force) {
            if ($f.Name -ne $FolderMark -and $f.Extension -ine '.md') { return "unexpected file '$($f.FullName.Substring($Dir.FullName.Length + 1))'" }
        }
        return ''
    }
    foreach ($item in Get-ChildItem $Dir.FullName -Force) {
        if ($item.PSIsContainer) {
            if (-not (Test-Path (Join-Path $item.FullName $FolderMark))) { return "folder '$($item.Name)' was not made by these tools" }
        } elseif ($item.Extension -ieq '.md' -and $item.Name -notlike '*.extracted.md') {
            if (-not (Select-String -Path $item.FullName -SimpleMatch $GenMarker -Quiet)) { return "file '$($item.Name)' was not made by these tools" }
        } else {
            return "unexpected file '$($item.Name)'"
        }
    }
    ''
}

$remove = @(); $skipped = @()
foreach ($d in $old) {
    if ($d.Name -like '*_complete') { $skipped += [pscustomobject]@{ Folder = $d.FullName; Reason = "the list's newest complete copy (always kept)" }; continue }
    $why = Test-OwnFolder $d
    if ($why) { $skipped += [pscustomobject]@{ Folder = $d.FullName; Reason = $why } }
    else {
        $files = @(Get-ChildItem $d.FullName -Recurse -File -Force)
        $idx = Join-Path $d.Parent.FullName "$($d.Name).md"          # the run's index beside its folder
        $idx = if ((Test-Path $idx) -and (Select-String -Path $idx -SimpleMatch $GenMarker -Quiet)) { $idx } else { '' }
        if ($idx) { $files += Get-Item $idx }
        $remove += [pscustomobject]@{ Run = $d.Name; Index = $idx; Folder = $d.FullName; Files = $files.Count; MB = [Math]::Round((($files | Measure-Object Length -Sum).Sum) / 1MB, 1) }
    }
}

Write-Host ""
Write-Host "Keeping the newest $Keep run(s) of each list:" -ForegroundColor Green
foreach ($k in $lists.Keys) { Write-Host ("  {0}: {1}" -f (Get-ListLabel $k), (($lists[$k] | Select-Object -First $Keep | ForEach-Object Name) -join ', ')) -ForegroundColor Green }
if ($skipped) {
    Write-Host ""
    Write-Host "Left alone (complete copies, or folders holding files these tools did not write):" -ForegroundColor Yellow
    foreach ($x in $skipped) { Write-Host "  $($x.Folder)  - $($x.Reason)" -ForegroundColor Yellow }
}
if (-not $remove) { Write-Host ""; Write-Host 'Nothing removable.'; Wait-Close; exit 0 }

# Network drives (and UNC paths) have no Recycle Bin: a "Recycle Bin" delete there is permanent, so say so.
$noBin = $OutRoot.StartsWith('\\')
if (-not $noBin) { try { $noBin = ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($OutRoot))).DriveType -ne 'Fixed' } catch { $noBin = $true } }
if ($noBin -and -not $Permanent) {
    Write-Host ""
    Write-Host "Note: $([IO.Path]::GetPathRoot($OutRoot)) has no Recycle Bin (network or removable drive), so removed folders cannot be restored." -ForegroundColor Yellow
    $Permanent = $true
}
$where = if ($Permanent) { 'DELETED PERMANENTLY (cannot be undone)' } else { 'moved to the Recycle Bin' }
Write-Host ""
Write-Host "To be $where`:" -ForegroundColor Cyan
$remove | Format-Table Run, Files, MB, Folder -AutoSize | Out-String -Width 220 | Write-Host
Write-Host "Each run folder holds the only Markdown copy of the items that run captured (records in extraction_script\data are kept)." -ForegroundColor Yellow
Write-Host ("Total: {0} folder(s), {1} files, {2} MB" -f $remove.Count, ($remove | Measure-Object Files -Sum).Sum, ($remove | Measure-Object MB -Sum).Sum)

if ($WhatIf) { Write-Host ""; Write-Host '-WhatIf: nothing was removed.'; Wait-Close; exit 0 }
if (-not $Yes) {
    if (-not $Interactive) { throw 'Not asking without a console: run with -Yes to remove, or -WhatIf to preview.' }
    $ans = Read-Host "Remove these $($remove.Count) folder(s)? Type Y to confirm"
    if ($ans.Trim() -notmatch '^(y|yes)$') { Write-Host 'Cancelled; nothing removed.'; Wait-Close; exit 0 }
}

Add-Type -AssemblyName Microsoft.VisualBasic
$done = 0
foreach ($r in $remove) {
    Write-Host "  Removing $($r.Folder) ..." -NoNewline
    try {
        if ($Permanent) {
            Remove-Item -LiteralPath $r.Folder -Recurse -Force
            if ($r.Index) { Remove-Item -LiteralPath $r.Index -Force }
        } else {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($r.Folder,
                [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
            if ($r.Index) {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($r.Index,
                    [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                    [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
            }
        }
        $parent = Split-Path $r.Folder -Parent
        # drop a list folder left completely empty (one holding all_runs.md is kept: it lists every saved item)
        if ((Split-Path $parent -Parent) -ne $OutRoot -and -not (Get-ChildItem $parent -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $parent -Force }
        Write-Host ' done' -ForegroundColor Green; $done++
    } catch { Write-Host " failed: $($_.Exception.Message)" -ForegroundColor Red }
}
# combined indexes (<options>\all_runs.md): mark links into removed run folders
$py = (Get-Command python, py -ErrorAction SilentlyContinue | Select-Object -First 1).Source
$conv = Join-Path $Here 'build_markdown.py'
$touched = @($remove | ForEach-Object { Join-Path (Split-Path $_.Folder -Parent) 'all_runs.md' } | Select-Object -Unique | Where-Object { Test-Path $_ })
if ($touched -and -not $py) { Write-Host "Python not found: links in all_runs.md files were not updated." -ForegroundColor Yellow }
foreach ($ix in $touched) { if ($py) { & $py -I $conv --relink $ix | ForEach-Object { Write-Host "  $_" } } }
Write-Host ""
Write-Host "Removed $done of $($remove.Count) folder(s) ($where)." -ForegroundColor Green
Wait-Close
