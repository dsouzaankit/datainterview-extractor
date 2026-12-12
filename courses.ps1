<#
  courses.ps1 - Roadmap courses: every lesson of a course as PDF and/or Markdown.
  Dot-sourced by run.ps1 (uses its browser connection: Open-Url, Invoke-Js, Invoke-Cdp; and its settings).

  Output (same layout as before the merge):
      <root>\Roadmaps\<roadmap folder>\<NN course>\NN - Lesson title.pdf
      <root>\Roadmaps\<roadmap folder>\<NN course>\NN - Lesson title.md
      <root>\Roadmaps\<roadmap folder>\<NN course>\_index.md            (every lesson, with links)
  Records (for Markdown, resuming and -Rebuild): extraction_script\data\course_<course>\q_<lesson>.json
  A lesson is skipped when what was asked for already exists: its PDF (any "NN - *.pdf" with its number)
  and/or its record. Guided lessons (SQL, Polars, Spark) are opened step by step: every step goes into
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

function Get-LessonPdf([string]$Out, [int]$Num, [int]$Width) {
    Get-ChildItem -LiteralPath $Out -Filter ("{0} - *.pdf" -f $Num.ToString().PadLeft($Width, '0')) -ErrorAction SilentlyContinue | Select-Object -First 1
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
    $lessons = @(Invoke-Js "JSON.stringify(__DICourse.links('$($Job.Course)'))" | ConvertFrom-Json)
    if (-not $lessons) { Write-Host "  No lessons found." -ForegroundColor Red; return [pscustomobject]@{ List = $label; Questions = 0; Saved = 0; Failed = 0; Status = 'no lessons found' } }
    Open-Url "$Site$($lessons[0].href)"
    Use-CoursePage
    $null = Wait-Lesson
    $again = @(Invoke-Js "JSON.stringify(__DICourse.links('$($Job.Course)'))" | ConvertFrom-Json)
    if ($again) { $lessons = $again }
    $total = $lessons.Count
    $width = [Math]::Max(2, "$total".Length)
    $slugs = @($lessons | ForEach-Object { ($_.href -split '/')[-1] })
    [IO.File]::WriteAllText((Join-Path $store '_meta.json'), ([ordered]@{ section = 'course'; course = $Job.Course; total = $total; slugs = $slugs
        lessons = @($lessons | ForEach-Object { [ordered]@{ slug = ($_.href -split '/')[-1]; title = $_.title; href = $_.href } }) } | ConvertTo-Json -Depth 5), $Utf8)
    Write-Host "  $total lessons -> $out"

    $done = 0; $problems = @(); $gatedRun = 0
    for ($i = 0; $i -lt $total; $i++) {
        if (Test-EnterPressed) { $script:stopAll = $true; Write-Host '  Stopping (Enter pressed).' -ForegroundColor Yellow; break }
        $n = $i + 1; $l = $lessons[$i]; $slug = $slugs[$i]
        $num = $n.ToString().PadLeft($width, '0')
        $recPath = Join-Path $store "q_$slug.json"
        $needPdf = $wantPdf -and -not (Get-LessonPdf $out $n $width)
        $needRec = $wantMd -and -not (Test-Path $recPath)
        if (-not ($needPdf -or $needRec)) { $done++; continue }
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
                $safe = (($rec.title -replace '[<>:"/\\|?*\x00-\x1f]', ' -') -replace '\s+', ' ').Trim()
                if ($safe.Length -gt 120) { $safe = $safe.Substring(0, 120).Trim() }
                if (-not $safe) { $safe = 'lesson' }
                $pdf = Join-Path $out "$num - $safe.pdf"
                $kb = [Math]::Round((Save-LessonPdf $pdf) / 1KB)
                $note += "PDF ${kb} KB" + $(if ($steps) { " ($($steps.Count) steps)" } else { '' })
            }
            if ($wantMd) {
                [IO.File]::WriteAllText($recPath, ($rec | ConvertTo-Json -Depth 10 -Compress), $Utf8)
                & $Python -I $Converter --lesson $recPath --out $out | Out-Null
                $note += 'Markdown'
            }
            $done++
            Write-Host ("  {0} saved    {1}  [{2}]" -f $num, $rec.title, ($note -join ', '))
        } catch {
            $problems += "$n (ERROR)"
            Write-Host ("  {0} ERROR    {1}: {2}" -f $num, $l.href, $_.Exception.Message) -ForegroundColor Red
            try { Connect-Page } catch {}
        }
    }
    if ($wantMd) { Update-CourseMarkdown $Job $store }
    if ($problems) { Write-Host "  Not saved: $($problems -join ', '). Run again to retry them." -ForegroundColor Yellow }
    $st = if ($script:stopAll) { 'stopped - run again to resume' } elseif ($problems) { 'some not saved - run again to retry' } else { 'complete' }
    [pscustomobject]@{ List = $label; Questions = $total; Saved = $done; Failed = $total - $done; Status = $st }
}
