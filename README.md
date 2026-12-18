# SNA Lab - GPO Alternative

| Folder | Question | Owner |
|---|---|---|
| `Q3-Route1-ClientPull/` | Q3 - Route 1: central GitHub push, client listener agent, wallpaper and local policy enforcer | Member 3 |
| `Q4-Route2-RemotePush/` | Q4 - Route 2: remote target IP matrix, maintenance and compliance audit | Member 4 |

---

## Members 1, 2, 3, 4 - one kit for Q3 + Q4 (PowerShell as Administrator)

```powershell
$kit = irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Member-Kit.ps1'
```

| When | Command (change the number and name) |
|---|---|
| 1. Before the demo (once) | `& ([scriptblock]::Create($kit)) -Action Setup -MemberNo 1 -MemberName 'Your Name'` |
| 2. After Member 3 pushes v2.0 and Member 4 runs the probe | `& ([scriptblock]::Create($kit)) -Action Verify -MemberNo 1 -MemberName 'Your Name'` |

Setup installs the Q3 pull agent and opens the laptop to the Q4 probe (WinRM, LabAdmin, ping).
Verify runs both peer checks and saves the sign-off files and screenshots to `Desktop\SNA-Lab-Evidence`.
`-Action VerifyQ3` or `-Action VerifyQ4` runs one check only.

---

## Q3 - Route 1 (Client Pull)

```
GitHub (main)  <-- Member 3 edits/pushes Set-ClientPolicy.ps1
     |  raw URL, polled every 1 min
     v
Client laptop (Members 1, 2, 4)
  Task SNA-Lab-PolicyAgent (SYSTEM)  -> downloads policy, runs it when the SHA256 changes
  Task SNA-Lab-WallpaperApply (user) -> paints the corporate wallpaper on the desktop
```

| File | Purpose |
|---|---|
| `Set-ClientPolicy.ps1` | The policy: (a) corporate wallpaper, (b) `LabAdmin` (Administrators, Remote Desktop Users) + `LabUser` (Users), (c) password and lockout policy |
| `Install-PolicyAgent.ps1` | Client-side pull agent (scheduled task), run once per client |
| `Verify-ClientPolicy.ps1` | Peer verification + sign-off file + labelled screenshots |
| `Uninstall-PolicyAgent.ps1` | Removes the agent and lab accounts after the exam |
| `assets/` | Wallpaper for each policy version |

Lab account password (lab only): `SnaLab@2026!`

### Step 3 - Deploy the agent (Members 1, 2, 4)

Open **PowerShell as Administrator** and run one line (change `-MemberNo` to your number):

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q3-Route1-ClientPull/Install-PolicyAgent.ps1'))) -MemberNo 1
```

It installs the agent, applies policy v1.0 straight away and saves `Fig3.3_M<n>_AgentDeployed.png` to `Desktop\SNA-Lab-Evidence`.

### Step 4 - Live policy update demo

1. Each client opens a second PowerShell window and watches the agent live:
   ```powershell
   Get-Content C:\ProgramData\SNAPolicy\logs\agent.log -Wait -Tail 10
   ```
2. Member 3 pushes a new version (`$PolicyVersion = '2.0'`) to GitHub.
3. Within about 1 minute each client shows `GitHub change detected -> policy v2.0` and then `APPLIED`, and the wallpaper changes from blue (v1.0) to orange (v2.0).

### Step 5 - Peer Verification Protocol (Members 1, 2, 4)

**Option A, automatic (recommended).** PowerShell, run as Administrator:

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q3-Route1-ClientPull/Verify-ClientPolicy.ps1'))) -MemberNo 1 -MemberName 'Your Name'
```

This saves to `Desktop\SNA-Lab-Evidence`: `Q3_SignOff_M<n>_<PC>.txt`, `Fig3.5_M<n>_Verification.png`, `Fig3.5_M<n>_Wallpaper.png`.

**Option B, manual.** Type each command and check the result:

| # | Command | Expected |
|---|---|---|
| 1 | Look at the desktop | Corporate wallpaper showing the current policy version |
| 2 | `Get-LocalUser` | `LabAdmin` and `LabUser` listed, `Enabled = True` |
| 3 | `net localgroup Administrators` | contains `LabAdmin` |
| 4 | `net localgroup "Remote Desktop Users"` | contains `LabAdmin` |
| 5 | `net accounts` | Min length 8, max age 90, history 5, lockout threshold 5, duration 15 |
| 6 | `Get-ScheduledTask SNA-Lab-*` | 2 tasks, state `Ready` |
| 7 | `Get-Content C:\ProgramData\SNAPolicy\logs\agent.log -Tail 5` | latest version `APPLIED` |

### Q3 sign-off

| Member | Laptop | Wallpaper | Get-LocalUser | Policy version | Sign-off |
|---|---|---|---|---|---|
| Member 1 | | | | | |
| Member 2 | | | | | |
| Member 4 | | | | | |

### After the exam

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q3-Route1-ClientPull/Uninstall-PolicyAgent.ps1')))
```

---

## Q4 - Route 2 (Remote Target IP Matrix Push)

```
Member 4 laptop (Admin PowerShell)
  Invoke-RemotePolicyProbe.ps1 (pulled from GitHub)
     |  targets 192.168.88.10 - .13, ports 80 / 3389 / 22 / 8291
     |  WinRM 5985 as LabAdmin
     v
Client laptops  ->  defrag C: /U /V  (log in C:\SNA-Audit)  +  RDP / firewall audit
     |
     v
audit-logs/ComplianceAudit_<time>.json + .txt  (pushed to GitHub, ComplianceAudit_latest.json)
```

| File | Purpose |
|---|---|
| `Invoke-RemotePolicyProbe.ps1` | IP matrix sweep, port audit, remote defrag, RDP + firewall audit, consolidated JSON/TXT log |
| `Enable-ProbeTarget.ps1` | One-time client prep: WinRM for the lab subnet, LabAdmin, ping |
| `Verify-RemoteProbe.ps1` | Peer verification: defrag log on own laptop + own IP row in the audit matrix |
| `main.tf` | Optional Terraform trigger (`null_resource` + `local-exec`) |
| `audit-logs/` | Published compliance audits |

### Step 0 - Every client laptop (Members 1, 2, 3), PowerShell as Administrator

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q4-Route2-RemotePush/Enable-ProbeTarget.ps1')))
```

### Steps 1-4 - Member 4, PowerShell as Administrator

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q4-Route2-RemotePush/Invoke-RemotePolicyProbe.ps1')))
```

Terraform alternative (same folder as `main.tf`): `terraform init` then `terraform apply -auto-approve`

### Step 5 - Peer Verification Protocol (Members 1, 2, 3)

**Option A, automatic:**

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/01100001-0/SNA-Lab-GPO-Alternative/main/Q4-Route2-RemotePush/Verify-RemoteProbe.ps1'))) -MemberNo 1 -MemberName 'Your Name'
```

**Option B, manual:**

| # | Command | Expected |
|---|---|---|
| 1 | `Get-ChildItem C:\SNA-Audit` | a `defrag_C_<time>.log` file from the probe |
| 2 | `Get-Content C:\SNA-Audit\defrag_C_*.log` | verbose defrag report, `ExitCode : 0` |
| 3 | `ipconfig` | your 192.168.88.x address |
| 4 | Open `Q4-Route2-RemotePush/audit-logs/ComplianceAudit_latest.json` on GitHub | your IP with your hostname, OS build, RDP state and port status |

### Q4 sign-off

| Member | Laptop / IP | Defrag log seen | IP in audit matrix | Sign-off |
|---|---|---|---|---|
| Member 1 | | | | |
| Member 2 | | | | |
| Member 3 | | | | |
