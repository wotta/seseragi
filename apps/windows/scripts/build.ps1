<#
.SYNOPSIS
    Builds Seseragi for Windows into apps\windows\dist\Seseragi.

.PARAMETER SelfContained
    Bundles the .NET runtime: bigger, but runs without the .NET 8 Desktop Runtime installed.
    Release installers are built this way.
.PARAMETER Installer
    Also builds the setup program with NSIS (winget install NSIS.NSIS) into
    dist\Seseragi-Setup-<version>.exe. Implies -SelfContained.
.PARAMETER Install
    Installs the build for the current user with install.ps1 (no installer needed).
.PARAMETER Version
    The version to stamp on the app and installer, such as 0.3.0. Defaults to Directory.Build.props.
#>
param([switch]$Install, [switch]$SelfContained, [switch]$Installer, [string]$Version)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$dist = Join-Path $root 'dist'
$out = Join-Path $dist 'Seseragi'
if ($Installer) { $SelfContained = $true }
if (-not $Version) { $Version = ([xml](Get-Content (Join-Path $root 'Directory.Build.props'))).Project.PropertyGroup.Version }
$contained = if ($SelfContained) { 'true' } else { 'false' }
$common = @('-c', 'Release', '-r', 'win-x64', '--self-contained', $contained, "-p:Version=$Version", '--nologo')

# All of dist, so a setup or zip from an earlier build is never mistaken for this one.
Remove-Item $dist -Recurse -Force -ErrorAction SilentlyContinue
# Both programs go in one folder, so a bundled runtime is shared rather than shipped twice.
dotnet publish (Join-Path $root 'src\Seseragi') @common -o $out
if ($LASTEXITCODE) { exit $LASTEXITCODE }
dotnet publish (Join-Path $root 'src\Seseragi.Cli') @common -o $out
if ($LASTEXITCODE) { exit $LASTEXITCODE }
New-Item -ItemType Directory -Force (Join-Path $out 'bin') | Out-Null
Copy-Item (Join-Path $root 'src\Seseragi.Cli\launchers\*') (Join-Path $out 'bin')
Copy-Item (Join-Path $PSScriptRoot 'install.ps1') $out
Get-ChildItem $out -Recurse -Filter *.pdb | Remove-Item
Write-Host "Built $out ($Version)"

if ($Installer) {
    $makensis = @(
        (Get-Command makensis.exe -ErrorAction SilentlyContinue).Source,
        "${env:ProgramFiles(x86)}\NSIS\makensis.exe",
        "$env:ProgramFiles\NSIS\makensis.exe"
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if (-not $makensis) { throw 'NSIS not found. Install it with: winget install NSIS.NSIS' }
    # Windows' version fields only take numbers: 0.3.0-dev.5 is 0.3.0 there.
    $numeric = ($Version -split '[-+]')[0]
    $setup = Join-Path $dist "Seseragi-Setup-$Version.exe"
    & $makensis -V2 "-DVERSION=$Version" "-DNUMERIC_VERSION=$numeric" "-DSOURCE_DIR=$out" "-DOUT_FILE=$setup" (Join-Path $root 'installer\Seseragi.nsi')
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    Write-Host "Built $setup"
}

if ($Install) { & (Join-Path $out 'install.ps1') }
