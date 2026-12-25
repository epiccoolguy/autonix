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

if (-not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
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
# Half the RAM and logical processors, so Windows stays responsive while NixOS works.
$Computer = Get-CimInstance Win32_ComputerSystem
$MemoryGb = [math]::Floor($Computer.TotalPhysicalMemory * 0.5 / 1GB)
$Processors = [math]::Floor($Computer.NumberOfLogicalProcessors / 2)
$WslContent = "[wsl2]`nmemory=$($MemoryGb)GB`nprocessors=$Processors`nnetworkingMode=mirrored`n[experimental]`nsparseVhd=true`nautoMemoryReclaim=dropcache`n"
# Exits non-zero when no distro is installed yet, the fresh-install case.
$ExistingDistros = wsl.exe --list --quiet
$DistroExists = @($ExistingDistros | ForEach-Object { ($_ -replace "`0", '').Trim() }) -contains $Distro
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

function Invoke-Nixos([string]$Script, [string]$User = 'root') {
    # Base64, because Windows PowerShell 5.1 mangles embedded double quotes in native arguments.
    $Encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($Script -replace "`r", '')))
    wsl.exe -d $Distro -u $User --exec /run/current-system/sw/bin/bash -lc "source <(echo $Encoded | base64 -d)"
    if ($LASTEXITCODE) { throw "NixOS command failed: $Script" }
}

# The image predates our nix.settings, so the first build passes the flakes and cache settings itself.
$Rebuild = "--flake /etc/nixos#$HostName --option extra-experimental-features 'nix-command flakes' --option extra-substituters https://cache.numtide.com --option extra-trusted-public-keys niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
# /etc/nixos is nixos-rebuild's default flake location. The image's own /etc/nixos is kept aside, and
# a checkout from before the move (/etc/nix-darwin, on any branch) moves there with its uncommitted
# work. Reruns pick up fixes pushed since the first clone. Git runs as the checkout's owner, so its
# hooks and config never run as root, and only a master checkout is updated; anything else is left as is.
Invoke-Nixos @'
if [ ! -d /etc/nixos/.git ]; then
  if [ -e /etc/nixos ]; then mv --backup=numbered -T /etc/nixos /etc/nixos.before-autonix || exit 1; fi
  if [ -d /etc/nix-darwin/.git ]; then mv -T /etc/nix-darwin /etc/nixos || exit 1; fi
fi
owner=$(stat -c %U /etc/nixos 2>/dev/null || echo root)
git() { runuser -u "$owner" -- env HOME="$(getent passwd "$owner" | cut -d: -f6)" nix --extra-experimental-features 'nix-command flakes' shell nixpkgs#git -c git "$@"; }
if [ -d /etc/nixos/.git ]; then
  case "$(git -C /etc/nixos remote get-url origin)" in
    *[/:]epiccoolguy/autonix|*[/:]epiccoolguy/autonix.git) ;;
    *) echo '/etc/nixos is a checkout of another repo; move it aside and run this again.'; exit 1 ;;
  esac
  # Worktrees record absolute paths, and those inside the checkout moved with it. Every run
  # repairs them all, so an interrupted move is finished by the next one.
  set --
  while IFS= read -r w; do
    [ -d "$w" ] && set -- "$@" "$w"
  done < <(git -C /etc/nixos worktree list --porcelain | sed -n 's|^worktree /etc/nix-darwin/|worktree /etc/nixos/|; s|^worktree ||p' | tail -n +2)
  [ $# -eq 0 ] || git -C /etc/nixos worktree repair "$@" || exit 1
fi
if [ ! -d /etc/nixos/.git ]; then
  git clone https://github.com/epiccoolguy/autonix /etc/nixos
else
  branch=$(git -C /etc/nixos branch --show-current) || exit 1
  if [ "$branch" != master ]; then
    echo "Keeping /etc/nixos as is: it is on '$branch', not master."
  else
    git -C /etc/nixos fetch origin master || exit 1
    if git -C /etc/nixos merge-base --is-ancestor HEAD FETCH_HEAD; then
      git -C /etc/nixos merge --ff-only FETCH_HEAD || exit 1
    else
      echo 'Keeping /etc/nixos as is: it has commits that are not on origin/master.'
    fi
  fi
fi
'@
# NixOS-WSL changes the default user with `boot` and a restart, not `switch`.
# Silenced inside Linux: Windows PowerShell 5.1 turns redirected native stderr into a terminating error.
wsl.exe -d $Distro -u root --exec /run/current-system/sw/bin/sh -c '/run/current-system/sw/bin/id miguel >/dev/null 2>&1'
$FirstBuild = [bool]$LASTEXITCODE
if ($FirstBuild) {
    # miguel does not exist yet, so root builds, and Nix only opens a repo its caller owns.
    Invoke-Nixos "chown -R root:root /etc/nixos && nixos-rebuild boot $Rebuild"
    wsl.exe --terminate $Distro
    if ($LASTEXITCODE) { throw 'Failed to restart NixOS after the first build.' }
}
Invoke-Nixos 'chown -R miguel:users /etc/nixos'
# Nix refuses a flake repo owned by another user, so miguel evaluates it and sudo only activates.
Invoke-Nixos "nixos-rebuild switch --sudo $Rebuild" miguel
# WSL read the old default user from /etc/wsl.conf when this instance started; restart once more.
if ($FirstBuild) {
    wsl.exe --terminate $Distro
    if ($LASTEXITCODE) { throw 'Failed to restart NixOS after the first switch.' }
}

# 1Password's SSH agent serves \\.\pipe\openssh-ssh-agent, which WSL reaches for ssh to the mlzw nodes;
# Windows' own OpenSSH Authentication Agent would take that pipe if it ran.
if (Get-Service ssh-agent -ErrorAction SilentlyContinue) {
    Stop-Service ssh-agent
    Set-Service ssh-agent -StartupType Disabled
}
# Mirrored networking puts WSL behind the Hyper-V firewall, which blocks inbound traffic from the LAN.
# Only ssh, and only from private ranges (the hp LAN and VPN): dev servers and docker-published ports
# stay off the network, and browser checks use the desktop's own Chrome on localhost.
if (-not (Get-NetFirewallHyperVRule -Name 'autonix-ssh' -ErrorAction SilentlyContinue)) {
    New-NetFirewallHyperVRule -Name 'autonix-ssh' -DisplayName 'autonix: ssh from private networks to WSL' -Direction Inbound -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' -Protocol TCP -LocalPorts 22 -RemoteAddresses '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16' -Action Allow | Out-Null
}
# The earlier rule admitted every port; remove it once ssh has its own.
if (Get-NetFirewallHyperVRule -Name 'autonix-lan' -ErrorAction SilentlyContinue) {
    Remove-NetFirewallHyperVRule -Name 'autonix-lan'
}
# WSL stops once its last process exits; this keeps it (sshd, agent sessions) up from boot.
$Action = New-ScheduledTaskAction -Execute 'wsl.exe' -Argument "-d $Distro --exec /run/current-system/sw/bin/sleep infinity"
$Trigger = New-ScheduledTaskTrigger -AtStartup
$Principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType S4U
$Settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName 'autonix-wsl' -Action $Action -Trigger $Trigger -Principal $Principal -Settings $Settings -Force | Out-Null
if ((Get-ScheduledTask -TaskName 'autonix-wsl').State -ne 'Running') { Start-ScheduledTask -TaskName 'autonix-wsl' }
Write-Host "Next: open 'wsl -d NixOS', run switch-windows, then sign in: gh auth login, claude, codex, agy, vibe."
