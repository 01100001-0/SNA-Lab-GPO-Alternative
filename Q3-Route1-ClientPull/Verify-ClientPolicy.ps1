<#
.SYNOPSIS
    SNA Lab - Q3 Peer Verification Protocol. Each client member (1, 2, 4) runs this on their own laptop.

.DESCRIPTION
    Checks, on THIS laptop: policy version on GitHub vs applied version, agent tasks, wallpaper,
    LabAdmin/LabUser accounts (Get-LocalUser), group membership and local account policy.
    Saves to Desktop\SNA-Lab-Evidence:
      Q3_SignOff_M<n>_<PC>.txt        full sign-off record
      Fig3.5_M<n>_Verification.png    console screenshot (labelled)
      Fig3.5_M<n>_Wallpaper.png       desktop screenshot showing the corporate wallpaper (labelled)

.EXAMPLE
    # PowerShell (Run as administrator recommended), one line:
    & ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q3-Route1-ClientPull/Verify-ClientPolicy.ps1'))) -MemberNo 1 -MemberName 'Your Name'
#>
[CmdletBinding()]
param(
    [string]$MemberNo,
    [string]$MemberName,
    [switch]$NoScreenshot
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$PolicyUrl = 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q3-Route1-ClientPull/Set-ClientPolicy.ps1'
$Root      = Join-Path $env:ProgramData 'SNAPolicy'
$AgentLog  = Join-Path $Root 'logs\agent.log'
$IsAdmin   = (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

while ($MemberNo -notmatch '^[1-4]$') { $MemberNo = (Read-Host 'Your member number (1-4)').Trim() }
while (-not $MemberName) { $MemberName = (Read-Host 'Your name').Trim() }

function Save-Figure {
    param([string]$Path, [string]$Caption, [switch]$ShowDesktop)
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    if (-not ('SnaDpi' -as [type])) {
        Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public static class SnaDpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'
    }
    [SnaDpi]::SetProcessDPIAware() | Out-Null
    $shell = $null
    if ($ShowDesktop) { $shell = New-Object -ComObject Shell.Application; $shell.MinimizeAll(); Start-Sleep -Milliseconds 1800 }
    else { Start-Sleep -Milliseconds 400 }
    $b    = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $shot = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g    = [System.Drawing.Graphics]::FromImage($shot)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $g.Dispose()
    if ($shell) { $shell.UndoMinimizeAll() }
    $band  = [int]($b.Height * 0.05)
    $final = New-Object System.Drawing.Bitmap $b.Width, ($b.Height + $band)
    $g     = [System.Drawing.Graphics]::FromImage($final)
    $g.Clear([System.Drawing.Color]::FromArgb(18, 28, 48))
    $g.DrawImage($shot, 0, 0, $b.Width, $b.Height)
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $font = New-Object System.Drawing.Font('Segoe UI', [single]($band * 0.42), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $g.DrawString($Caption, $font, [System.Drawing.Brushes]::White, [single]($band * 0.4), [single]($b.Height + $band * 0.22))
    $g.Dispose()
    $final.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    $shot.Dispose(); $final.Dispose()
}

$checks = New-Object System.Collections.Generic.List[object]
function Add-Check {
    param([string]$Check, [string]$Expected, [string]$Actual, $Pass)
    $result = if ($null -eq $Pass) { 'INFO' } elseif ($Pass) { 'PASS' } else { 'FAIL' }
    $checks.Add([pscustomobject]@{ Check = $Check; Expected = $Expected; Actual = $Actual; Result = $result })
}

function Get-GroupMemberNames {
    param([string]$Sid)
    $name = (New-Object Security.Principal.SecurityIdentifier($Sid)).Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
    $group = [ADSI]"WinNT://$env:COMPUTERNAME/$name,group"
    $members = @($group.Invoke('Members') | ForEach-Object { $_.GetType().InvokeMember('Name', 'GetProperty', $null, $_, $null) })
    return @{ Group = $name; Members = $members }
}

# 1. Policy version: GitHub vs this laptop
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $policySource = '{0}?nocache={1}' -f $PolicyUrl, [DateTime]::UtcNow.Ticks
    try {
        $body = (Invoke-WebRequest -Uri 'https://api.github.com/repos/01100001-0/SNA-Lab-GPO-Alternative/commits/main' -UseBasicParsing -TimeoutSec 15 `
                    -Headers @{ Accept = 'application/vnd.github.sha'; 'User-Agent' = 'SNA-Lab-Verify' }).Content
        if ($body -is [byte[]]) { $body = [Text.Encoding]::ASCII.GetString($body) }
        $sha = ([string]$body).Trim()
        if ($sha -match '^[0-9a-f]{40}$') { $policySource = "https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/$sha/Q3-Route1-ClientPull/Set-ClientPolicy.ps1" }
    } catch { }
    $remote = Invoke-RestMethod -Uri $policySource -Headers @{ 'Cache-Control' = 'no-cache' }
    $gitVersion = if ($remote -match "\`$PolicyVersion\s*=\s*'([^']+)'") { $Matches[1] } else { 'unknown' }
} catch { $gitVersion = 'unreachable' }
$state = if (Test-Path (Join-Path $Root 'state.json')) { Get-Content (Join-Path $Root 'state.json') -Raw | ConvertFrom-Json } else { $null }
$localVersion = if ($state) { $state.PolicyVersion } else { 'not applied' }
Add-Check 'Policy version (GitHub = local)' "v$gitVersion" ("v{0} at {1}" -f $localVersion, $state.AppliedAt) ($gitVersion -eq $localVersion)

# 2. Agent tasks
foreach ($taskName in 'SNA-Lab-PolicyAgent', 'SNA-Lab-WallpaperApply') {
    try {
        $task = Get-ScheduledTask -TaskName $taskName
        $info = $task | Get-ScheduledTaskInfo
        Add-Check "Task $taskName" 'Ready/Running' ("{0}, last run {1:HH:mm:ss}" -f $task.State, $info.LastRunTime) ([string]$task.State -in 'Ready', 'Running')
    } catch { Add-Check "Task $taskName" 'Ready/Running' 'not found' $false }
}
$lastCheck = if (Test-Path (Join-Path $Root 'last-check.txt')) { (Get-Content (Join-Path $Root 'last-check.txt') -Raw).Trim() } else { 'never' }
Add-Check 'Agent last polled GitHub' '< 2 min ago' $lastCheck ($lastCheck -ne 'never' -and ((Get-Date) - [datetime]$lastCheck).TotalMinutes -lt 2)

# 3. Wallpaper
$wallpaper = (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper
$wallLeaf  = if ($wallpaper) { Split-Path $wallpaper -Leaf } else { '(none)' }
Add-Check 'Desktop wallpaper' "wallpaper-v$gitVersion.jpg" $wallLeaf ($wallLeaf -eq "wallpaper-v$gitVersion.jpg")

# 4. Local accounts + groups
foreach ($user in @(@{ Name = 'LabAdmin'; Sids = @('S-1-5-32-544', 'S-1-5-32-555') }, @{ Name = 'LabUser'; Sids = @('S-1-5-32-545') })) {
    $account = Get-LocalUser -Name $user.Name -ErrorAction SilentlyContinue
    Add-Check "Get-LocalUser $($user.Name)" 'exists, Enabled' $(if ($account) { "exists, Enabled=$($account.Enabled)" } else { 'missing' }) ([bool]$account -and $account.Enabled)
    foreach ($sid in $user.Sids) {
        try {
            $g = Get-GroupMemberNames $sid
            Add-Check "  $($user.Name) in $($g.Group)" 'member' $(if ($g.Members -contains $user.Name) { 'member' } else { 'not member' }) ($g.Members -contains $user.Name)
        } catch { Add-Check "  $($user.Name) in group $sid" 'member' "could not read: $($_.Exception.Message)" $false }
    }
}

# 5. Local account policy (net accounts)
$netAccounts = (& net.exe accounts) | Where-Object { $_ -match ':' }
function Get-NetValue([string]$Label) { $line = $netAccounts | Where-Object { $_ -like "$Label*" } | Select-Object -First 1; if ($line) { ($line -split ':')[-1].Trim() } else { '?' } }
foreach ($p in @(@('Minimum password length', '8'), @('Maximum password age (days)', '90'), @('Length of password history maintained', '5'),
                 @('Lockout threshold', '5'), @('Lockout duration (minutes)', '15'))) {
    $actual = Get-NetValue $p[0]
    Add-Check $p[0] $p[1] $actual $(if ($actual -eq '?') { $null } else { $actual -eq $p[1] })
}
if ($IsAdmin) {
    $cfg = Join-Path $env:TEMP 'sna-verify.inf'
    & secedit.exe /export /cfg $cfg /areas SECURITYPOLICY /quiet | Out-Null
    $match = Select-String -Path $cfg -Pattern '^PasswordComplexity\s*=\s*(\d+)' | Select-Object -First 1
    Remove-Item $cfg -Force -ErrorAction SilentlyContinue
    $complexity = if ($match) { $match.Matches[0].Groups[1].Value } else { '?' }
    Add-Check 'Password complexity' '1 (enabled)' $complexity ($complexity -eq '1')
}

# ---------------------------------------------------------------- Report
$failed  = @($checks | Where-Object Result -eq 'FAIL').Count
$verdict = if ($failed -eq 0) { 'ALL CHECKS PASSED - SIGNED OFF' } else { "$failed CHECK(S) FAILED - NOT SIGNED OFF" }
$stamp   = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

Clear-Host
Write-Host ("SNA Lab Q3 - Peer Verification | Member {0}: {1} | {2} | {3}" -f $MemberNo, $MemberName, $env:COMPUTERNAME, $stamp) -ForegroundColor Cyan
Write-Host 'PS> Get-LocalUser' -ForegroundColor DarkGray
$userTable = Get-LocalUser | Format-Table Name, Enabled, FullName, Description -AutoSize | Out-String
Write-Host $userTable.Trim()
Write-Host ''
Write-Host ('{0,-7}{1,-36}{2,-26}{3}' -f 'RESULT', 'CHECK', 'EXPECTED', 'ACTUAL') -ForegroundColor White
foreach ($c in $checks) {
    $color = @{ PASS = 'Green'; FAIL = 'Red'; INFO = 'Yellow' }[$c.Result]
    Write-Host ('{0,-7}{1,-36}{2,-26}{3}' -f $c.Result, $c.Check, $c.Expected, $c.Actual) -ForegroundColor $color
}
Write-Host ''
Write-Host "  >>> $verdict <<<" -ForegroundColor $(if ($failed) { 'Red' } else { 'Green' })

$evidence = Join-Path ([Environment]::GetFolderPath('Desktop')) 'SNA-Lab-Evidence'
New-Item -ItemType Directory -Path $evidence -Force | Out-Null
$base = Join-Path $evidence ("Q3_SignOff_M{0}_{1}" -f $MemberNo, $env:COMPUTERNAME)
@(
    'SNA Lab - Question 3 (Route 1 Client Pull) - Peer Verification Sign-off'
    '======================================================================'
    "Member      : $MemberNo - $MemberName"
    "Computer    : $env:COMPUTERNAME"
    "Windows user: $env:USERDOMAIN\$env:USERNAME (admin session: $IsAdmin)"
    "Date/time   : $stamp"
    "Policy URL  : $PolicyUrl"
    "Verdict     : $verdict"
    ''
    ($checks | Format-Table -AutoSize | Out-String).TrimEnd()
    ''
    'PS> Get-LocalUser'
    $userTable.TrimEnd()
    ''
    'PS> net accounts'
    ((& net.exe accounts) -join [Environment]::NewLine)
    ''
    'Agent log (last 10 lines):'
    ((Get-Content $AgentLog -Tail 10 -ErrorAction SilentlyContinue) -join [Environment]::NewLine)
    ''
    "Signed off by: $MemberName (Member $MemberNo)    Signature: ____________________"
) | Set-Content -Path "$base.txt"

if (-not $NoScreenshot) {
    $label = "Member $MemberNo ($MemberName) on $env:COMPUTERNAME | $stamp"
    Save-Figure -Path (Join-Path $evidence "Fig3.5_M${MemberNo}_Verification.png") -Caption "Figure 3.5 (M$MemberNo) - Peer verification: policy v$localVersion, Get-LocalUser, groups, account policy - $verdict | $label"
    Save-Figure -Path (Join-Path $evidence "Fig3.5_M${MemberNo}_Wallpaper.png") -Caption "Figure 3.5 (M$MemberNo) - Corporate wallpaper v$localVersion applied by GitHub policy | $label" -ShowDesktop
}
Write-Host "`nSaved to $evidence :" -ForegroundColor Cyan
Get-ChildItem $evidence -Filter "*M${MemberNo}*" | ForEach-Object { Write-Host "  $($_.Name)" }
