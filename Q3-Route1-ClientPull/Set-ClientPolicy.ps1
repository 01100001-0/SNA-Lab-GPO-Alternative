<#
.SYNOPSIS
    SNA Lab - GPO Alternative Route 1 (Client Pull) - corporate client policy.

.DESCRIPTION
    This file lives on GitHub. Every client runs the SNA-Lab-PolicyAgent task, which pulls this
    file from the raw GitHub URL every minute and executes it when it changes.

      (a) Downloads and applies the corporate desktop wallpaper
      (b) Provisions local user accounts (LabAdmin, LabUser) and assigns local groups
      (c) Enforces local account policies (password and lockout)

    To push a new policy to all clients: edit the POLICY SETTINGS block on GitHub and commit.
    Must run as Administrator (the agent runs it as SYSTEM).
#>
[CmdletBinding()]
param()

# ============================ POLICY SETTINGS ============================
$PolicyVersion = '1.0'
$RepoRawBase   = 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q3-Route1-ClientPull'
$WallpaperUrl  = "$RepoRawBase/assets/wallpaper-v$PolicyVersion.jpg"

$LabPassword   = 'SnaLab@2026!'     # lab-only password (the repository is public)
$LocalAccounts = @(
    # Group SIDs are language-independent: 544 = Administrators, 555 = Remote Desktop Users, 545 = Users
    @{ Name = 'LabAdmin'; FullName = 'SNA Lab Administrator'; GroupSids = @('S-1-5-32-544', 'S-1-5-32-555') }
    @{ Name = 'LabUser';  FullName = 'SNA Lab Standard User'; GroupSids = @('S-1-5-32-545') }
)

$AccountPolicy = [ordered]@{
    MinPasswordLength  = 8
    MaxPasswordAgeDays = 90
    MinPasswordAgeDays = 1
    PasswordHistory    = 5
    LockoutThreshold   = 5
    LockoutDurationMin = 15
    LockoutWindowMin   = 15
    PasswordComplexity = 1
}
# =========================================================================

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Set-ClientPolicy.ps1 must run as Administrator.' -ForegroundColor Red
    exit 1
}
$IsSystem  = $identity.IsSystem
$Root      = Join-Path $env:ProgramData 'SNAPolicy'
$LogFile   = Join-Path $Root 'logs\policy.log'
$StateFile = Join-Path $Root 'state.json'
New-Item -ItemType Directory -Path (Join-Path $Root 'logs'), (Join-Path $Root 'wallpaper') -Force | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Results = New-Object System.Collections.Generic.List[object]

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '{0} [{1}] [v{2}] {3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $PolicyVersion, $Message
    Add-Content -Path $LogFile -Value $line
    $color = @{ INFO = 'Gray'; OK = 'Green'; WARN = 'Yellow'; FAIL = 'Red' }[$Level]
    Write-Host $line -ForegroundColor $color
}

function Add-Result {
    param([string]$Area, [string]$Item, [string]$Status, [string]$Detail)
    $Results.Add([pscustomobject]@{ Area = $Area; Item = $Item; Status = $Status; Detail = $Detail })
    Write-Log "$Area / $Item : $Detail" $Status
}

function Set-DesktopWallpaper {
    param([string]$Path)
    if (-not ('SnaWallpaper' -as [type])) {
        Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class SnaWallpaper {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
}
'@
    }
    Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value '10'   # 10 = Fill
    Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value '0'
    # 0x14 = SPI_SETDESKWALLPAPER, 0x03 = update user profile + broadcast change
    if (-not [SnaWallpaper]::SystemParametersInfo(0x14, 0, $Path, 0x03)) { throw "SystemParametersInfo failed for $Path" }
}

# ---------------------------------------------------------------- (a) Wallpaper
function Invoke-WallpaperPolicy {
    $file = Join-Path $Root "wallpaper\wallpaper-v$PolicyVersion.jpg"
    Invoke-WebRequest -Uri $WallpaperUrl -OutFile $file -UseBasicParsing
    Set-Content -Path (Join-Path $Root 'wallpaper\current.txt') -Value $file
    if ($IsSystem) {
        # SYSTEM has no desktop: the user-context task paints the logged-on user's wallpaper
        Start-ScheduledTask -TaskName 'SNA-Lab-WallpaperApply'
        Add-Result 'Wallpaper' "v$PolicyVersion" 'OK' "Downloaded $file; applied in user session by task SNA-Lab-WallpaperApply"
    } else {
        Set-DesktopWallpaper -Path $file
        Add-Result 'Wallpaper' "v$PolicyVersion" 'OK' "Downloaded and applied $file"
    }
}

# ---------------------------------------------------------------- (b) Local accounts + groups
function Invoke-AccountPolicy {
    $securePassword = ConvertTo-SecureString $LabPassword -AsPlainText -Force
    foreach ($account in $LocalAccounts) {
        if (Get-LocalUser -Name $account.Name -ErrorAction SilentlyContinue) {
            Enable-LocalUser -Name $account.Name
            $action = 'already present (enabled)'
        } else {
            New-LocalUser -Name $account.Name -Password $securePassword -FullName $account.FullName `
                -Description "Provisioned by GitHub policy v$PolicyVersion (Route 1)" -AccountNeverExpires | Out-Null
            $action = 'created'
        }
        $groupNames = foreach ($sid in $account.GroupSids) {
            try {
                Add-LocalGroupMember -SID $sid -Member $account.Name -ErrorAction Stop
            } catch {
                if ($_.FullyQualifiedErrorId -notlike 'MemberExists*') { throw }
            }
            (New-Object Security.Principal.SecurityIdentifier($sid)).Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
        }
        Add-Result 'Local account' $account.Name 'OK' ("$action; member of: " + ($groupNames -join ', '))
    }
}

# ---------------------------------------------------------------- (c) Local account policy
function Invoke-NetAccounts {
    param([string]$Argument)
    $ErrorActionPreference = 'Continue'   # net.exe writes errors to stderr; keep them as text
    $output = & net.exe accounts $Argument 2>&1
    return @{ Ok = ($LASTEXITCODE -eq 0); Output = ($output -join ' ') }
}

function Invoke-LocalSecurityPolicy {
    $p = $AccountPolicy
    foreach ($arg in "/minpwlen:$($p.MinPasswordLength)", "/maxpwage:$($p.MaxPasswordAgeDays)",
                     "/minpwage:$($p.MinPasswordAgeDays)", "/uniquepw:$($p.PasswordHistory)",
                     "/lockoutthreshold:$($p.LockoutThreshold)") {
        $r = Invoke-NetAccounts $arg
        if (-not $r.Ok) { throw "net accounts $arg failed: $($r.Output)" }
    }
    # Windows requires observation window <= lockout duration, so the order depends on current values
    $r = Invoke-NetAccounts "/lockoutwindow:$($p.LockoutWindowMin)"
    if ($r.Ok) {
        $r = Invoke-NetAccounts "/lockoutduration:$($p.LockoutDurationMin)"
        if (-not $r.Ok) { throw "net accounts /lockoutduration failed: $($r.Output)" }
    } else {
        $r = Invoke-NetAccounts "/lockoutduration:$($p.LockoutDurationMin)"
        if (-not $r.Ok) { throw "net accounts /lockoutduration failed: $($r.Output)" }
        $r = Invoke-NetAccounts "/lockoutwindow:$($p.LockoutWindowMin)"
        if (-not $r.Ok) { throw "net accounts /lockoutwindow failed: $($r.Output)" }
    }
    Add-Result 'Account policy' 'Password + lockout' 'OK' ("MinLen={0} MaxAge={1}d MinAge={2}d History={3} Lockout={4} attempts / {5} min (window {6} min)" -f `
        $p.MinPasswordLength, $p.MaxPasswordAgeDays, $p.MinPasswordAgeDays, $p.PasswordHistory, $p.LockoutThreshold, $p.LockoutDurationMin, $p.LockoutWindowMin)

    # Password complexity is not exposed by "net accounts"; it is set through secedit
    $cfg = Join-Path $env:TEMP 'sna-secpol.inf'
    $db  = Join-Path $env:TEMP 'sna-secpol.sdb'
    & secedit.exe /export /cfg $cfg /areas SECURITYPOLICY /quiet | Out-Null
    (Get-Content $cfg) -replace '^PasswordComplexity\s*=\s*\d+', "PasswordComplexity = $($p.PasswordComplexity)" |
        Set-Content -Path $cfg -Encoding Unicode
    & secedit.exe /configure /db $db /cfg $cfg /areas SECURITYPOLICY /quiet | Out-Null
    & secedit.exe /export /cfg $cfg /areas SECURITYPOLICY /quiet | Out-Null
    $match   = Select-String -Path $cfg -Pattern '^PasswordComplexity\s*=\s*(\d+)' | Select-Object -First 1
    $applied = if ($match) { $match.Matches[0].Groups[1].Value } else { 'not found' }
    Remove-Item $cfg, $db -Force -ErrorAction SilentlyContinue
    if ($applied -eq [string]$p.PasswordComplexity) {
        Add-Result 'Account policy' 'Password complexity' 'OK' "PasswordComplexity = $applied"
    } else {
        Add-Result 'Account policy' 'Password complexity' 'WARN' "Expected $($p.PasswordComplexity), read back '$applied'"
    }
}

# ---------------------------------------------------------------- Run
Write-Log "=== Applying policy v$PolicyVersion on $env:COMPUTERNAME as $($identity.Name) ==="
foreach ($step in @(
        @{ Name = '(a) Wallpaper';      Code = { Invoke-WallpaperPolicy } },
        @{ Name = '(b) Local accounts'; Code = { Invoke-AccountPolicy } },
        @{ Name = '(c) Account policy'; Code = { Invoke-LocalSecurityPolicy } })) {
    try { & $step.Code } catch { Add-Result $step.Name 'step' 'FAIL' $_.Exception.Message }
}

[ordered]@{
    PolicyVersion = $PolicyVersion
    AppliedAt     = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    Computer      = $env:COMPUTERNAME
    RunAs         = $identity.Name
    Results       = $Results
} | ConvertTo-Json -Depth 4 | Set-Content -Path $StateFile

$Results | Format-Table Area, Item, Status, Detail -AutoSize -Wrap | Out-String | Write-Host
$failed = @($Results | Where-Object Status -eq 'FAIL').Count
Write-Log ("=== Policy v{0} finished: {1} failed step(s) ===" -f $PolicyVersion, $failed) $(if ($failed) { 'FAIL' } else { 'OK' })
if ($failed) { exit 1 } else { exit 0 }
