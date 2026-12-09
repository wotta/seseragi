<#
.SYNOPSIS
    Builds Seseragi for Windows into apps\windows\dist\Seseragi, and with -Install installs it.

.PARAMETER SelfContained
    Bundles the .NET runtime (bigger, but runs without the .NET 8 Desktop Runtime installed).
#>
param([switch]$Install, [switch]$SelfContained)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$out = Join-Path $root 'dist\Seseragi'
$contained = if ($SelfContained) { 'true' } else { 'false' }

Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue
dotnet publish (Join-Path $root 'src\Seseragi') -c Release -r win-x64 --self-contained $contained -o $out
if ($LASTEXITCODE) { exit $LASTEXITCODE }
dotnet publish (Join-Path $root 'src\Seseragi.Cli') -c Release -r win-x64 --self-contained $contained -o (Join-Path $out 'bin')
if ($LASTEXITCODE) { exit $LASTEXITCODE }
Copy-Item (Join-Path $PSScriptRoot 'install.ps1') $out
Get-ChildItem $out -Recurse -Filter *.pdb | Remove-Item

Write-Host "Built $out"
if ($Install) { & (Join-Path $out 'install.ps1') }
