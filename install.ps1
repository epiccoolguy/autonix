# Bootstraps Miguels-Desktop: WSL with NixOS-WSL, configured by this flake. Safe to re-run.
# irm https://raw.githubusercontent.com/epiccoolguy/autonix/HEAD/install.ps1 | iex
$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 downloads many times slower while drawing a progress bar.
$ProgressPreference = 'SilentlyContinue'
$HostName = 'Miguels-Desktop'
$Distro = 'NixOS'
$NixosWslVersion = '2611.7.3'
$NixosWslSha256 = 'f82eb19021d8c5811a485691a41285565f3e901a7446ba4696d79492e86e72c9'
$Raw = 'https://raw.githubusercontent.com/epiccoolguy/autonix/HEAD'
$env:WSL_UTF8 = '1'

# The 1Password CLI (op.exe, for `op` in WSL) is a per-user package that an elevated winget
# may not install (APPINSTALLER_CLI_ERROR_ADMIN_CONTEXT_ACTION_PROHIBITED), so it goes first.
$OpExe = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\op.exe'
$IsAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $IsAdmin) {
    # Optional: a failure must not block WSL and NixOS; the elevated run repeats the hint at the end.
    if (-not (Test-Path $OpExe)) {
        try { winget install -e --id AgileBits.1Password.CLI --accept-source-agreements --accept-package-agreements --disable-interactivity } catch { Write-Host $_ }
        if (-not (Test-Path $OpExe)) { Write-Host '1Password CLI not installed; continuing without it.' }
    }
    Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-NoExit','-Command',"irm $Raw/install.ps1 | iex"
    return
}

$RebootNeeded = $false
if ($env:COMPUTERNAME -ine $HostName) {
    Rename-Computer -NewName $HostName -Force
    $RebootNeeded = $true
}

$Feature = Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform
# Not `wsl.exe --version`: without WSL that runs Windows' stub, which prompts to install it.
# MSI installs put the real wsl.exe under Program Files; older Store installs live in WindowsApps.
# Only this user's registration counts: staged packages and other accounts' installs aren't listed.
$WslInstalled = (Test-Path "$env:ProgramFiles\WSL\wsl.exe") -or [bool](Get-AppxPackage -Name MicrosoftCorporationII.WindowsSubsystemForLinux -ErrorAction SilentlyContinue)
if ($Feature.State -ne 'Enabled' -or -not $WslInstalled) {
    wsl.exe --install --no-distribution
    if ($LASTEXITCODE) { throw 'WSL installation failed.' }
    $RebootNeeded = $true
} else {
    wsl.exe --update
    if ($LASTEXITCODE) { throw 'WSL update failed.' }
}
if ($RebootNeeded) { Write-Host 'Reboot, then run the same command again.'; return }

# Once a hypervisor runs, Windows reports firmware virtualization as off, so check both.
if (-not (Get-CimInstance Win32_ComputerSystem).HypervisorPresent -and -not (Get-CimInstance Win32_Processor | Select-Object -First 1).VirtualizationFirmwareEnabled) {
    throw 'CPU virtualization is off: enable SVM Mode (AMD) or Intel VT-x in the BIOS/UEFI, then run the same command again.'
}

powercfg /change standby-timeout-ac 0
if ($LASTEXITCODE) { throw 'Failed to disable AC sleep.' }
$WingetConfig = Join-Path $env:TEMP 'autonix-configuration.winget'
Invoke-WebRequest "$Raw/windows/configuration.winget" -OutFile $WingetConfig
# Off by default on newer winget builds and unknown to older ones, so its exit code doesn't matter.
# Enabling can update winget itself, after which applying only works in a new run.
try { winget configure --enable } catch { Write-Host "winget configure --enable: $_" }
winget configure --file $WingetConfig --accept-configuration-agreements --disable-interactivity
if ($LASTEXITCODE) { throw 'WinGet configuration failed; run the same command again.' }

$WslConfig = Join-Path $env:USERPROFILE '.wslconfig'
$MemoryGb = [math]::Floor(((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory * 0.75) / 1GB)
$WslContent = "[wsl2]`nmemory=$($MemoryGb)GB`nnetworkingMode=mirrored`n[experimental]`nsparseVhd=true`n"
# Exits non-zero when no distro is installed yet, the fresh-install case.
$ExistingDistros = wsl.exe --list --quiet
$DistroExists = (($ExistingDistros -replace "`0", '').Trim() -split "`r?`n") -contains $Distro
if (-not (Test-Path $WslConfig) -or [IO.File]::ReadAllText($WslConfig) -cne $WslContent) {
    [IO.File]::WriteAllText($WslConfig, $WslContent, [Text.UTF8Encoding]::new($false))
    if ($DistroExists) { Write-Host "Run 'wsl --shutdown; Start-ScheduledTask autonix-wsl' to apply the new .wslconfig." }
}

if (-not $DistroExists) {
    $Image = Join-Path $env:TEMP 'nixos.wsl'
    Invoke-WebRequest "https://github.com/nix-community/NixOS-WSL/releases/download/$NixosWslVersion/nixos.wsl" -OutFile $Image
    if ((Get-FileHash $Image -Algorithm SHA256).Hash -ine $NixosWslSha256) { throw 'NixOS-WSL SHA256 mismatch.' }
    wsl.exe --install --from-file $Image --name $Distro --no-launch
    if ($LASTEXITCODE) { throw 'NixOS-WSL installation failed.' }
}

function Invoke-Nixos([string]$Script) {
    wsl.exe -d $Distro -u root --exec /run/current-system/sw/bin/bash -lc $Script
    if ($LASTEXITCODE) { throw "NixOS command failed: $Script" }
}

# The image predates our nix.settings, so the first build passes the flakes and cache settings itself.
$Rebuild = "--flake /etc/nix-darwin#$HostName --option extra-experimental-features 'nix-command flakes' --option extra-substituters https://cache.numtide.com --option extra-trusted-public-keys niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
Invoke-Nixos "[ -d /etc/nix-darwin/.git ] || nix --extra-experimental-features 'nix-command flakes' shell nixpkgs#git -c git clone https://github.com/epiccoolguy/autonix /etc/nix-darwin"
# NixOS-WSL changes the default user with `boot` and a restart, not `switch`.
# Silenced inside Linux: Windows PowerShell 5.1 turns redirected native stderr into a terminating error.
wsl.exe -d $Distro -u root --exec /run/current-system/sw/bin/sh -c 'id miguel >/dev/null 2>&1'
$FirstBuild = [bool]$LASTEXITCODE
if ($FirstBuild) {
    Invoke-Nixos "nixos-rebuild boot $Rebuild"
    wsl.exe --terminate $Distro
    if ($LASTEXITCODE) { throw 'Failed to restart NixOS after the first build.' }
}
Invoke-Nixos "chown -R miguel:users /etc/nix-darwin && nixos-rebuild switch $Rebuild"
# WSL read the old default user from /etc/wsl.conf when this instance started; restart once more.
if ($FirstBuild) {
    wsl.exe --terminate $Distro
    if ($LASTEXITCODE) { throw 'Failed to restart NixOS after the first switch.' }
}

# Mirrored networking puts WSL behind the Hyper-V firewall, which blocks inbound ssh from the LAN.
# Private ranges only: the hp LAN and VPN, never a public network.
if (-not (Get-NetFirewallHyperVRule -Name 'autonix-lan' -ErrorAction SilentlyContinue)) {
    New-NetFirewallHyperVRule -Name 'autonix-lan' -DisplayName 'autonix: private networks to WSL' -Direction Inbound -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' -RemoteAddresses '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16' -Action Allow | Out-Null
}
# WSL stops once its last process exits; this keeps it (sshd, agent sessions) up from boot.
$Action = New-ScheduledTaskAction -Execute 'wsl.exe' -Argument "-d $Distro --exec /run/current-system/sw/bin/sleep infinity"
$Trigger = New-ScheduledTaskTrigger -AtStartup
$Principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType S4U
$Settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName 'autonix-wsl' -Action $Action -Trigger $Trigger -Principal $Principal -Settings $Settings -Force | Out-Null
if ((Get-ScheduledTask -TaskName 'autonix-wsl').State -ne 'Running') { Start-ScheduledTask -TaskName 'autonix-wsl' }
if (-not (Test-Path $OpExe)) { Write-Host 'Run the same command from a non-admin PowerShell to also install the 1Password CLI.' }
Write-Host "Next: open 'wsl -d NixOS', then sign in: gh auth login, claude, codex, agy, vibe."
