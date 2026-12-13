<#
  courses.ps1 - Roadmap courses: every lesson of a course as PDF and/or Markdown.
  Dot-sourced by run.ps1 (uses its browser connection: Open-Url, Invoke-Js, Invoke-Cdp; and its settings).

  Output (same layout as before the merge):
      <root>\Roadmaps\<roadmap folder>\<NN course>\NN - Lesson title.pdf
      <root>\Roadmaps\<roadmap folder>\<NN course>\NN - Lesson title.md
      <root>\Roadmaps\<roadmap folder>\<NN course>\_index.md            (every lesson, with links)
  Records (for Markdown, resuming and -Rebuild): extraction_script\data\course_<course>\q_<lesson>.json
  A lesson is skipped when what was asked for already exists: its PDF and/or its record. A PDF counts only
  when both its number and its title match the lesson (from the sidebar, else from the opened page); a PDF
  with the lesson's number but another title is left alone and reported as CONFLICT, unless that title is another
  lesson's: when the course's order has changed, a lesson's PDF and Markdown are renamed to its number now
  (Repair-LessonNumbers). Matches are noted in
  data\course_<course>\_meta_pdfs.json, so later runs need not open those lessons again. Guided lessons (SQL, Polars, Spark) are opened step by step: every step goes into
  one PDF, and each step is a section of the Markdown.
#>

$CourseCatalog = @((Import-PowerShellDataFile (Join-Path $Here 'roadmaps.psd1')).Roadmaps)
$CoursePageJs  = Get-Content (Join-Path $Here 'course_page.js') -Raw -Encoding UTF8
$CourseMinChars = 800      # a lesson counts as rendered past this much text (short lessons: see Wait-Lesson)
$CourseTimeout  = 30       # seconds to wait for a lesson

function Get-CourseJobs($Cfg) {
    $want = @($Cfg.Courses | Where-Object { $_ })            # 'roadmap/course'; empty = every course of the roadmaps
    foreach ($rm in $CourseCatalog) {
        if (@($Cfg.Roadmaps) -notcontains $rm.Slug) { continue }
        foreach ($c in $rm.Courses) {
            if ($want -and $want -notcontains "$($rm.Slug)/$($c.Slug)") { continue }
            [pscustomobject]@{ Section = 'courses'; Role = ''; Difficulty = ''; Playlist = ''
                Roadmap = $rm.Slug; RoadmapTitle = $rm.Title; RoadmapFolder = $rm.Folder; Course = $c.Slug; CourseFolder = $c.Folder }
        }
    }
}
function Get-CourseOut($Job) { Join-Path (Join-Path (Join-Path $OutRoot 'Roadmaps') $Job.RoadmapFolder) $Job.CourseFolder }
function Get-CourseStoreKey($Job) { 'course_' + ($Job.Course -replace '[^a-z0-9]+', '_') }
function Get-CourseLabel($Job) { "Roadmaps/$($Job.RoadmapTitle)/$($Job.CourseFolder)" }

function Use-CoursePage { Invoke-Js $CoursePageJs | Out-Null }

# The course's lessons in sidebar order. The course page first shows its lesson list, then clears it while it
# checks the account, then moves on to a lesson (where you left off), whose sidebar has the full list; so wait
# until the list is there and the same twice in a row, a second apart.
function Get-CourseLinks([string]$Course, [int]$TimeoutSec = 20) {
    $t0 = Get-Date; $last = $null; $lastKey = ''
    while (((Get-Date) - $t0).TotalSeconds -lt $TimeoutSec) {
        $now = $null
        try {
            if (-not (Invoke-Js '!!window.__DICourse')) { Use-CoursePage }
            $now = @(Invoke-Js "JSON.stringify(__DICourse.links('$Course'))" | ConvertFrom-Json)
        } catch {}
        $key = if ($now) { "$(Invoke-Js 'location.pathname')|" + (@($now | ForEach-Object { $_.href }) -join '|') } else { '' }
        if ($key -and $key -eq $lastKey) { return $now }
        $last = $now; $lastKey = $key
        Start-Sleep -Seconds 1
    }
    @($last)
}

# 'ok', 'gated' or 'timeout'. Short lessons (a few bullets and a diagram) never pass the length mark: they count
# as rendered once their text has stayed the same for 3 seconds.
function Wait-Lesson([int]$TimeoutSec = $CourseTimeout) {
    $t0 = Get-Date; $last = -1; $same = 0
    while (((Get-Date) - $t0).TotalSeconds -lt $TimeoutSec) {
        $s = $null
        try { $s = Invoke-Js "window.__DICourse ? __DICourse.state($CourseMinChars) : null" } catch {}
        if (-not $s) { try { Use-CoursePage } catch {}; Start-Sleep -Milliseconds 500; continue }
        if ($s.status -eq 'ok') { return 'ok' }
        if ($s.status -eq 'gated' -and ((Get-Date) - $t0).TotalSeconds -gt 5) { return 'gated' }
        if ($s.status -eq 'wait' -and $s.h1 -and $s.chars -gt 50) {
            if ($s.chars -eq $last) { $same++ } else { $same = 0; $last = $s.chars }
            if ($same -ge 6 -and ((Get-Date) - $t0).TotalSeconds -gt 6) { return 'ok' }
        }
        Start-Sleep -Milliseconds 500
    }
    'timeout'
}

function Save-LessonPdf([string]$Path) {
    Invoke-Cdp 'Emulation.setEmulatedMedia' @{ media = 'screen' } | Out-Null
    try {
        $r = Invoke-Cdp 'Page.printToPDF' @{ printBackground = $true; paperWidth = 8.27; paperHeight = 11.69
            marginTop = 0.47; marginBottom = 0.47; marginLeft = 0.39; marginRight = 0.39 }      # A4, 12 / 10 mm margins
    } finally { Invoke-Cdp 'Emulation.setEmulatedMedia' @{ media = '' } | Out-Null }
    $bytes = [Convert]::FromBase64String($r.data)
    for ($try = 1; $try -le 3; $try++) {
        Remove-Item -LiteralPath $Path -ErrorAction SilentlyContinue     # delete first: network drives can revert in-place overwrites
        [IO.File]::WriteAllBytes($Path, $bytes)
        if ((Get-Item -LiteralPath $Path).Length -eq $bytes.Length) { return $bytes.Length }
        Start-Sleep -Milliseconds 500
    }
    throw "PDF was not written in full: $Path"
}

# A lesson title as a file name (the rule the PDFs and build_markdown.py's safe_name use)
function Get-SafeTitle([string]$Title) {
    $safe = (($Title -replace '[<>:"/\\|?*\x00-\x1f]', ' -') -replace '\s+', ' ').Trim()
    if ($safe.Length -gt 120) { $safe = $safe.Substring(0, 120).Trim() }
    if (-not $safe) { $safe = 'lesson' }
    $safe
}
# Existing PDFs of a course folder by lesson number (any zero padding): @{ 3 = @(FileInfo, ...) }
function Get-LessonPdfs([string]$Out) {
    $map = @{}
    foreach ($f in Get-ChildItem -LiteralPath $Out -Filter '*.pdf' -File -ErrorAction SilentlyContinue) {
        if ($f.Name -match '^(\d+) - ') { $k = [int]$Matches[1]; $map[$k] = @($map[$k]) + $f | Where-Object { $_ } }
    }
    $map
}
# The file among $Files whose title part is $Title (case and spacing ignored), or $null
function Find-TitledPdf($Files, [string]$Title) {
    if (-not $Title) { return $null }
    $want = Get-SafeTitle $Title
    @($Files) | Where-Object { $_ -and (($_.BaseName -replace '^\d+ - ', '') -eq $want) } | Select-Object -First 1
}

# Combined file of a course's records, in lesson order, for the converter (_index.md, -Rebuild)
function Write-CourseCombined($Job, [string]$Store) {
    $meta = Get-Content (Join-Path $Store '_meta.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $recs = foreach ($s in $meta.slugs) {
        $p = Join-Path $Store "q_$s.json"
        if (Test-Path $p) { Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json }
    }
    $obj = [ordered]@{ section = 'course'; course = $Job.Course; courseFolder = $Job.CourseFolder; roadmapTitle = $Job.RoadmapTitle
        total = $meta.total; order = @($meta.slugs); lessons = @($meta.lessons); questions = @($recs) }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "datainterview_$(Get-CourseStoreKey $Job).json"
    [IO.File]::WriteAllText($tmp, ($obj | ConvertTo-Json -Depth 20 -Compress), $Utf8)
    $tmp
}
function Update-CourseMarkdown($Job, [string]$Store, [switch]$AllLessons) {
    if (-not (Test-Path (Join-Path $Store '_meta.json'))) { return }
    $out = Get-CourseOut $Job
    $args2 = @('--course-index', (Write-CourseCombined $Job $Store), '--out', $out)
    if ($AllLessons) { $args2 += '--with-lessons' }
    & $Python -I $Converter @args2 | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Host "  build_markdown.py failed for $(Get-CourseLabel $Job)." -ForegroundColor Red }
}

# The course's lesson order changed since its files were made (or was misread then): gives each lesson's PDF and
# Markdown, found by title under another number, the lesson's number now. Files are renamed in two steps, through
# a temporary name, so lessons can swap numbers; a file whose new name is taken by another file stays as it is
# (it shows as CONFLICT). Moved lessons' records get the new number and their Markdown is written again (its header
# says "lesson N of T"). Returns @{ old file name = new file name }.
function Repair-LessonNumbers([string]$Out, $Lessons, [string[]]$Slugs, [int]$Width, [string]$Store) {
    $renamed = @{}
    $files = @(Get-ChildItem -LiteralPath $Out -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.pdf', '.md' -and $_.Name -match '^\d+ - ' })
    if (-not $files) { return $renamed }
    $moves = @()
    for ($i = 0; $i -lt $Lessons.Count; $i++) {
        $n = $i + 1
        $num = $n.ToString().PadLeft($Width, '0')
        $recPath = Join-Path $Store "q_$($Slugs[$i]).json"
        $rec = $null
        if (Test-Path -LiteralPath $recPath) { try { $rec = Get-Content -LiteralPath $recPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
        # the files are named after the lesson page's title (kept in the record), else the sidebar's
        $titles = @(@($rec.title, $Lessons[$i].title) | Where-Object { $_ } | ForEach-Object { Get-SafeTitle $_ } | Select-Object -Unique)
        $mine = @($files | Where-Object { ($_.BaseName -replace '^\d+ - ', '') -in $titles })
        foreach ($f in $mine) {
            if ([int]($f.Name -split ' - ')[0] -eq $n) { continue }
            if ($mine | Where-Object { $_.Extension -eq $f.Extension -and [int]($_.Name -split ' - ')[0] -eq $n }) { continue }   # already there
            $moves += [pscustomobject]@{ File = $f; To = "$num - $($f.Name -replace '^\d+ - ', '')"; N = $n; Rec = $rec; RecPath = $recPath }
        }
    }
    $from = @{}; foreach ($m in $moves) { $from[$m.File.Name] = $true }
    $moves = @($moves | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Out $_.To)) -or $from[$_.To] })
    if (-not $moves) { return $renamed }
    Write-Host "  The lesson order changed: renumbering $(@($moves | ForEach-Object { $_.RecPath } | Select-Object -Unique).Count) lesson(s)" -ForegroundColor DarkYellow
    foreach ($m in $moves) {
        $m | Add-Member -NotePropertyName Tmp -NotePropertyValue ("_renumber_" + [guid]::NewGuid().ToString('N') + $m.File.Extension)
        Rename-Item -LiteralPath $m.File.FullName -NewName $m.Tmp
    }
    foreach ($m in $moves) {
        Rename-Item -LiteralPath (Join-Path $Out $m.Tmp) -NewName $m.To
        $renamed[$m.File.Name] = $m.To
        Write-Host "    $($m.File.Name) -> $($m.To)" -ForegroundColor DarkGray
    }
    foreach ($m in @($moves | Where-Object { $_.Rec } | Group-Object RecPath | ForEach-Object { $_.Group[0] })) {
        $m.Rec.num = $m.N; $m.Rec.total = $Lessons.Count
        [IO.File]::WriteAllText($m.RecPath, ($m.Rec | ConvertTo-Json -Depth 10 -Compress), $Utf8)
        if ($moves | Where-Object { $_.RecPath -eq $m.RecPath -and $_.File.Extension -eq '.md' }) {
            & $Python -I $Converter --lesson $m.RecPath --out $Out | Out-Null
        }
    }
    $renamed
}

# Exports one course. Returns a results row; sets $script:stopAll when Enter is pressed.
function Export-Course($Job) {
    $label = Get-CourseLabel $Job
    $wantPdf = $CourseFormat -in 'both', 'pdf'
    $wantMd = $CourseFormat -in 'both', 'markdown'
    $out = Get-CourseOut $Job
    $store = Get-StoreDir (Get-CourseStoreKey $Job)
    New-Item -ItemType Directory -Force $out, $store | Out-Null
    Write-Step ("Course: {0} / {1}  ({2})" -f $Job.RoadmapTitle, $Job.CourseFolder, $(switch ($CourseFormat) { 'pdf' { 'PDF' } 'markdown' { 'Markdown' } default { 'PDF + Markdown' } }))

    # lesson list: the first lesson's sidebar gives the true course order (the landing page may not)
    Open-Url "$Site/courses/$($Job.Course)"
    Use-CoursePage
    $lessons = @(Get-CourseLinks $Job.Course | Where-Object { $_ })
    if (-not $lessons) { Write-Host "  No lessons found." -ForegroundColor Red; return [pscustomobject]@{ List = $label; Questions = 0; Saved = 0; Failed = 0; Status = 'no lessons found' } }
    Open-Url "$Site$($lessons[0].href)"
    Use-CoursePage
    $null = Wait-Lesson
    $again = @(Get-CourseLinks $Job.Course 10 | Where-Object { $_ })
    if ($again) { $lessons = $again }
    $total = $lessons.Count
    $width = [Math]::Max(2, "$total".Length)
    $slugs = @($lessons | ForEach-Object { ($_.href -split '/')[-1] })
    [IO.File]::WriteAllText((Join-Path $store '_meta.json'), ([ordered]@{ section = 'course'; course = $Job.Course; total = $total; slugs = $slugs
        lessons = @($lessons | ForEach-Object { [ordered]@{ slug = ($_.href -split '/')[-1]; title = $_.title; href = $_.href } }) } | ConvertTo-Json -Depth 5), $Utf8)
    Write-Host "  $total lessons -> $out"
    $renamed = Repair-LessonNumbers $out $lessons $slugs $width $store
    $pdfs = Get-LessonPdfs $out
    $pdfMapPath = Join-Path $store '_meta_pdfs.json'          # lesson slug -> its PDF's file name
    $pdfMap = @{}
    if (Test-Path $pdfMapPath) {
        try { (Get-Content $pdfMapPath -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $pdfMap[$_.Name] = $_.Value } } catch {}
    }
    $savePdfMap = { [IO.File]::WriteAllText($pdfMapPath, ([pscustomobject]$pdfMap | ConvertTo-Json -Depth 3), $Utf8) }
    if ($renamed.Count) {
        foreach ($k in @($pdfMap.Keys)) { if ($renamed.ContainsKey([string]$pdfMap[$k])) { $pdfMap[$k] = $renamed[[string]$pdfMap[$k]] } }
        & $savePdfMap
    }

    $done = 0; $problems = @(); $gatedRun = 0
    for ($i = 0; $i -lt $total; $i++) {
        if (Test-EnterPressed) { $script:stopAll = $true; Write-Host '  Stopping (Enter pressed).' -ForegroundColor Yellow; break }
        $n = $i + 1; $l = $lessons[$i]; $slug = $slugs[$i]
        $num = $n.ToString().PadLeft($width, '0')
        $recPath = Join-Path $store "q_$slug.json"
        # PDF: 'done', 'print' (no PDF has this number), or 'check' (one has, under another title: open the page to see)
        $pdfState = 'done'
        if ($wantPdf) {
            $have = @($pdfs[$n])
            $known = $pdfMap[$slug]
            if ($known -and ($known -match '^(\d+) - ') -and [int]$Matches[1] -eq $n -and ($have | Where-Object { $_.Name -eq $known })) { $pdfState = 'done' }
            elseif (-not $have) { $pdfState = 'print' }
            elseif ($hit = Find-TitledPdf $have $l.title) { $pdfState = 'done'; $pdfMap[$slug] = $hit.Name; & $savePdfMap }
            else { $pdfState = 'check' }
        }
        $needRec = $wantMd -and -not (Test-Path $recPath)
        if ($pdfState -eq 'done' -and -not $needRec) { $done++; continue }
        try {
            Open-Url "$Site$($l.href)"
            Use-CoursePage
            $status = Wait-Lesson
            if ($status -eq 'ok') { Start-Sleep -Milliseconds 1500; $status = Wait-Lesson }     # guided lessons reload saved progress
            if ($status -ne 'ok') {
                $problems += "$n ($($status.ToUpper()))"
                Write-Host ("  {0} {1,-8} {2}" -f $num, $status.ToUpper(), $l.href) -ForegroundColor Yellow
                if ($status -eq 'gated') { $gatedRun++ } else { $gatedRun = 0 }
                if ($gatedRun -ge 3) { Write-Host '  Three lessons in a row show the paywall: check the sign-in in the browser, then run again.' -ForegroundColor Yellow; break }
                continue
            }
            $gatedRun = 0
            $conflict = $null
            if ($pdfState -eq 'check') {
                $h1 = Invoke-Js "((document.querySelector('h1') || {}).innerText || '').trim()"
                if ($hit = Find-TitledPdf $have $h1) { $pdfState = 'done'; $pdfMap[$slug] = $hit.Name; & $savePdfMap }
                else {
                    $conflict = $have[0].Name
                    $problems += "$n (CONFLICT)"
                    Write-Host ("  {0} CONFLICT {1}: '{2}' has this number but is another lesson; left alone" -f $num, $l.href, $conflict) -ForegroundColor Yellow
                }
                if (-not $needRec) { if ($pdfState -eq 'done') { $done++ }; continue }
            }
            $needPdf = $pdfState -eq 'print'
            $steps = @(Invoke-Js "JSON.stringify(__DICourse.steps())" | ConvertFrom-Json)
            $rec = [ordered]@{ section = 'course'; course = $Job.Course; num = $n; total = $total; slug = $slug; href = $l.href
                url = "$Site$($l.href)"; title = $l.title; capturedAt = (Get-Date).ToString('o') }
            if ($steps) {
                Invoke-Js 'window.__DISteps = []; true' | Out-Null
                $parts = @()
                for ($k = 0; $k -lt $steps.Count; $k++) {
                    Invoke-Js "__DICourse.clickStep($k)" | Out-Null
                    Start-Sleep -Milliseconds 1500
                    if ((Invoke-Js '__DICourse.reveal()') -gt 0) { Start-Sleep -Milliseconds 800 }
                    $cap = Invoke-Js '__DICourse.capture()'
                    if ($needPdf) { Invoke-Js "window.__DISteps.push(document.querySelector('main').innerHTML); true" | Out-Null }
                    $parts += [ordered]@{ label = $steps[$k]; html = $cap.html }
                    if ($cap.title) { $rec.title = $cap.title }
                    $rec.notes = $cap.notes
                }
                $rec.kind = 'guided'; $rec.steps = $parts
                if ($needPdf) { Invoke-Js '__DICourse.stackSteps(window.__DISteps)' | Out-Null; Start-Sleep -Milliseconds 800 }
            } else {
                if ((Invoke-Js '__DICourse.reveal()') -gt 0) { Start-Sleep -Milliseconds 800 }
                $cap = Invoke-Js '__DICourse.capture()'
                $rec.kind = 'article'; $rec.html = $cap.html
                if ($cap.title) { $rec.title = $cap.title }
            }
            $note = @()
            if ($needPdf) {
                Invoke-Js '__DICourse.scrollThrough()' -Await | Out-Null
                Start-Sleep -Milliseconds 800
                Invoke-Js '__DICourse.prepPrint(false)' | Out-Null
                Start-Sleep -Milliseconds 500
                $pdf = Join-Path $out "$num - $(Get-SafeTitle $rec.title).pdf"
                $kb = [Math]::Round((Save-LessonPdf $pdf) / 1KB)
                $pdfMap[$slug] = Split-Path $pdf -Leaf; & $savePdfMap
                $note += "PDF ${kb} KB" + $(if ($steps) { " ($($steps.Count) steps)" } else { '' })
            }
            if ($wantMd) {
                [IO.File]::WriteAllText($recPath, ($rec | ConvertTo-Json -Depth 10 -Compress), $Utf8)
                & $Python -I $Converter --lesson $recPath --out $out | Out-Null
                $note += 'Markdown'
            }
            if ($conflict) { $note += 'no PDF (CONFLICT)' } else { $done++ }
            Write-Host ("  {0} saved    {1}  [{2}]" -f $num, $rec.title, ($note -join ', '))
        } catch {
            $problems += "$n (ERROR)"
            Write-Host ("  {0} ERROR    {1}: {2}" -f $num, $l.href, $_.Exception.Message) -ForegroundColor Red
            try { Connect-Page } catch {}
        }
    }
    if ($wantMd) { Update-CourseMarkdown $Job $store }
    if ($problems) { Write-Host "  Not saved: $($problems -join ', '). Run again to retry them." -ForegroundColor Yellow }
    if ($problems -match 'CONFLICT') { Write-Host "  CONFLICT: those PDFs in $out have a lesson's number but a title that is no lesson of this course. Move them away (or delete them) to print those lessons." -ForegroundColor Yellow }
    $st = if ($script:stopAll) { 'stopped - run again to resume' } elseif ($problems) { 'some not saved - run again to retry' } else { 'complete' }
    [pscustomobject]@{ List = $label; Questions = $total; Saved = $done; Failed = $total - $done; Status = $st }
}
