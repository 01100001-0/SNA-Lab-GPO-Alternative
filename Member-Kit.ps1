<#
.SYNOPSIS
    SNA Lab - one command for every member laptop (Q3 + Q4). PowerShell as Administrator.

.EXAMPLE
    $kit = irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Member-Kit.ps1'
    & ([scriptblock]::Create($kit)) -Action Setup  -MemberNo 1 -MemberName 'Your Name'
    & ([scriptblock]::Create($kit)) -Action Verify -MemberNo 1 -MemberName 'Your Name'

    Setup  : installs the Q3 client pull agent and prepares the laptop as a Q4 probe target
    Verify : runs the Q3 and Q4 peer verification (sign-off files + screenshots on Desktop\SNA-Lab-Evidence)
#>
param(
    [ValidateSet('Setup', 'Verify', 'VerifyQ3', 'VerifyQ4')][string]$Action = 'Setup',
    [string]$MemberNo,
    [string]$MemberName
)
$ErrorActionPreference = 'Stop'
if (-not (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Open PowerShell with "Run as administrator" and run this again.' -ForegroundColor Red
    return
}
while ($MemberNo -notmatch '^[1-4]$') { $MemberNo = (Read-Host 'Your member number (1-4)').Trim() }
while (-not $MemberName) { $MemberName = (Read-Host 'Your name').Trim() }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$ref = 'main'
try {
    $body = (Invoke-WebRequest -Uri 'https://api.github.com/repos/01100001-0/SNA-Lab-GPO-Alternative/commits/main' -UseBasicParsing -TimeoutSec 15 -Headers @{ Accept = 'application/vnd.github.sha'; 'User-Agent' = 'SNA-Lab-Kit' }).Content
    if ($body -is [byte[]]) { $body = [Text.Encoding]::ASCII.GetString($body) }
    if (([string]$body).Trim() -match '^[0-9a-f]{40}$') { $ref = ([string]$body).Trim() }
} catch { }
$base = "https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/$ref"
function Invoke-Remote([string]$Path, [hashtable]$Params = @{}) { & ([scriptblock]::Create((Invoke-RestMethod "$base/$Path"))) @Params }

switch ($Action) {
    'Setup' {
        Invoke-Remote 'Q4-Route2-RemotePush/Enable-ProbeTarget.ps1'
        Invoke-Remote 'Q3-Route1-ClientPull/Install-PolicyAgent.ps1' @{ MemberNo = $MemberNo }
    }
    'VerifyQ3' { Invoke-Remote 'Q3-Route1-ClientPull/Verify-ClientPolicy.ps1' @{ MemberNo = $MemberNo; MemberName = $MemberName } }
    'VerifyQ4' { Invoke-Remote 'Q4-Route2-RemotePush/Verify-RemoteProbe.ps1' @{ MemberNo = $MemberNo; MemberName = $MemberName } }
    'Verify' {
        Invoke-Remote 'Q3-Route1-ClientPull/Verify-ClientPolicy.ps1' @{ MemberNo = $MemberNo; MemberName = $MemberName }
        Start-Sleep -Seconds 3
        Invoke-Remote 'Q4-Route2-RemotePush/Verify-RemoteProbe.ps1' @{ MemberNo = $MemberNo; MemberName = $MemberName }
    }
}
