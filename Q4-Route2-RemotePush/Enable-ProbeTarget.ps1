<#
.SYNOPSIS
    SNA Lab Q4 - prepares a client laptop to be probed by Route 2. Run ONCE per laptop as Administrator.

.DESCRIPTION
    - Enables PowerShell Remoting (WinRM, TCP 5985) for the local subnet, also on Public networks
    - Lets local admin accounts run remote admin tasks (LocalAccountTokenFilterPolicy = 1, workgroup lab)
    - Makes sure the lab admin account LabAdmin exists (already created on Q3 clients by Set-ClientPolicy.ps1)
    - Allows ping (ICMPv4 echo) so the IP sweep can see the laptop

.EXAMPLE
    & ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q4-Route2-RemotePush/Enable-ProbeTarget.ps1')))
#>
$ErrorActionPreference = 'Stop'
if (-not (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Open PowerShell with "Run as administrator" and run this again.' -ForegroundColor Red
    return
}

Enable-PSRemoting -Force -SkipNetworkProfileCheck | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name LocalAccountTokenFilterPolicy -Value 1 -Type DWord
Enable-NetFirewallRule -Name 'FPS-ICMP4-ERQ-In*' -ErrorAction SilentlyContinue

if (-not (Get-LocalUser -Name 'LabAdmin' -ErrorAction SilentlyContinue)) {
    New-LocalUser -Name 'LabAdmin' -Password (ConvertTo-SecureString 'SnaLab@2026!' -AsPlainText -Force) -FullName 'SNA Lab Administrator' `
        -Description 'Lab admin used by Route 2 probe' -AccountNeverExpires | Out-Null
}
try { Add-LocalGroupMember -SID 'S-1-5-32-544' -Member 'LabAdmin' -ErrorAction Stop } catch { if ($_.FullyQualifiedErrorId -notlike 'MemberExists*') { throw } }

$ip = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object IPAddress -like '192.168.88.*' | Select-Object -First 1).IPAddress
Write-Host "`nSNA Lab Q4 probe target ready on $env:COMPUTERNAME ($(if ($ip) { $ip } else { 'no 192.168.88.x address yet' }))" -ForegroundColor Green
Get-Service WinRM | Format-Table Name, Status, StartType -AutoSize
Get-NetFirewallRule -Name 'WINRM-HTTP-In-TCP*' | Format-Table Name, Enabled, Profile -AutoSize
Get-LocalUser -Name LabAdmin | Format-Table Name, Enabled, FullName -AutoSize
