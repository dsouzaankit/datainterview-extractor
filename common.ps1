<#
  common.ps1 - helpers shared by run.ps1, config.ps1, cleanup.ps1 and cleanup_all.ps1 (dot-sourced by each).
#>

$DefaultOutRoot = Split-Path $PSScriptRoot -Parent      # the folder holding extraction_script, Questions, Coding and Roadmaps
$ConfigJsonPath = Join-Path $PSScriptRoot 'config.json'

# Marks on what build_markdown.py writes: cleanup.ps1 and cleanup_all.ps1 remove only what carries them
$GenMarker  = 'build_markdown.py -->'      # matches the old (_tools/...) and new (extraction_script/...) marks
$FolderMark = '.datainterview-extract'
# Run folders are named by their start time (2026-12-13_101458); the newest complete copy of a list also has
# the suffix _complete, on its folder and its index (<stamp>_complete\, <stamp>_complete.md).
$RunNameRe  = '^\d{4}-\d\d-\d\d_\d{4}(\d\d)?(_complete)?$'
function Get-RunBase([string]$Name) { $Name -replace '_complete$', '' }

# True when there is a real console to read keys from
function Test-Interactive { try { -not [Console]::IsInputRedirected } catch { $false } }

# The path to python (or the py launcher), or $null
function Find-Python {
    foreach ($c in 'python', 'py') {
        $cmd = Get-Command $c -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    $null
}

# playlist slug from a slug or a playlist address
function Get-PlaylistSlug([string]$s) { (($s.Trim() -replace '^.*/playlist/', '') -replace '[/?#].*$', '').ToLower() }

# A folder as typed: quotes, %VARS% and ~ are allowed; relative paths are taken from $DefaultOutRoot.
function Resolve-OutDir([string]$Path) {
    $p = [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"'))
    if ($p -eq '~' -or $p.StartsWith('~\') -or $p.StartsWith('~/')) { $p = $env:USERPROFILE + $p.Substring(1) }
    if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $DefaultOutRoot $p }
    $full = [IO.Path]::GetFullPath($p)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }   # keep "K:\" as is
    $full
}

# A JSON file as an object
function Read-JsonFile([string]$Path) { Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json }

# A scratch file in %TEMP% for build_markdown.py's input: datainterview_<name>.json (cleanup_all.ps1 removes them)
function Get-TempJson([string]$Name) { Join-Path ([IO.Path]::GetTempPath()) "datainterview_$Name.json" }

# config.json as an object, or $null when there is none (or it cannot be read)
function Read-ConfigFile {
    if (Test-Path $ConfigJsonPath) { try { return (Read-JsonFile $ConfigJsonPath) } catch {} }
    $null
}

# The output root saved in a config ($Cfg: config.json read), resolved; '' when it has none.
# Older configs saved OutDir = the Questions folder itself.
function Get-ConfigOutRoot($Cfg) {
    if (-not $Cfg) { return '' }
    if ($Cfg.OutRoot) { return Resolve-OutDir ([string]$Cfg.OutRoot) }
    if ($Cfg.OutDir) {
        $p = Resolve-OutDir ([string]$Cfg.OutDir)
        if ((Split-Path $p -Leaf) -ieq 'Questions') { $p = Split-Path $p -Parent }
        return $p
    }
    ''
}
