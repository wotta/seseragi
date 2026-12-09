<#
.SYNOPSIS
    Installs Seseragi for the current user from a folder made by build.ps1 or build.sh.

.DESCRIPTION
    Copies the app to %LOCALAPPDATA%\Programs\Seseragi, puts the `seseragi` command (in its bin
    folder) on your PATH, adds a Start menu shortcut and starts Seseragi. Run it again to update:
    a running Seseragi is closed first. Your sounds, checklist and settings live in
    %APPDATA%\Seseragi and are left alone. -Uninstall removes the app, the shortcut, the PATH entry
    and the "Start with Windows" entry, and also keeps your data.
#>
param(
    [string]$Source = $PSScriptRoot,
    [switch]$Uninstall,
    [switch]$NoLaunch
)
$ErrorActionPreference = 'Stop'

$target = Join-Path $env:LOCALAPPDATA 'Programs\Seseragi'
$bin = Join-Path $target 'bin'
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Seseragi.lnk'

function Stop-Seseragi {
    Get-Process -Name Seseragi -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($target, [StringComparison]::OrdinalIgnoreCase) } |
        ForEach-Object { $_.CloseMainWindow() | Out-Null; if (-not $_.WaitForExit(3000)) { $_.Kill() } }
}

function Set-UserPath([scriptblock]$Change) {
    $current = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($current -split ';' | Where-Object { $_ -and ($_.TrimEnd('\') -ne $bin.TrimEnd('\')) })
    $parts = & $Change $parts
    [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
}

if ($Uninstall) {
    Stop-Seseragi
    Remove-Item $target -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item $shortcut -Force -ErrorAction SilentlyContinue
    Set-UserPath { param($parts) $parts }
    Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'Seseragi' -ErrorAction SilentlyContinue
    Write-Host "Removed Seseragi. Your sounds and checklist are still in $env:APPDATA\Seseragi."
    return
}

$app = Join-Path $Source 'Seseragi.exe'
if (-not (Test-Path $app)) { throw "No Seseragi.exe in $Source. Build first: scripts\build.ps1" }

$runtimes = & dotnet --list-runtimes 2>$null
$selfContained = Test-Path (Join-Path $Source 'hostfxr.dll')
if (-not $selfContained -and -not ($runtimes -match 'Microsoft\.WindowsDesktop\.App 8\.')) {
    Write-Warning 'Seseragi needs the .NET 8 Desktop Runtime: winget install Microsoft.DotNet.DesktopRuntime.8'
}

Stop-Seseragi
New-Item -ItemType Directory -Force -Path $target | Out-Null
Copy-Item -Path (Join-Path $Source '*') -Destination $target -Recurse -Force -Exclude 'install.ps1'
Copy-Item -Path (Join-Path $Source 'install.ps1') -Destination $target -Force

# The `seseragi` command, in a folder of its own: next to Seseragi.exe it would lose to the app,
# since Windows names are case-insensitive.
Set-UserPath { param($parts) @($parts) + $bin }
$env:Path = "$env:Path;$bin"

$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($shortcut)
$link.TargetPath = Join-Path $target 'Seseragi.exe'
$link.WorkingDirectory = $target
$link.Description = 'Loop background sounds, with a focus timer'
$link.Save()

# Keep an installed Claude Code skill in step with this build.
$skill = Join-Path ($(if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' })) 'skills\seseragi\SKILL.md'
if (Test-Path $skill) { & (Join-Path $target 'SeseragiCli.exe') skill install | Out-Null }

Write-Host "Installed Seseragi in $target"
Write-Host "Open a new terminal to use: seseragi todo"
if (-not $NoLaunch) { Start-Process (Join-Path $target 'Seseragi.exe') -ArgumentList '--show' }
