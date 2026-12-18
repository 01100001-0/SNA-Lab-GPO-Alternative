<#
.SYNOPSIS
    SNA Lab - removes the Route 1 client agent after the exam (run as Administrator).
    Removes both scheduled tasks, C:\ProgramData\SNAPolicy and (unless -KeepAccounts) LabAdmin/LabUser.
    Account policy and wallpaper are left as they are; change them in Settings if needed.
#>
[CmdletBinding()]
param([switch]$KeepAccounts)

Unregister-ScheduledTask -TaskName 'SNA-Lab-PolicyAgent', 'SNA-Lab-WallpaperApply' -Confirm:$false -ErrorAction SilentlyContinue
if (-not $KeepAccounts) { Remove-LocalUser -Name 'LabAdmin', 'LabUser' -ErrorAction SilentlyContinue }
Remove-Item (Join-Path $env:ProgramData 'SNAPolicy') -Recurse -Force -ErrorAction SilentlyContinue
Write-Host 'SNA Lab Route 1 agent removed.' -ForegroundColor Green
