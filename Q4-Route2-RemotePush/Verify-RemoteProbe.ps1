<#
.SYNOPSIS
    SNA Lab - Q4 Peer Verification Protocol. Members 1, 2 and 3 run this on their own laptop after Member 4's probe.

.DESCRIPTION
    1. Shows the defrag verbose log that the probe left on THIS laptop (C:\SNA-Audit)
    2. Finds THIS laptop's 192.168.88.x address and its row in the audit matrix published on GitHub
    3. Checks hostname, OS build and RDP state recorded by Member 4 against this laptop
    Saves to Desktop\SNA-Lab-Evidence: Q4_SignOff_M<n>_<PC>.txt and Fig4.5_M<n>_Verification.png

.EXAMPLE
    & ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q4-Route2-RemotePush/Verify-RemoteProbe.ps1'))) -MemberNo 1 -MemberName 'Your Name'
#>
[CmdletBinding()]
param(
    [string]$MemberNo,
    [string]$MemberName,
    [string]$AuditUrl = 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q4-Route2-RemotePush/audit-logs/ComplianceAudit_latest.json',
    [switch]$NoScreenshot
)
$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
while ($MemberNo -notmatch '^[1-4]$') { $MemberNo = (Read-Host 'Your member number (1-4)').Trim() }
while (-not $MemberName) { $MemberName = (Read-Host 'Your name').Trim() }

function Save-Figure {
    param([string]$Path, [string]$Caption)
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    if (-not ('SnaDpi' -as [type])) {
        Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public static class SnaDpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'
    }
    [SnaDpi]::SetProcessDPIAware() | Out-Null
    Start-Sleep -Milliseconds 400
    $b    = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $shot = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g    = [System.Drawing.Graphics]::FromImage($shot)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $g.Dispose()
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
function Add-Check([string]$Check, [string]$Expected, [string]$Actual, [bool]$Pass) {
    $checks.Add([pscustomobject]@{ Result = $(if ($Pass) { 'PASS' } else { 'FAIL' }); Check = $Check; Expected = $Expected; Actual = $Actual })
}

# 1. My IP on the lab LAN
$myIps = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object IPAddress -like '192.168.88.*' | Select-Object -ExpandProperty IPAddress)
Add-Check 'My lab IP (192.168.88.x)' '192.168.88.10 - .13' ($myIps -join ', ') ([bool]$myIps)

# 2. Defrag verbose log left on this laptop by the remote probe
$log = Get-ChildItem 'C:\SNA-Audit\defrag_C_*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
Add-Check 'Remote defrag log on this laptop' 'C:\SNA-Audit\defrag_C_*.log' $(if ($log) { "$($log.Name) ($($log.LastWriteTime.ToString('HH:mm')))" } else { 'not found' }) ([bool]$log)
$logText = if ($log) { Get-Content $log.FullName } else { @() }
$exitLine = $logText | Where-Object { $_ -like 'ExitCode*' } | Select-Object -First 1
Add-Check 'Defrag exit code in log' 'ExitCode : 0' "$exitLine" ($exitLine -match ':\s*0$')

# 3. My row in the audit matrix on GitHub
$row = $null
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $source = '{0}?nocache={1}' -f $AuditUrl, [DateTime]::UtcNow.Ticks
    try {
        $body = (Invoke-WebRequest -Uri 'https://api.github.com/repos/01100001-0/SNA-Lab-GPO-Alternative/commits/main' -UseBasicParsing -TimeoutSec 15 `
                    -Headers @{ Accept = 'application/vnd.github.sha'; 'User-Agent' = 'SNA-Lab-Verify' }).Content
        if ($body -is [byte[]]) { $body = [Text.Encoding]::ASCII.GetString($body) }
        $sha = ([string]$body).Trim()
        if ($sha -match '^[0-9a-f]{40}$') { $source = $AuditUrl -replace '/main/', "/$sha/" }
    } catch { }
    $json  = Invoke-RestMethod -Uri $source -Headers @{ 'Cache-Control' = 'no-cache' }
    $audit = if ($json -is [string]) { $json | ConvertFrom-Json } else { $json }
    $row   = $audit.Results | Where-Object { $myIps -contains $_.IP } | Select-Object -First 1
} catch { $audit = $null }
Add-Check 'My IP recorded in audit matrix' ($myIps -join ', ') $(if ($row) { "$($row.IP) (audit $($audit.GeneratedAt))" } elseif ($audit) { 'not in matrix' } else { 'audit not reachable' }) ([bool]$row)
if ($row) {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $myBuild = '{0}.{1}' -f $cv.CurrentBuild, $cv.UBR
    $myRdp   = ((Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server').fDenyTSConnections -eq 0)
    Add-Check 'Hostname recorded for my IP' $env:COMPUTERNAME "$($row.Hostname)" ($row.Hostname -eq $env:COMPUTERNAME)
    Add-Check 'OS build recorded' $myBuild "$($row.OSBuild)" ("$($row.OSBuild)" -eq $myBuild)
    Add-Check 'RDP state recorded' "Enabled=$myRdp" "Enabled=$($row.RemoteDesktop.Enabled)" ("$($row.RemoteDesktop.Enabled)" -eq "$myRdp")
    Add-Check 'Port status recorded (80/3389/22/8291)' 'present' (($row.PortStatus.PSObject.Properties | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' ') ([bool]$row.PortStatus)
}

# ---------------------------------------------------------------- Report
$failed  = @($checks | Where-Object Result -eq 'FAIL').Count
$verdict = if ($failed -eq 0) { 'ALL CHECKS PASSED - SIGNED OFF' } else { "$failed CHECK(S) FAILED - NOT SIGNED OFF" }
$stamp   = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
Clear-Host
Write-Host ("SNA Lab Q4 - Peer Verification | Member {0}: {1} | {2} | {3}" -f $MemberNo, $MemberName, $env:COMPUTERNAME, $stamp) -ForegroundColor Cyan
if ($log) {
    Write-Host "PS> Get-Content $($log.FullName) | Select-Object -First 22" -ForegroundColor DarkGray
    $logText | Select-Object -First 22 | ForEach-Object { Write-Host "  $_" }
}
Write-Host ''
Write-Host ('{0,-7}{1,-40}{2,-32}{3}' -f 'RESULT', 'CHECK', 'EXPECTED', 'ACTUAL') -ForegroundColor White
foreach ($c in $checks) {
    Write-Host ('{0,-7}{1,-40}{2,-32}{3}' -f $c.Result, $c.Check, $c.Expected, $c.Actual) -ForegroundColor $(if ($c.Result -eq 'PASS') { 'Green' } else { 'Red' })
}
Write-Host "`n  >>> $verdict <<<" -ForegroundColor $(if ($failed) { 'Red' } else { 'Green' })

$evidence = Join-Path ([Environment]::GetFolderPath('Desktop')) 'SNA-Lab-Evidence'
New-Item -ItemType Directory -Path $evidence -Force | Out-Null
@(
    'SNA Lab - Question 4 (Route 2 Remote Probe) - Peer Verification Sign-off'
    '========================================================================'
    "Member    : $MemberNo - $MemberName"
    "Computer  : $env:COMPUTERNAME   IP: $($myIps -join ', ')"
    "Date/time : $stamp"
    "Audit URL : $AuditUrl"
    "Verdict   : $verdict"
    ''
    ($checks | Format-Table -AutoSize | Out-String).TrimEnd()
    ''
    "Defrag log: $(if ($log) { $log.FullName } else { 'not found' })"
    ($logText -join [Environment]::NewLine)
    ''
    "Signed off by: $MemberName (Member $MemberNo)    Signature: ____________________"
) | Set-Content -Path (Join-Path $evidence ("Q4_SignOff_M{0}_{1}.txt" -f $MemberNo, $env:COMPUTERNAME))
if (-not $NoScreenshot) {
    Save-Figure -Path (Join-Path $evidence "Fig4.5_M${MemberNo}_Verification.png") -Caption "Figure 4.5 (M$MemberNo) - Q4 peer verification on $env:COMPUTERNAME ($($myIps -join ', ')): defrag log + audit matrix row - $verdict | $stamp"
}
Write-Host "`nSaved to $evidence" -ForegroundColor Cyan
