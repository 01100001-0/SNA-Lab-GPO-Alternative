<#
.SYNOPSIS
    SNA Lab - Route 1 client listener agent. Run ONCE on each client laptop (Members 1, 2, 4) as Administrator.

.DESCRIPTION
    Creates two scheduled tasks:
      SNA-Lab-PolicyAgent    (SYSTEM, every minute)  pulls Set-ClientPolicy.ps1 from the GitHub raw URL
                                                    and executes it whenever its content changes
      SNA-Lab-WallpaperApply (logged-on user)        paints the corporate wallpaper on the user's desktop
    Then runs the first pull immediately and saves an evidence screenshot to Desktop\SNA-Lab-Evidence.

.EXAMPLE
    # Admin PowerShell, one line:
    & ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q3-Route1-ClientPull/Install-PolicyAgent.ps1'))) -MemberNo 1
#>
[CmdletBinding()]
param(
    [ValidateSet('1', '2', '3', '4')][string]$MemberNo,
    [ValidateRange(1, 60)][int]$IntervalMinutes = 1
)

$ErrorActionPreference = 'Stop'
$PolicyUrl = 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q3-Route1-ClientPull/Set-ClientPolicy.ps1'
$Root      = Join-Path $env:ProgramData 'SNAPolicy'
$AgentTask = 'SNA-Lab-PolicyAgent'
$WallTask  = 'SNA-Lab-WallpaperApply'
$AgentLog  = Join-Path $Root 'logs\agent.log'

if (-not (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Open PowerShell with "Run as administrator" and run this again.' -ForegroundColor Red
    return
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

New-Item -ItemType Directory -Path (Join-Path $Root 'logs'), (Join-Path $Root 'wallpaper') -Force | Out-Null

# ------------------------------------------------------------------ 1. Pull agent (runs as SYSTEM)
$agentCode = @'
# SNA Lab Route 1 - client pull agent. Runs as SYSTEM every minute (Task: SNA-Lab-PolicyAgent).
$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$PolicyUrl  = '__POLICY_URL__'
$Repo       = '01100001-0/SNA-Lab-GPO-Alternative'
$Branch     = 'main'
$PolicyPath = 'Q3-Route1-ClientPull/Set-ClientPolicy.ps1'
$Root       = Join-Path $env:ProgramData 'SNAPolicy'
$Log       = Join-Path $Root 'logs\agent.log'
$Policy    = Join-Path $Root 'Set-ClientPolicy.ps1'
$Download  = Join-Path $Root 'Set-ClientPolicy.download.ps1'
$HashFile  = Join-Path $Root 'last-applied.sha256'
function Write-AgentLog([string]$Message) { Add-Content -Path $Log -Value ('{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message) }
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    # Newest commit SHA from the GitHub API (a 304 answer re-uses the stored SHA); the raw URL pinned to that SHA is never stale.
    # If the API is unavailable or rate limited, fall back to the branch raw URL (GitHub's CDN may serve it up to 5 min old).
    $sha = $null
    $shaFile = Join-Path $Root 'api.sha'; $etagFile = Join-Path $Root 'api.etag'
    $apiHeaders = @{ Accept = 'application/vnd.github.sha'; 'User-Agent' = 'SNA-Lab-PolicyAgent' }
    if ((Test-Path $shaFile) -and (Test-Path $etagFile)) { $apiHeaders['If-None-Match'] = (Get-Content $etagFile -Raw).Trim() }
    try {
        $api = Invoke-WebRequest -Uri "https://api.github.com/repos/$Repo/commits/$Branch" -Headers $apiHeaders -UseBasicParsing -TimeoutSec 15
        $body = $api.Content; if ($body -is [byte[]]) { $body = [Text.Encoding]::ASCII.GetString($body) }
        $sha = ([string]$body).Trim()
        Set-Content -Path $shaFile -Value $sha
        Set-Content -Path $etagFile -Value $api.Headers['ETag']
    } catch {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 304) { $sha = (Get-Content $shaFile -Raw).Trim() }
    }
    $url = if ($sha -match '^[0-9a-f]{40}$') { "https://raw.githubusercontent.com/$Repo/$sha/$PolicyPath" } else { '{0}?nocache={1}' -f $PolicyUrl, [DateTime]::UtcNow.Ticks }
    Invoke-WebRequest -Uri $url -OutFile $Download -UseBasicParsing -Headers @{ 'Cache-Control' = 'no-cache' }
    Set-Content -Path (Join-Path $Root 'last-check.txt') -Value (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    $newHash = (Get-FileHash -Path $Download -Algorithm SHA256).Hash
    $oldHash = if (Test-Path $HashFile) { (Get-Content $HashFile -Raw).Trim() } else { '' }
    if ($newHash -eq $oldHash) { Remove-Item $Download -Force; return }
    $version = if ((Get-Content $Download -Raw) -match "\`$PolicyVersion\s*=\s*'([^']+)'") { $Matches[1] } else { 'unknown' }
    Move-Item -Path $Download -Destination $Policy -Force
    $source = if ($sha) { "commit $($sha.Substring(0,7))" } else { 'branch main' }
    Write-AgentLog "GitHub change detected ($source) -> policy v$version (SHA256 $($newHash.Substring(0,12))). Executing..."
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Policy | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Set-Content -Path $HashFile -Value $newHash
        Write-AgentLog "Policy v$version APPLIED successfully."
    } else {
        Write-AgentLog "Policy v$version finished with errors (exit $LASTEXITCODE) - see logs\policy.log; retrying next cycle."
    }
} catch {
    Write-AgentLog "Pull failed: $($_.Exception.Message)"
}
'@
Set-Content -Path (Join-Path $Root 'Invoke-PolicyPull.ps1') -Value $agentCode.Replace('__POLICY_URL__', $PolicyUrl) -Encoding ASCII

# ------------------------------------------------------------------ 2. Wallpaper painter (runs as logged-on user)
$wallCode = @'
# SNA Lab Route 1 - applies the corporate wallpaper in the logged-on user's session (Task: SNA-Lab-WallpaperApply).
$Root    = Join-Path $env:ProgramData 'SNAPolicy'
$current = Join-Path $Root 'wallpaper\current.txt'
if (-not (Test-Path $current)) { return }
$path = (Get-Content $current -Raw).Trim()
if (-not (Test-Path $path)) { return }
Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public static class SnaWallpaper { [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SystemParametersInfo(int a, int b, string c, int d); }'
Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value '10'
Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value '0'
$ok = [SnaWallpaper]::SystemParametersInfo(0x14, 0, $path, 0x03)
try { Add-Content -Path (Join-Path $Root 'logs\agent.log') -Value ('{0}  Wallpaper applied for user {1}: {2} (success={3})' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $env:USERNAME, (Split-Path $path -Leaf), $ok) } catch { }
'@
Set-Content -Path (Join-Path $Root 'Apply-Wallpaper.ps1') -Value $wallCode -Encoding ASCII

# ------------------------------------------------------------------ 3. Scheduled tasks
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
                -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)

$agentAction = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Root\Invoke-PolicyPull.ps1`""
$everyN  = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes $IntervalMinutes)
$startup = New-ScheduledTaskTrigger -AtStartup
Register-ScheduledTask -TaskName $AgentTask -Action $agentAction -Trigger $everyN, $startup -Settings $settings `
    -Principal (New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest) `
    -Description "SNA Lab Route 1: pulls $PolicyUrl every $IntervalMinutes min and executes it on change." -Force | Out-Null

$consoleUser = (Get-CimInstance Win32_ComputerSystem).UserName
if (-not $consoleUser) { $consoleUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name }
$wallAction = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Root\Apply-Wallpaper.ps1`""
Register-ScheduledTask -TaskName $WallTask -Action $wallAction -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $consoleUser) -Settings $settings `
    -Principal (New-ScheduledTaskPrincipal -UserId $consoleUser -LogonType Interactive -RunLevel Highest) `
    -Description 'SNA Lab Route 1: paints the corporate wallpaper for the logged-on user.' -Force | Out-Null

# ------------------------------------------------------------------ 4. First pull now
Remove-Item (Join-Path $Root 'last-applied.sha256'), (Join-Path $Root 'api.sha'), (Join-Path $Root 'api.etag') -Force -ErrorAction SilentlyContinue
$linesBefore = if (Test-Path $AgentLog) { @(Get-Content $AgentLog).Count } else { 0 }
Clear-Host
Write-Host "SNA Lab Route 1 agent installed on $env:COMPUTERNAME - running first pull from GitHub..." -ForegroundColor Cyan
Start-ScheduledTask -TaskName $AgentTask
$deadline = (Get-Date).AddSeconds(150)
do {
    Start-Sleep -Seconds 3
    $new = if (Test-Path $AgentLog) { @(Get-Content $AgentLog | Select-Object -Skip $linesBefore) } else { @() }
} until (($new -match 'APPLIED|errors|failed') -or ((Get-Date) -gt $deadline))
Start-Sleep -Seconds 4   # let the wallpaper task finish

Clear-Host
Write-Host ("SNA Lab - Q3 Route 1 client agent | {0} | Member {1} | {2}" -f $env:COMPUTERNAME, $(if ($MemberNo) { $MemberNo } else { '-' }), (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -ForegroundColor Cyan
Write-Host "Policy source: $PolicyUrl`n" -ForegroundColor DarkCyan
Get-ScheduledTask -TaskName $AgentTask, $WallTask |
    Select-Object TaskName, State, @{ n = 'RunsAs'; e = { $_.Principal.UserId } }, @{ n = 'LastRun'; e = { ($_ | Get-ScheduledTaskInfo).LastRunTime } } |
    Format-Table -AutoSize | Out-String | Write-Host
Get-LocalUser -Name LabAdmin, LabUser -ErrorAction SilentlyContinue | Format-Table Name, Enabled, FullName, Description -AutoSize | Out-String | Write-Host
Write-Host 'agent.log (latest):' -ForegroundColor Yellow
Get-Content $AgentLog -Tail 4 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "  $_" }

$evidence = Join-Path ([Environment]::GetFolderPath('Desktop')) 'SNA-Lab-Evidence'
New-Item -ItemType Directory -Path $evidence -Force | Out-Null
$tag  = if ($MemberNo) { "M$MemberNo" } else { $env:COMPUTERNAME }
$file = Join-Path $evidence "Fig3.3_${tag}_AgentDeployed.png"
Save-Figure -Path $file -Caption ("Figure 3.3 ({0}) - Client pull agent deployed on {1}: SYSTEM task polls GitHub every {2} min  |  {3}" -f $tag, $env:COMPUTERNAME, $IntervalMinutes, (Get-Date -Format 'yyyy-MM-dd HH:mm'))
Write-Host "`nEvidence screenshot saved: $file" -ForegroundColor Green
Write-Host "Live view of policy updates:  Get-Content '$AgentLog' -Wait -Tail 10" -ForegroundColor Green
