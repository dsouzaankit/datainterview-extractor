<#
  config.ps1 - pick what to extract from DataInterview.

  Asks, in order (Enter on each keeps the saved choice):
    1. Sections      Questions (/questions), Coding (/coding), Coding playlists (/coding/playlist/...),
                     Roadmap courses (/courses/...), Roadmap outlines (/roadmaps: Markdown + PDF, no further questions)
    2. Roles         e.g. Data Engineer               (only for Questions / Coding)
    3. Difficulties  Easy / Medium / Hard / All       (only for Questions / Coding)
    4. Playlists     (only when Playlists is picked) known playlists; tick "Other" to type more slugs or addresses
    5. Languages     (only for Coding / Playlists) one for coding problems, one for database problems
    6. Courses       (only when Courses is picked) roadmaps, then their courses, then PDF / Markdown / both
    7. Output root   Questions go to <root>\Questions\..., Coding and playlists to <root>\Coding\...,
                     courses to <root>\Roadmaps\<roadmap>\<course>\..., outlines to <root>\Roadmaps\<roadmap>\_roadmap.*

  Checklists: arrow keys move, Space ticks, A ticks all/none, Enter confirms.
  Single choices: arrow keys move, Enter picks.
  Choices are saved to config.json. run.ps1 calls this script; it can also be run on its own.
  Returns an object: Sections, Roles, Difficulties, Playlists (arrays), CodeLang, DbLang (library values, '' = site default),
  Roadmaps, Courses ('roadmap/course' values), CourseFormat (both / pdf / markdown), OutRoot.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ConfigPath     = Join-Path $PSScriptRoot 'config.json'
$DefaultOutRoot = Split-Path $PSScriptRoot -Parent           # ...\datainterview_media (holds extraction_script, Questions, Coding)

function Resolve-OutDir([string]$Path) {
    $p = [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"'))
    if ($p -eq '~' -or $p.StartsWith('~\') -or $p.StartsWith('~/')) { $p = $env:USERPROFILE + $p.Substring(1) }
    if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $DefaultOutRoot $p }
    $full = [IO.Path]::GetFullPath($p)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }   # keep "K:\" as is
    $full
}

$Sections = [ordered]@{
    'questions' = 'Questions  (interview questions: question, hints, solution)'
    'coding'    = 'Coding     (problems: description, database, starter code, solution)'
    'playlists' = 'Playlists  (Coding playlists, e.g. Data Engineering, FAANG SQL 50)'
    'courses'   = 'Courses    (Roadmap courses: every lesson as PDF and/or Markdown)'
    'outlines'  = 'Outlines   (Roadmap outlines: each of your roadmaps on My roadmaps, as Markdown + PDF)'
}
# Roadmap courses (shared with run.ps1)
$Catalog = @((Import-PowerShellDataFile (Join-Path $PSScriptRoot 'roadmaps.psd1')).Roadmaps)
$CourseFormats = [ordered]@{
    'both'     = 'PDF and Markdown'
    'pdf'      = 'PDF only   (the lesson as it looks on the site)'
    'markdown' = 'Markdown only'
}
# Playlists linked from the Coding page (others can be typed as a slug or address)
$KnownPlaylists = [ordered]@{
    'data-engineering'        = 'Data Engineering'
    'faang-sql'               = 'FAANG SQL 50'
    'dsa'                     = 'DSA 150'
    'mle-coding'              = 'MLE Coding 75'
    'meta-sql'                = 'Meta SQL'
    'pandas-pro'              = 'Pandas Pro'
    'stats-superhero'         = 'Stats Superhero'
    'ml-ninja'                = 'ML Ninja'
    'learn-python-in-14-days' = 'Learn Python in 14 Days'
    'learn-numpy-in-14-days'  = 'Learn NumPy in 14 Days'
    'learn-sql-in-21-days'    = 'Learn SQL in 21 Days'
}
function Get-PlaylistSlug([string]$s) { (($s.Trim() -replace '^.*/playlist/', '') -replace '[/?#].*$', '').ToLower() }
$Roles = [ordered]@{
    'data_engineer'                  = 'Data Engineer'
    'data_scientist'                 = 'Data Scientist'
    'data_analyst'                   = 'Data Analyst'
    'data_architect'                 = 'Data Architect'
    'analytics_engineer'             = 'Analytics Engineer'
    'business_intelligence_engineer' = 'Business Intelligence Engineer'
    'ml_engineer'                    = 'ML Engineer'
    'ai_engineer'                    = 'AI Engineer'
    'software_engineer'              = 'Software Engineer'
    'forward_deployed_engineer'      = 'Forward Deployed Engineer'
    'quantitative_analyst'           = 'Quantitative Analyst'
    'quantitative_researcher'        = 'Quantitative Researcher'
    'research_scientist'             = 'Research Scientist'
    'product_manager'                = 'Product Manager'
}
$Difficulties = [ordered]@{
    'easy'   = 'Easy'
    'medium' = 'Medium'
    'hard'   = 'Hard'
    'all'    = 'All difficulties (one combined list)'
}
$CodeLangs = [ordered]@{
    'python'     = 'Python'
    'cpp'        = 'C++'
    'java'       = 'Java'
    'javascript' = 'JavaScript'
    'typescript' = 'TypeScript'
    'csharp'     = 'C#'
    'site'       = "Site default (each problem's own default)"
}
$DbLangs = [ordered]@{
    'pandas'    = 'Pandas (Python)'
    'pyspark'   = 'PySpark (DataFrame API)'
    'polars'    = 'Polars (Python)'
    'mysql'     = 'MySQL'
    'postgres'  = 'PostgreSQL'
    'snowflake' = 'Snowflake SQL'
    'spark_sql' = 'Spark SQL'
    'tsql'      = 'SQL Server (T-SQL)'
    'oracle'    = 'Oracle SQL'
    'r_dplyr'   = 'R (dplyr)'
    'site'      = "Site default (each problem's own default)"
}

function Clear-Screen { try { Clear-Host } catch { Write-Host '' } }

function Test-Interactive {
    try { return -not [Console]::IsInputRedirected } catch { return $false }
}

# Multi-select checklist. Returns the ticked keys.
function Select-Checklist {
    param([string]$Title, [System.Collections.Specialized.OrderedDictionary]$Items, [string[]]$Selected)
    $keys = @($Items.Keys)
    $checked = @{}
    foreach ($k in $keys) { $checked[$k] = ($Selected -contains $k) }
    $pos = [Math]::Max(0, [Array]::IndexOf($keys, ($keys | Where-Object { $checked[$_] } | Select-Object -First 1)))

    if (-not (Test-Interactive)) {
        Write-Host ""; Write-Host $Title -ForegroundColor Cyan
        for ($i = 0; $i -lt $keys.Count; $i++) {
            $mark = if ($checked[$keys[$i]]) { 'x' } else { ' ' }
            Write-Host ("  {0,2}. [{1}] {2}" -f ($i + 1), $mark, $Items[$keys[$i]])
        }
        $ans = Read-Host 'Numbers separated by commas (Enter keeps the ticked ones)'
        if ($ans.Trim()) {
            return @(foreach ($n in ($ans -split '[,\s]+' | Where-Object { $_ })) {
                $idx = [int]$n - 1
                if ($idx -ge 0 -and $idx -lt $keys.Count) { $keys[$idx] }
            })
        }
        return @($keys | Where-Object { $checked[$_] })
    }

    $toggled = $false
    while ($true) {
        Clear-Screen
        Write-Host $Title -ForegroundColor Cyan
        Write-Host "Up/Down move   Space tick   A all/none   Enter confirm" -ForegroundColor DarkGray
        Write-Host ""
        for ($i = 0; $i -lt $keys.Count; $i++) {
            $mark = if ($checked[$keys[$i]]) { '[x]' } else { '[ ]' }
            if ($i -eq $pos) { Write-Host "> $mark $($Items[$keys[$i]])" -ForegroundColor Yellow }
            else { Write-Host "  $mark $($Items[$keys[$i]])" }
        }
        $ticked = @($keys | Where-Object { $checked[$_] } | ForEach-Object { ($Items[$_] -split '\s{2,}|\(')[0].Trim() })
        Write-Host ""
        Write-Host ("Ticked: " + $(if ($ticked) { $ticked -join ', ' } else { '(none)' })) -ForegroundColor Green
        $key = [Console]::ReadKey($true)
        switch ($key.Key) {
            'UpArrow'   { $pos = ($pos - 1 + $keys.Count) % $keys.Count }
            'DownArrow' { $pos = ($pos + 1) % $keys.Count }
            'Home'      { $pos = 0 }
            'End'       { $pos = $keys.Count - 1 }
            'Spacebar'  { $checked[$keys[$pos]] = -not $checked[$keys[$pos]]; $toggled = $true }
            'A' {
                $allOn = -not ($keys | Where-Object { -not $checked[$_] })
                foreach ($k in $keys) { $checked[$k] = -not $allOn }
                $toggled = $true
            }
            'Enter' {
                $picked = @($keys | Where-Object { $checked[$_] })
                if ($picked.Count -eq 0) { return @($keys[$pos]) }      # nothing ticked: take the highlighted one
                $here = $keys[$pos]
                if (-not $toggled -and -not $checked[$here]) {
                    # moved to an item without ticking it: Enter alone would keep the old ticks, so ask
                    $name = ($Items[$here] -split '\s{2,}|\(')[0].Trim()
                    Write-Host ""
                    Write-Host "'$name' is highlighted but not ticked." -ForegroundColor Yellow
                    Write-Host "  Enter = only $name    A = add $name    K = keep ticked ($($ticked -join ', '))    Esc = back" -ForegroundColor Yellow
                    $k2 = [Console]::ReadKey($true)
                    switch ($k2.Key) {
                        'Enter' { return @($here) }
                        'A'     { $checked[$here] = $true; return @($keys | Where-Object { $checked[$_] }) }
                        'K'     { return $picked }
                        default { continue }
                    }
                    continue
                }
                return $picked
            }
            'Escape' { throw 'Cancelled.' }
        }
    }
}

# Single choice. Returns one key (Enter keeps the saved one).
function Select-One {
    param([string]$Title, [System.Collections.Specialized.OrderedDictionary]$Items, [string]$Selected)
    $keys = @($Items.Keys)
    $pos = [Math]::Max(0, [Array]::IndexOf($keys, $Selected))

    if (-not (Test-Interactive)) {
        Write-Host ""; Write-Host $Title -ForegroundColor Cyan
        for ($i = 0; $i -lt $keys.Count; $i++) {
            $mark = if ($i -eq $pos) { '*' } else { ' ' }
            Write-Host ("  {0,2}. ({1}) {2}" -f ($i + 1), $mark, $Items[$keys[$i]])
        }
        $ans = Read-Host 'Number (Enter keeps the marked one)'
        if ($ans.Trim()) {
            $idx = [int]($ans.Trim()) - 1
            if ($idx -ge 0 -and $idx -lt $keys.Count) { return $keys[$idx] }
        }
        return $keys[$pos]
    }

    while ($true) {
        Clear-Screen
        Write-Host $Title -ForegroundColor Cyan
        Write-Host "Up/Down move   Enter pick" -ForegroundColor DarkGray
        Write-Host ""
        for ($i = 0; $i -lt $keys.Count; $i++) {
            if ($i -eq $pos) { Write-Host "> (*) $($Items[$keys[$i]])" -ForegroundColor Yellow }
            else { Write-Host "  ( ) $($Items[$keys[$i]])" }
        }
        $key = [Console]::ReadKey($true)
        switch ($key.Key) {
            'UpArrow'   { $pos = ($pos - 1 + $keys.Count) % $keys.Count }
            'DownArrow' { $pos = ($pos + 1) % $keys.Count }
            'Home'      { $pos = 0 }
            'End'       { $pos = $keys.Count - 1 }
            'Enter'     { return $keys[$pos] }
            'Escape'    { throw 'Cancelled.' }
        }
    }
}

# ---------------------------------------------------------------- load saved choice
$saved = $null
if (Test-Path $ConfigPath) {
    try { $saved = Get-Content $ConfigPath -Raw | ConvertFrom-Json } catch { $saved = $null }
}
function Get-Saved($name, $default) {
    if ($saved -and $null -ne $saved.$name -and "$($saved.$name)" -ne '') { return $saved.$name }
    return $default
}
$savedSections = @(Get-Saved 'Sections' @('questions'))
$savedRoles    = @(Get-Saved 'Roles' @('data_engineer'))
$savedDiffs    = @(Get-Saved 'Difficulties' @('medium'))
$savedLists    = @(Get-Saved 'Playlists' @('data-engineering'))
$savedRoadmaps = @(Get-Saved 'Roadmaps' @('data-engineer'))
$savedCourses  = @(Get-Saved 'Courses' @())                # empty = every course of the chosen roadmaps
$savedFormat   = [string](Get-Saved 'CourseFormat' 'both')
# '' in config.json means "site default"
$savedCode = if ($saved -and $null -ne $saved.CodeLang) { [string]$saved.CodeLang } else { 'python' }
$savedDb   = if ($saved -and $null -ne $saved.DbLang)   { [string]$saved.DbLang }   else { 'pandas' }
if ($savedCode -eq '') { $savedCode = 'site' }
if ($savedDb -eq '')   { $savedDb = 'site' }
# OutRoot; older configs saved OutDir = the Questions folder itself
$savedOut = [string](Get-Saved 'OutRoot' '')
if (-not $savedOut -and $saved -and $saved.OutDir) {
    $savedOut = [string]$saved.OutDir
    if ((Split-Path $savedOut -Leaf) -ieq 'Questions') { $savedOut = Split-Path $savedOut -Parent }
}
if (-not $savedOut) { $savedOut = $DefaultOutRoot }

# ---------------------------------------------------------------- ask
while ($true) {
    $pickedSections = Select-Checklist -Title 'Which sections?' -Items $Sections -Selected $savedSections
    $pickedRoles = $savedRoles; $pickedDiffs = $savedDiffs
    if ($pickedSections -contains 'questions' -or $pickedSections -contains 'coding') {
        $pickedRoles    = Select-Checklist -Title 'Which roles?' -Items $Roles -Selected $savedRoles
        $pickedDiffs    = Select-Checklist -Title 'Which difficulties?' -Items $Difficulties -Selected $savedDiffs
        if ($pickedDiffs -contains 'all' -and $pickedDiffs.Count -gt 1) {
            Write-Host "'All difficulties' was ticked with others; using only the separate difficulties." -ForegroundColor DarkYellow
            $pickedDiffs = @($pickedDiffs | Where-Object { $_ -ne 'all' })
        }
    }
    $pickedLists = $savedLists
    if ($pickedSections -contains 'playlists') {
        $items = [ordered]@{}
        foreach ($k in $KnownPlaylists.Keys) { $items[$k] = $KnownPlaylists[$k] }
        foreach ($k in $savedLists) { if (-not $items.Contains($k)) { $items[$k] = "$k  (typed earlier)" } }
        $items['__other'] = 'Other (type a slug or address)'
        $pickedLists = @(Select-Checklist -Title 'Which playlists?' -Items $items -Selected $savedLists)
        $more = ''
        if ($pickedLists -contains '__other') {
            $pickedLists = @($pickedLists | Where-Object { $_ -ne '__other' })
            Write-Host ""
            $more = Read-Host 'Other playlists: slugs or addresses, comma separated'
        }
        foreach ($x in ($more -split '[,\s]+' | Where-Object { $_ })) {
            $slug = Get-PlaylistSlug $x
            if ($slug -match '^[a-z0-9][a-z0-9-]*$' -and $pickedLists -notcontains $slug) { $pickedLists += $slug }
            elseif ($slug -notmatch '^[a-z0-9][a-z0-9-]*$') { Write-Host "  Skipped '$x' (not a playlist slug or address)." -ForegroundColor Yellow }
        }
        if (-not $pickedLists) { $pickedSections = @($pickedSections | Where-Object { $_ -ne 'playlists' }) }
    }
    $pickedRoadmaps = $savedRoadmaps; $pickedCourses = $savedCourses; $courseFormat = $savedFormat
    if ($pickedSections -contains 'courses') {
        $rmItems = [ordered]@{}; foreach ($rm in $Catalog) { $rmItems[$rm.Slug] = "$($rm.Title)  ($($rm.Courses.Count) courses)" }
        $pickedRoadmaps = @(Select-Checklist -Title 'Which roadmaps?' -Items $rmItems -Selected $savedRoadmaps)
        $cItems = [ordered]@{}
        foreach ($rm in $Catalog) { if ($pickedRoadmaps -contains $rm.Slug) { foreach ($c in $rm.Courses) { $cItems["$($rm.Slug)/$($c.Slug)"] = "$($rm.Title) · $($c.Folder)" } } }
        if ($cItems.Count) {
            $pre = @($savedCourses | Where-Object { $cItems.Contains($_) })
            if (-not $pre) { $pre = @($cItems.Keys) }                    # first time for these roadmaps: all courses
            $pickedCourses = @(Select-Checklist -Title 'Which courses?' -Items $cItems -Selected $pre)
            $courseFormat = Select-One -Title 'Courses: save lessons as?' -Items $CourseFormats -Selected $savedFormat
        }
        if (-not $pickedCourses) { $pickedSections = @($pickedSections | Where-Object { $_ -ne 'courses' }) }
    }
    $codeLang = $savedCode; $dbLang = $savedDb
    if ($pickedSections -contains 'coding' -or $pickedSections -contains 'playlists') {
        $codeLang = Select-One -Title 'Coding: language for algorithm / data-structure / other problems?' -Items $CodeLangs -Selected $savedCode
        $dbLang   = Select-One -Title 'Coding: language for database (SQL) problems?' -Items $DbLangs -Selected $savedDb
    }

    Clear-Screen
    Write-Host 'Output root folder?' -ForegroundColor Cyan
    Write-Host "Questions go to <root>\Questions\<options>\<run>\..., Coding and playlists to <root>\Coding\<options>\<run>\..., courses to <root>\Roadmaps\<roadmap>\<course>\, outlines to <root>\Roadmaps\<roadmap>\_roadmap.md / .pdf" -ForegroundColor DarkGray
    Write-Host "Enter keeps: $savedOut" -ForegroundColor DarkGray
    while ($true) {
        $ans = Read-Host 'Folder'
        if (-not $ans -or -not $ans.Trim()) { $outRoot = $savedOut; break }
        try { $outRoot = Resolve-OutDir $ans } catch { Write-Host "  Not a valid path: $ans" -ForegroundColor Yellow; continue }
        if (Test-Path $outRoot -PathType Leaf) { Write-Host "  That is a file, not a folder." -ForegroundColor Yellow; continue }
        if (-not (Test-Path $outRoot)) { Write-Host "  (will be created: $outRoot)" -ForegroundColor DarkGray }
        break
    }

    $config = [pscustomobject]@{
        Sections     = @($pickedSections)
        Roles        = @($pickedRoles)
        Difficulties = @($pickedDiffs)
        Playlists    = @($pickedLists)
        CodeLang     = $(if ($codeLang -eq 'site') { '' } else { $codeLang })
        DbLang       = $(if ($dbLang -eq 'site') { '' } else { $dbLang })
        Roadmaps     = @($pickedRoadmaps)
        Courses      = @($pickedCourses)
        CourseFormat = $courseFormat
        OutRoot      = $outRoot
    }
    if ($saved -and $saved.Login) { $config | Add-Member -NotePropertyName Login -NotePropertyValue $saved.Login }   # run.ps1 -SetLogin
    $config | ConvertTo-Json | Set-Content -Path $ConfigPath -Encoding UTF8

    Clear-Screen
    Write-Host 'Will extract:' -ForegroundColor Cyan
    foreach ($s in @($config.Sections | Where-Object { $_ -notin 'playlists', 'courses', 'outlines' })) {
        foreach ($r in $config.Roles) {
            foreach ($d in $config.Difficulties) { Write-Host ("  - {0}: {1} / {2}" -f (Get-Culture).TextInfo.ToTitleCase($s), $Roles[$r], $Difficulties[$d]) }
        }
    }
    if ($config.Sections -contains 'playlists') {
        foreach ($p in $config.Playlists) { Write-Host ("  - Coding playlist: {0}" -f $(if ($KnownPlaylists.Contains($p)) { $KnownPlaylists[$p] } else { $p })) }
    }
    if ($config.Sections -contains 'coding' -or $config.Sections -contains 'playlists') {
        Write-Host ("  Coding languages: {0} for coding problems, {1} for database problems" -f $CodeLangs[$codeLang], $DbLangs[$dbLang])
    }
    if ($config.Sections -contains 'courses') {
        foreach ($c in $config.Courses) {
            $rm = $Catalog | Where-Object { $_.Slug -eq ($c -split '/')[0] }
            $co = $rm.Courses | Where-Object { $_.Slug -eq ($c -split '/')[1] }
            Write-Host ("  - Course: {0} · {1}" -f $rm.Title, $co.Folder)
        }
        Write-Host ("  Courses saved as: {0}" -f $CourseFormats[$config.CourseFormat])
    }
    if ($config.Sections -contains 'outlines') { Write-Host '  - Roadmap outlines: every roadmap on My roadmaps (Markdown + PDF)' }
    Write-Host "into: $($config.OutRoot)"
    Write-Host ""

    if (-not (Test-Interactive)) { break }
    Write-Host "Enter = start    B = go back and change" -ForegroundColor Yellow
    $k = [Console]::ReadKey($true)
    if ($k.Key -eq 'B') {
        $savedSections = @($config.Sections); $savedRoles = @($config.Roles); $savedDiffs = @($config.Difficulties); $savedLists = @($config.Playlists)
        $savedCode = $codeLang; $savedDb = $dbLang; $savedOut = $config.OutRoot
        $savedRoadmaps = @($config.Roadmaps); $savedCourses = @($config.Courses); $savedFormat = $config.CourseFormat
        continue
    }
    if ($k.Key -eq 'Escape') { throw 'Cancelled.' }
    break
}

$config
