# A working Python launcher for this Windows project (the Store alias is not Python).
param([Parameter(ValueFromRemainingArguments=$true)][string[]]$ProjectArguments)
$ErrorActionPreference = 'Stop'
$projectPython = Join-Path $env:USERPROFILE '.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe'
if ($env:FINAL_PROJECT_PYTHON) { $projectPython = $env:FINAL_PROJECT_PYTHON }
if (-not (Test-Path -LiteralPath $projectPython)) {
    throw 'Set FINAL_PROJECT_PYTHON to a Python executable with numpy and matplotlib installed.'
}
if ($ProjectArguments.Count -eq 0) { throw 'Usage: .\run.ps1 build --sim | part1 --help | verify' }
$entry = $ProjectArguments[0]
if ($entry -notin @('build','part1','verify')) { throw 'Entry must be build, part1, or verify.' }
$tail = @()
if ($ProjectArguments.Count -gt 1) { $tail = $ProjectArguments[1..($ProjectArguments.Count-1)] }
Push-Location $PSScriptRoot
try {
    & $projectPython (Join-Path $PSScriptRoot ($entry + '.py')) @tail
    if ($LASTEXITCODE -ne 0) { throw "Project command exited $LASTEXITCODE" }
} finally { Pop-Location }
