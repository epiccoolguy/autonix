# Run by switch-windows: points each tool's `current` at its pinned version and sets the user environment.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Root = "$env:USERPROFILE\.local\share\autonix"

foreach ($Tool in Get-ChildItem $Root -Directory) {
    $Target = Join-Path $Tool.FullName (Get-Content "$($Tool.FullName)\version")
    $Current = Join-Path $Tool.FullName 'current'
    if (Test-Path $Current) {
        if ((Get-Item $Current).Target -eq $Target) { continue }
        # Deletes the junction only; Remove-Item in PowerShell 5.1 can follow it.
        [IO.Directory]::Delete($Current)
    }
    New-Item -ItemType Junction -Path $Current -Target $Target | Out-Null
}

# Writing a variable broadcasts to every window, so only write changes.
function Set-UserVariable([string]$Name, [string]$Value) {
    if ([Environment]::GetEnvironmentVariable($Name, 'User') -cne $Value) {
        [Environment]::SetEnvironmentVariable($Name, $Value, 'User')
    }
}

$Managed = @("$env:USERPROFILE\.local\bin") + @('claude', 'codex\bin', 'agy', 'uv', 'gh\bin', 'git\cmd' | ForEach-Object {
    $Tool, $Bin = $_ -split '\\', 2
    (Join-Path "$Root\$Tool\current" $Bin).TrimEnd('\')
})
# Read unexpanded and written back as REG_EXPAND_SZ, so entries such as %USERPROFILE%\... survive.
$Key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
$Old = [string]$Key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
$New = ($Managed + @($Old -split ';' | Where-Object { $_ -and $Managed -notcontains $_ })) -join ';'
if ($Old -cne $New) { $Key.SetValue('Path', $New, 'ExpandString') }

# The Nix wrappers set these on NixOS: lock.json decides the versions.
Set-UserVariable 'DISABLE_AUTOUPDATER' '1'
Set-UserVariable 'AGY_CLI_DISABLE_AUTO_UPDATE' 'true'
# Written last, and always when PATH changed: this broadcast is what makes new windows see it.
if ($Old -cne $New) { [Environment]::SetEnvironmentVariable('AUTONIX_PATH_SET', (Get-Date -Format o), 'User') }
