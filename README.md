# SNA Lab - GPO Alternative

| Folder | Question | Owner |
|---|---|---|
| `Q3-Route1-ClientPull/` | Q3 - Route 1: central GitHub push, client listener agent, wallpaper and local policy enforcer | Member 3 |
| `Q4-Route2-RemotePush/` | Q4 - Route 2: remote target IP matrix, maintenance and compliance audit | Member 4 |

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
