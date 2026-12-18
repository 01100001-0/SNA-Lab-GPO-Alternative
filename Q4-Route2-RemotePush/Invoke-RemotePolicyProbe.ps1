<#
.SYNOPSIS
    SNA Lab - GPO Alternative Route 2 (Remote Push) - target IP matrix sweep, remote maintenance and compliance audit.

.DESCRIPTION
    Runs on Member 4's laptop (as Administrator), straight from GitHub:
      1. Reads the target IP array (192.168.88.10 - .13) and port profile (80, 3389, 22, 8291)
      2. Sweeps every target: ping, TCP port matrix, MAC address
      3. Triggers remote maintenance on every reachable client over WinRM: defrag C: /U /V
         (verbose log is also saved ON the client in C:\SNA-Audit)
      4. Security audit on every client: Remote Desktop state (registry, service, NLA, listening) + RDP firewall rules + firewall profiles
      5. Writes one consolidated compliance audit (JSON + text) for all 4 laptops and a labelled screenshot

    Each client must run Enable-ProbeTarget.ps1 once (enables WinRM for the lab subnet).

.EXAMPLE
    & ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q4-Route2-RemotePush/Invoke-RemotePolicyProbe.ps1')))
#>
[CmdletBinding()]
param(
    [string[]]$Targets = @('192.168.88.10', '192.168.88.11', '192.168.88.12', '192.168.88.13'),
    [int[]]$Ports = @(80, 3389, 22, 8291),
    [pscredential]$Credential,
    [ValidateSet('Defrag', 'Analyze', 'Skip')][string]$Maintenance = 'Defrag',
    [int]$DefragTimeoutMinutes = 20,
    [string]$OutDir = (Join-Path ([Environment]::GetFolderPath('Desktop')) 'SNA-Lab-Evidence\Q4'),
    [switch]$NoScreenshot
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
if (-not (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Run this from PowerShell opened with "Run as administrator".' -ForegroundColor Red
    return
}
if (-not $Credential) {
    # Lab admin account provisioned on every client by Q3 (Route 1) / Enable-ProbeTarget.ps1
    $Credential = New-Object pscredential('LabAdmin', (ConvertTo-SecureString 'SnaLab@2026!' -AsPlainText -Force))
}
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

function Write-Step([string]$Text) { Write-Host "`n=== $Text" -ForegroundColor Cyan }

function Test-TcpPort {
    param([string]$Ip, [int]$Port, [int]$TimeoutMs = 800)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($Ip, $Port, $null, $null)
        if ($async.AsyncWaitHandle.WaitOne($TimeoutMs) -and $client.Connected) { $client.EndConnect($async); return 'OPEN' }
        return 'CLOSED'
    } catch { return 'CLOSED' } finally { $client.Close() }
}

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

# ------------------------------------------------------------------ Runs ON each client (remotely or locally)
$ClientAudit = {
    param([string]$Maintenance)
    $ErrorActionPreference = 'Continue'
    $os  = Get-CimInstance Win32_OperatingSystem
    $cv  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $ts  = Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server'
    $rdp = Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'

    # Remote Desktop firewall rules (group resource id is the same on every Windows language)
    $rdpRules = @(Get-NetFirewallRule -Group '@FirewallAPI.dll,-28752' -ErrorAction SilentlyContinue | Where-Object Direction -eq 'Inbound' |
        ForEach-Object { '{0} | Enabled={1} | Profile={2} | {3}' -f $_.DisplayName, $_.Enabled, $_.Profile, $_.Action })
    $profiles = @(Get-NetFirewallProfile | ForEach-Object { '{0}: Enabled={1}, DefaultInbound={2}' -f $_.Name, $_.Enabled, $_.DefaultInboundAction })
    $listening = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object LocalPort -in 80, 3389, 22, 8291, 5985 |
        Select-Object -ExpandProperty LocalPort -Unique | Sort-Object)

    # Maintenance: disk defragmentation, verbose log kept on the client
    $defrag = [ordered]@{ Command = 'skipped'; ExitCode = $null; LogFile = $null; Output = '' }
    if ($Maintenance -ne 'Skip') {
        $dir = 'C:\SNA-Audit'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $cmd  = if ($Maintenance -eq 'Analyze') { @('C:', '/A', '/U', '/V') } else { @('C:', '/U', '/V') }
        $text = (& defrag.exe @cmd 2>&1 | Out-String)
        $code = $LASTEXITCODE
        $used = 'defrag ' + ($cmd -join ' ')
        if ($code -ne 0 -and $text -match '0x8900002A|not supported') {
            # SSD: classic defragmentation is not supported, Windows uses Optimize (ReTrim) instead
            $text += "`r`n" + (& defrag.exe C: /O /U /V 2>&1 | Out-String)
            $code  = $LASTEXITCODE
            $used += '  ->  defrag C: /O /U /V (SSD optimise)'
        }
        # /U progress lines overwrite themselves with CR; keep only the final text of each line
        $clean = ($text -split "`r?`n" | ForEach-Object { ($_ -split "`r")[-1] } | Where-Object { $_.Trim() }) -join "`r`n"
        $log = Join-Path $dir ('defrag_C_{0:yyyyMMdd_HHmmss}.log' -f (Get-Date))
        @("SNA Lab Q4 - remote maintenance triggered by Invoke-RemotePolicyProbe.ps1", "Computer : $env:COMPUTERNAME",
          "Date     : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')", "Command  : $used", "ExitCode : $code", '', $clean) | Set-Content -Path $log
        $defrag = [ordered]@{ Command = $used; ExitCode = $code; LogFile = $log; Output = $clean }
    }

    [pscustomobject]@{
        Hostname          = $env:COMPUTERNAME
        OS                = $os.Caption
        OSVersion         = $cv.DisplayVersion
        OSBuild           = '{0}.{1}' -f $cv.CurrentBuild, $cv.UBR
        LastBoot          = $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm')
        RdpEnabled        = ($ts.fDenyTSConnections -eq 0)
        RdpNla            = ($rdp.UserAuthentication -eq 1)
        RdpService        = [string](Get-Service TermService).Status
        RdpPort           = $rdp.PortNumber
        RdpFirewallRules  = $rdpRules
        FirewallProfiles  = $profiles
        ListeningPorts    = $listening
        Defrag            = $defrag
    }
}

# ------------------------------------------------------------------ 1. Prepare this console for WinRM to the targets
Clear-Host
Write-Host ("SNA Lab Q4 - Route 2 Remote Target IP Matrix & Compliance Audit | {0} | {1}" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -ForegroundColor Cyan
Write-Host ("Targets: {0}   Ports: {1}   Maintenance: {2}" -f ($Targets -join ', '), ($Ports -join ', '), $Maintenance)
$localIps = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty IPAddress)
if ((Get-Service WinRM).Status -ne 'Running') { Start-Service WinRM }
$trusted = (Get-Item WSMan:\localhost\Client\TrustedHosts).Value
$missing = @($Targets | Where-Object { $trusted -notlike "*$_*" })
if ($missing) {
    $newList = (@($trusted -split ',' | Where-Object { $_ }) + $missing) -join ','
    Set-Item WSMan:\localhost\Client\TrustedHosts -Value $newList -Force
}

# ------------------------------------------------------------------ 2. IP matrix sweep
Write-Step 'Sweeping target IP matrix'
$matrix = foreach ($ip in $Targets) {
    $ping  = Test-Connection -ComputerName $ip -Count 1 -Quiet -ErrorAction SilentlyContinue
    $portMap = [ordered]@{}
    foreach ($p in $Ports) { $portMap["$p"] = Test-TcpPort -Ip $ip -Port $p }
    $winrm = if ($localIps -contains $ip) { 'LOCAL' } else { Test-TcpPort -Ip $ip -Port 5985 }
    $mac   = (Get-NetNeighbor -IPAddress $ip -ErrorAction SilentlyContinue | Where-Object LinkLayerAddress | Select-Object -First 1).LinkLayerAddress
    [pscustomobject]@{
        IP = $ip; Ping = $(if ($ping) { 'UP' } else { 'NO REPLY' }); Ports = $portMap; WinRM = $winrm
        MAC = $(if ($localIps -contains $ip) { 'this laptop' } else { $mac })
        Online = ($ping -or $winrm -in 'OPEN', 'LOCAL' -or ($portMap.Values -contains 'OPEN'))
    }
}
$matrix | Select-Object IP, Ping, @{ n = 'Ports'; e = { ($_.Ports.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  ' } }, WinRM, MAC |
    Format-Table -AutoSize | Out-String | Write-Host

# ------------------------------------------------------------------ 3+4. Remote maintenance + security audit
Write-Step "Remote maintenance ($Maintenance) + RDP/firewall audit on reachable clients (in parallel)"
$audit = @{}
$errorsByIp = @{}
$remote = @($matrix | Where-Object WinRM -eq 'OPEN' | Select-Object -ExpandProperty IP)
$job = $null
if ($remote) {
    $job = Invoke-Command -ComputerName $remote -Credential $Credential -ScriptBlock $ClientAudit -ArgumentList $Maintenance -AsJob
}
foreach ($ip in @($matrix | Where-Object WinRM -eq 'LOCAL' | Select-Object -ExpandProperty IP)) {
    Write-Host "  $ip is this laptop - running locally"
    $audit[$ip] = & $ClientAudit $Maintenance
}
if ($job) {
    Wait-Job $job -Timeout ($DefragTimeoutMinutes * 60) | Out-Null
    foreach ($child in $job.ChildJobs) {
        $ip = $child.Location
        if ($child.State -eq 'Completed') {
            $audit[$ip] = Receive-Job $child -ErrorAction SilentlyContinue | Select-Object -First 1
        } else {
            $reason = if ($child.JobStateInfo.Reason) { $child.JobStateInfo.Reason.Message } else { "state $($child.State) after $DefragTimeoutMinutes min" }
            $errorsByIp[$ip] = $reason
        }
    }
    Remove-Job $job -Force
}
foreach ($m in $matrix) {
    if ($m.WinRM -notin 'OPEN', 'LOCAL') { $errorsByIp[$m.IP] = 'WinRM (5985) not reachable - run Enable-ProbeTarget.ps1 on this client' }
    $r = $audit[$m.IP]
    if ($r) { Write-Host ("  {0,-15} {1,-16} defrag exit {2}  RDP enabled={3}" -f $m.IP, $r.Hostname, $r.Defrag.ExitCode, $r.RdpEnabled) -ForegroundColor Green }
    else    { Write-Host ("  {0,-15} NOT AUDITED: {1}" -f $m.IP, $errorsByIp[$m.IP]) -ForegroundColor Yellow }
}

# ------------------------------------------------------------------ 5. Consolidated compliance audit
Write-Step 'Consolidated compliance audit'
$records = foreach ($m in $matrix) {
    $r = $audit[$m.IP]
    $compliant = $false
    if ($r) { $compliant = ($r.Defrag.ExitCode -eq 0 -or $Maintenance -eq 'Skip') -and -not ($r.FirewallProfiles -match 'Enabled=False') }
    [ordered]@{
        IP               = $m.IP
        Hostname         = $(if ($r) { $r.Hostname } else { $null })
        MAC              = $m.MAC
        Ping             = $m.Ping
        PortStatus       = $m.Ports
        WinRM            = $m.WinRM
        OS               = $(if ($r) { "$($r.OS) $($r.OSVersion)" } else { $null })
        OSBuild          = $(if ($r) { $r.OSBuild } else { $null })
        RemoteDesktop    = $(if ($r) { [ordered]@{ Enabled = $r.RdpEnabled; NLA = $r.RdpNla; Service = $r.RdpService; Port = $r.RdpPort; PortOpenFromProbe = $m.Ports['3389'] } } else { $null })
        RdpFirewallRules = $(if ($r) { $r.RdpFirewallRules } else { $null })
        FirewallProfiles = $(if ($r) { $r.FirewallProfiles } else { $null })
        Defrag           = $(if ($r) { $r.Defrag } else { $null })
        Compliant        = $compliant
        Note             = $errorsByIp[$m.IP]
    }
}
$report = [ordered]@{
    Report     = 'SNA Lab Q4 - Route 2 Remote Target IP Matrix & Compliance Audit'
    GeneratedBy = "$env:COMPUTERNAME\$env:USERNAME"
    GeneratedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    Targets    = $Targets
    Ports      = $Ports
    Maintenance = $Maintenance
    ComplianceRule = 'Compliant = maintenance finished with exit code 0 AND all firewall profiles enabled'
    Results    = @($records)
}
$jsonFile = Join-Path $OutDir "ComplianceAudit_$stamp.json"
$txtFile  = Join-Path $OutDir "ComplianceAudit_$stamp.txt"
[IO.File]::WriteAllText($jsonFile, ($report | ConvertTo-Json -Depth 6))   # UTF-8 without BOM
Copy-Item $jsonFile (Join-Path $OutDir 'ComplianceAudit_latest.json') -Force

$summary = $records | ForEach-Object {
    [pscustomobject]@{
        IP        = $_.IP
        Hostname  = $_.Hostname
        OSBuild   = $_.OSBuild
        '80'      = $_.PortStatus['80']; '3389' = $_.PortStatus['3389']; '22' = $_.PortStatus['22']; '8291' = $_.PortStatus['8291']
        RDP       = $(if ($_.RemoteDesktop) { if ($_.RemoteDesktop.Enabled) { 'Enabled' } else { 'Disabled' } } else { '-' })
        Defrag    = $(if ($_.Defrag) { "exit $($_.Defrag.ExitCode)" } else { '-' })
        Compliant = $(if ($_.Compliant) { 'YES' } else { 'NO' })
    }
}
$table = $summary | Format-Table -AutoSize | Out-String
$lines = @("SNA Lab Q4 - Route 2 Compliance Audit   generated $($report.GeneratedAt) on $($report.GeneratedBy)", $report.ComplianceRule, $table.TrimEnd(), '')
foreach ($rec in $records) {
    $lines += '-' * 100
    $lines += "TARGET $($rec.IP)   Host: $($rec.Hostname)   MAC: $($rec.MAC)   Ping: $($rec.Ping)   WinRM: $($rec.WinRM)"
    $lines += 'Ports      : ' + (($rec.PortStatus.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  ')
    if ($rec.Hostname) {
        $lines += "OS         : $($rec.OS)  (build $($rec.OSBuild))"
        $lines += "RDP        : Enabled=$($rec.RemoteDesktop.Enabled)  NLA=$($rec.RemoteDesktop.NLA)  Service=$($rec.RemoteDesktop.Service)  Port=$($rec.RemoteDesktop.Port)"
        $lines += 'RDP rules  : ' + ($rec.RdpFirewallRules -join '; ')
        $lines += 'Firewall   : ' + ($rec.FirewallProfiles -join '; ')
        $lines += "Defrag     : $($rec.Defrag.Command)  exit $($rec.Defrag.ExitCode)  (client log: $($rec.Defrag.LogFile))"
        $lines += $rec.Defrag.Output
    } else {
        $lines += "NOT AUDITED: $($rec.Note)"
    }
}
$lines | Set-Content -Path $txtFile

Clear-Host
Write-Host ("SNA Lab Q4 - Route 2 Compliance Audit Matrix | probe: {0} | {1}" -f $env:COMPUTERNAME, $report.GeneratedAt) -ForegroundColor Cyan
Write-Host ("Targets {0}  |  Ports {1}  |  Maintenance: defrag C: /U /V" -f ($Targets -join ', '), ($Ports -join ', '))
Write-Host $table.TrimEnd()
Write-Host ''
foreach ($rec in $records | Where-Object Hostname) {
    Write-Host ("{0,-15} {1,-16} RDP rules: {2}" -f $rec.IP, $rec.Hostname, (@($rec.RdpFirewallRules | ForEach-Object { ($_ -split '\|')[1].Trim() }) -join ', ')) -ForegroundColor Gray
}
Write-Host "`nJSON : $jsonFile" -ForegroundColor Green
Write-Host "TEXT : $txtFile" -ForegroundColor Green
if (-not $NoScreenshot) {
    $png = Join-Path $OutDir "Fig4_ComplianceMatrix_$stamp.png"
    Save-Figure -Path $png -Caption ("Figure 4 - Route 2 compliance audit matrix ({0} targets, ports {1}) from {2} | {3}" -f $Targets.Count, ($Ports -join '/'), $env:COMPUTERNAME, $report.GeneratedAt)
    Write-Host "PNG  : $png" -ForegroundColor Green
}
