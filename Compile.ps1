<#
.SYNOPSIS
    Builds WinAppKit.ps1, the single file that "irm | iex" downloads

.EXAMPLE
    .\Compile.ps1
    .\Compile.ps1 -Run
#>
param(
    [string]$GitHubUser = "TBD",
    [string]$Repository = "WinAppKit",
    [string]$Branch = "main",
    [switch]$Run
)

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

$sourceUrl = "https://raw.githubusercontent.com/$GitHubUser/$Repository/$Branch/WinAppKit.ps1"
# Includes the time so two builds on the same day can be told apart in the logs
$version = Get-Date -Format "yy.MM.dd.HHmm"
$output = Join-Path $PSScriptRoot "WinAppKit.ps1"

$parts = [System.Collections.Generic.List[string]]::new()
$parts.Add(((Get-Content -Path "scripts\start.ps1" -Raw) -replace '#\{version\}', $version -replace '#\{sourceurl\}', $sourceUrl))

Get-ChildItem -Path "functions" -Filter *.ps1 -File | Sort-Object Name | ForEach-Object {
    $parts.Add((Get-Content -Path $_.FullName -Raw))
}

# Configs are validated here so a JSON typo fails the build, not the technician's run
Get-ChildItem -Path "config" -Filter *.json -File | ForEach-Object {
    $json = Get-Content -Path $_.FullName -Raw
    $null = $json | ConvertFrom-Json
    $parts.Add("`$sync.configs.$($_.BaseName) = @'`r`n$json`r`n'@ | ConvertFrom-Json")
}

$xaml = Get-Content -Path "xaml\MainWindow.xaml" -Raw
$null = [xml]$xaml
$parts.Add("`$inputXML = @'`r`n$xaml`r`n'@")

$parts.Add((Get-Content -Path "scripts\main.ps1" -Raw))

# No BOM: irm | iex keeps it as part of the first token, so the header comment runs as commands.
# Without a BOM Windows PowerShell 5.1 misreads non-ASCII from disk, so the build must stay ASCII.
$content = $parts -join "`r`n"
if ($content -match '[^\x00-\x7F]') {
    throw "Build contains non-ASCII characters: '$($Matches[0])'. Use ASCII only."
}
[System.IO.File]::WriteAllText($output, $content, [System.Text.UTF8Encoding]::new($false))

$errors = $null
$null = [System.Management.Automation.Language.Parser]::ParseFile($output, [ref]$null, [ref]$errors)
if ($errors) {
    $errors | ForEach-Object { Write-Host "Parse error: $($_.Message) (line $($_.Extent.StartLineNumber))" -ForegroundColor Red }
    throw "Build produced an invalid script."
}

Write-Host "Built $output (version $version)" -ForegroundColor Green
Write-Host "Launch command: irm $sourceUrl | iex"

if ($Run) {
    & $output
}
