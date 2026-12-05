# Windows-Preflight-Cleaner

🇫🇷 [Version française](README_FRENCH.md)

Self-contained PowerShell maintenance script for Windows 11. Safely cleans 40+ system/app caches, logs, temp files and WinSxS via DISM, flushes DNS, empties Recycle Bin. Ships with dry-run mode, 24-check self-test, opt-in groups for data-sensitive targets, exit codes and HTML/JSON reports for multi-machine deployment.

> No blind deletes, ever. An allow-list path guard rejects unsafe paths and any folder containing a junction/symlink, dry-run previews exactly what would happen first, targets that may hold user data are opt-in, and locked files are reported honestly instead of silently skipped.

---

## Table of contents

- [Overview](#overview)
- [Screenshots](#screenshots)
- [What it cleans](#what-it-cleans)
- [Opt-in targets](#opt-in-targets)
- [What it does NOT touch](#what-it-does-not-touch)
- [Prerequisites](#prerequisites)
- [First run](#first-run-step-by-step)
- [Desktop shortcut](#desktop-shortcut)
- [Parameters](#parameters)
- [Exit codes](#exit-codes)
- [Generated reports](#generated-reports)
- [Multi-machine deployment](#multi-machine-deployment)
- [Troubleshooting](#troubleshooting)

---

## Overview

`Windows-Preflight-Cleaner.ps1` cleans system and application caches, obsolete logs, multi-user temporary files, and Windows components (WinSxS via DISM) on a Windows 11 machine.

On every run, it:

- processes **36 fixed cleanup targets** plus 3 Steam targets (when Steam is detected), grouped into categories, plus dynamic targets (detected LibreWolf profiles, other Windows accounts present on the machine, and per-application WebView2 profiles when enabled) — some of them are [opt-in](#opt-in-targets);
- flushes the DNS cache and empties the Recycle Bin (measured before/after, filterable with `-SkipTargets`);
- runs a Windows component cleanup via DISM (`StartComponentCleanup`, with an optional `/ResetBase`), judged on its exit code;
- generates an **HTML report** (dark dashboard theme), a full **JSON export**, a **CSV history** export, and a **JSON baseline** used to compute a delta against the previous run;
- automatically purges old reports past a configurable retention period.

Designed to run both interactively (workstation) and silently (scheduled task, multi-machine deployment).

> **v5.3.0** — the script was renamed from `Nettoyage-Windows11-v5_2.ps1` to `Windows-Preflight-Cleaner.ps1` and fully translated to English (console output, HTML report, all 46 target names). It never parses localized command output (robocopy/DISM run in silent binary mode), so it works identically on French- and English-language Windows installs. All number formatting (GB/percentage) now uses an invariant, locale-independent decimal point.

> **v5.4.0** — security and reliability release based on a full audit. `robocopy /MIR` is now guarded against directory junctions/symlinks (it would otherwise delete the files at their destination), the path guard is an allow-list, `-OnlyTargets`/`-SkipTargets` also govern DNS Cache, Recycle Bin, DISM and Restore Point, the DISM / Recycle Bin / restore point results are verified instead of assumed, and the targets that can hold user data or diagnostics are now **opt-in**. See the [v5.4.0 release notes](https://github.com/NephVx2/Windows-Preflight-Cleaner/releases/tag/v5.4.0) for the complete list, including the behavior changes to review before updating a scheduled task.

---

## Screenshots

<p align="center">
  <img src="https://raw.githubusercontent.com/NephVx2/Windows-Preflight-Cleaner/main/screenshots/01_console-run-start.png" width="49%">
  <img src="https://raw.githubusercontent.com/NephVx2/Windows-Preflight-Cleaner/main/screenshots/06_html-report-dashboard.png" width="49%">
</p>

Left: a normal console run. Right: the HTML report's dashboard header (summary tiles, disk usage bar, trend across recent runs).

More screenshots (both console runs, the second run on an already-clean machine, and the full HTML report broken down section by section) are in the [`screenshots/`](https://github.com/NephVx2/Windows-Preflight-Cleaner/tree/main/screenshots) folder.

---

## What it cleans

Targets marked **opt-in** below are skipped by default (see [Opt-in targets](#opt-in-targets)). Targets of an application that is currently open are skipped too (see [Troubleshooting](#troubleshooting)).

<details>
<summary><strong>Windows Update</strong></summary>

| Target | Path |
|---|---|
| Windows Update | `C:\Windows\SoftwareDistribution\Download` |

`wuauserv` is stopped for the duration of the cleanup, then restarted **only if it was running beforehand**. The target is skipped while Windows servicing (`TiWorker.exe`) is running.
</details>

<details>
<summary><strong>Temporary files and system caches</strong></summary>

| Target | Path |
|---|---|
| User Temp | `%TEMP%` |
| Windows Temp | `C:\Windows\Temp` |
| DirectX Cache | `%LOCALAPPDATA%\D3DSCache` |
| Delivery Optimization | `C:\Windows\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache` |
| Explorer Thumbnails | `%LOCALAPPDATA%\Microsoft\Windows\Explorer` |
| WER ReportArchive | `C:\ProgramData\Microsoft\Windows\WER\ReportArchive` |
| WER ReportQueue | `C:\ProgramData\Microsoft\Windows\WER\ReportQueue` |
| WER Temp | `%LOCALAPPDATA%\Microsoft\Windows\WER\Temp` |
| CrashDumps | `%LOCALAPPDATA%\CrashDumps` |

**Opt-in:** DirectX Cache (`-IncludeShaderCaches`), Explorer Thumbnails (`-IncludeShellCaches`). Windows Temp is skipped while Windows servicing is running.
</details>

<details>
<summary><strong>Logs</strong></summary>

| Target | Path |
|---|---|
| WindowsUpdate Logs | `C:\Windows\Logs\WindowsUpdate` |
| CBS Logs | `C:\Windows\Logs\CBS` |
| DISM Logs | `C:\Windows\Logs\DISM` |
| Panther Setup Logs | `C:\Windows\Panther` |

**Opt-in** (`-IncludeDiagnosticLogs`): these logs explain failed updates and servicing errors. The CBS, DISM and WindowsUpdate logs are also skipped while Windows servicing is running (they are open and being written).
</details>

<details>
<summary><strong>Prefetch and memory dumps</strong></summary>

| Target | Path |
|---|---|
| Prefetch | `C:\Windows\Prefetch` |
| Memory Dumps (Minidump) | `C:\Windows\Minidump` |
| MEMORY.DMP | `C:\Windows\MEMORY.DMP` |

**Prefetch is opt-in** (`-IncludePrefetch`): it is often disabled already (the script then reports `EnablePrefetcher=0`), and clearing it slows the next boots and application launches on a non-SSD system drive (the script warns). The memory dumps are cleaned by default.
</details>

<details>
<summary><strong>Unit system caches</strong></summary>

| Target | Path |
|---|---|
| IconCache.db | `%LOCALAPPDATA%\IconCache.db` |
| FNTCACHE.DAT | `C:\Windows\System32\FNTCACHE.DAT` |

Both targets are **opt-in** (`-IncludeShellCaches`). The `FontCache` service is stopped for the duration of the cleanup, then restarted **only if it was running beforehand**.
</details>

<details>
<summary><strong>Developer tools</strong></summary>

| Target | Path |
|---|---|
| npm cache | `%APPDATA%\npm-cache` |
| pip cache | `%LOCALAPPDATA%\pip\Cache` |
| cargo cache | `%USERPROFILE%\.cargo\registry\cache` |
| VS Code Cache | `%APPDATA%\Code\Cache` |
| VS Code CachedData | `%APPDATA%\Code\CachedData` |
| VS Code Logs | `%APPDATA%\Code\logs` |
| VS Code GPUCache | `%APPDATA%\Code\GPUCache` |

The VS Code targets are skipped while VS Code is open.
</details>

<details>
<summary><strong>WebView2</strong></summary>

Chromium component independent from Edge, used by Widgets, Photos, PC Manager and various apps for embedded web rendering — cache only, regenerates automatically.

**Opt-in** (`-IncludeWebView2`). WebView2 caches are **per application** (`<app>\EBWebView\Default\...`), not in one shared folder, so the script enumerates every `EBWebView` profile found under `%LOCALAPPDATA%` and creates one target per cache folder found (the generic `EdgeWebView\User Data` path used by v5.3.x did not exist and matched nothing).

| Target | Path |
|---|---|
| WebView2 Cache [app] | `<app>\EBWebView\Default\Cache` |
| WebView2 Code Cache [app] | `<app>\EBWebView\Default\Code Cache` |
| WebView2 GPUCache [app] | `<app>\EBWebView\Default\GPUCache` |
</details>

<details>
<summary><strong>Recent access history</strong></summary>

Start Menu / Taskbar JumpLists — **opt-in** (`-IncludeJumpLists`). **Warning:** `AutomaticDestinations` also stores your **pinned** items (Quick Access pins, taskbar jump list pins), which are lost when these folders are cleared; Windows only rebuilds the default pins.

| Target | Path |
|---|---|
| Automatic JumpLists | `%APPDATA%\Microsoft\Windows\Recent\AutomaticDestinations` |
| Custom JumpLists | `%APPDATA%\Microsoft\Windows\Recent\CustomDestinations` |
</details>

<details>
<summary><strong>NVIDIA</strong></summary>

| Target | Path |
|---|---|
| NVIDIA DXCache | `%LOCALAPPDATA%\NVIDIA\DXCache` |
| NVIDIA GLCache | `%LOCALAPPDATA%\NVIDIA\GLCache` |
| NVIDIA OptixCache | `%LOCALAPPDATA%\NVIDIA\OptixCache` |

**Opt-in** (`-IncludeShaderCaches`): games recompile shaders on their next launch.
</details>

<details>
<summary><strong>Spotify</strong></summary>

| Target | Path |
|---|---|
| Spotify Storage Cache | `%LOCALAPPDATA%\Spotify\Storage` |
| Spotify Data Cache | `%LOCALAPPDATA%\Spotify\Data` |

**Spotify Storage Cache is opt-in** (`-IncludeOfflineDownloads`): the Storage folder holds the cache **and** your offline downloads. Spotify Data Cache is cleaned by default. Both are skipped while Spotify is open.
</details>

<details>
<summary><strong>Steam</strong> (conditional — only if detected via <code>HKCU:\Software\Valve\Steam</code>)</summary>

| Target | Path |
|---|---|
| Steam AppCache | `<Steam folder>\appcache` |
| Steam HtmlCache | `%LOCALAPPDATA%\Steam\htmlcache` (legacy: `<Steam folder>\htmlcache`) |
| Steam incomplete downloads | `<Steam folder>\steamapps\downloading` |

**Steam incomplete downloads is opt-in** (`-IncludeOfflineDownloads`): it holds the resume data of paused downloads. All Steam targets are skipped while Steam is open.
</details>

<details>
<summary><strong>Browsers</strong></summary>

| Target | Path |
|---|---|
| Brave Cache | `%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\Default\Cache` |
| Brave Code Cache | `%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\Default\Code Cache` |
| Brave GPU Cache | `%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\Default\GPUCache` |
| LibreWolf Cache [profile] | one Cache/StartupCache pair generated per LibreWolf profile detected automatically on the machine (0, 1, or several); read under `%LOCALAPPDATA%\LibreWolf\Profiles\<profile>` |
| LibreWolf StartupCache [profile] | — |

Brave and LibreWolf targets are skipped while the browser has a visible window (`-ForceRunningApps` overrides this).
</details>

<details>
<summary><strong>Multi-user temp profiles</strong> (dynamic target)</summary>

| Target | Path |
|---|---|
| Temp [account_name] | `C:\Users\<account>\AppData\Local\Temp` for every Windows account present on the machine other than the current user |
</details>

<details>
<summary><strong>Non-target actions</strong> (run on every execution; only simulated in <code>-DryRun</code> mode)</summary>

| Action | Detail |
|---|---|
| DNS Cache | `ipconfig /flushdns` (exit code checked) |
| Recycle Bin | full purge (all fixed drives, current user), **measured before/after**: reported as emptied only when it is actually empty. Still enabled by default; keep it with `-SkipTargets "Recycle Bin"` |
| System Restore Point | optional, `-CreateRestorePoint` — reported as created only if a **new restore point exists afterwards** (otherwise `not created`; Windows' 1-checkpoint-per-24h throttle for `MODIFY_SETTINGS` applies) |
| DISM StartComponentCleanup | cleans up old WinSxS component versions, **judged on its exit code** (0 or 3010 = success, anything else = failure and exit code 1). Skipped while Windows servicing is running. With `-ResetBase` (separate option, requires interactive confirmation): **permanently** removes old component versions — no update rollback possible afterwards |

These four actions are named targets (`DNS Cache`, `Recycle Bin`, `Restore Point`, `DISM StartComponentCleanup`): they honor `-SkipTargets` and `-OnlyTargets` like any folder target.
</details>

---

## Opt-in targets

Targets that can hold **user data** or **diagnostic value**, or whose benefit is negligible compared with their cost, are skipped by default. The console still lists them (`» skipped (opt-in: -Include...)`), so you always see what was left out. Enable a group with its switch, enable all of them with `-IncludeAll`, or simply name a target in `-OnlyTargets` to process it.

| Switch | Targets | Why it is opt-in |
|---|---|---|
| `-IncludePrefetch` | Prefetch | Often disabled already; clearing it slows boots and launches on a non-SSD system drive (the script warns) |
| `-IncludeOfflineDownloads` | Spotify Storage Cache, Steam incomplete downloads | **User data**: offline tracks, paused game downloads |
| `-IncludeJumpLists` | Automatic / Custom JumpLists | They store your pinned items |
| `-IncludeDiagnosticLogs` | CBS, DISM, WindowsUpdate, Panther logs | They explain failed updates |
| `-IncludeShaderCaches` | DirectX Cache, NVIDIA caches | Games recompile shaders; negligible gain |
| `-IncludeShellCaches` | Explorer Thumbnails, IconCache.db, FNTCACHE.DAT | Rebuilt by Windows within minutes: little real gain |
| `-IncludeWebView2` | Per-application WebView2 caches | New scope, enumerated at run time |
| `-IncludeAll` | All of the above | **Includes the user-data groups** (offline downloads, pinned jump lists) |

Two other conditions skip a target, with a message explaining why:

- **The application is open**: Brave, LibreWolf, Spotify, Steam and VS Code caches are skipped while the application has a visible window (a background-only process does not count). Use `-ForceRunningApps` to clean anyway.
- **Windows servicing is running** (`TiWorker.exe`): the Windows Update download cache, `C:\Windows\Temp`, the CBS / DISM / WindowsUpdate logs and DISM are skipped, because they are in use and deleting them would lose the diagnostics needed if the servicing fails.

---

## What it does NOT touch

- **No documents, photos, projects, or user files** — only caches, logs, and temporary files that are automatically regenerated by Windows or the relevant applications. The only groups that can affect user data (`-IncludeOfflineDownloads`, `-IncludeJumpLists`) are opt-in and never enabled by default.
- **No browser data other than the cache** — browsing history, saved passwords, bookmarks, cookies, open sessions: all left untouched.
- **The Windows registry is never modified.**
- An internal safety guard (`Test-SafeCleanupPath`) only accepts local, allow-listed locations (the Windows folders the script cleans, `%LOCALAPPDATA%`, `%APPDATA%`, `.cargo`, the detected Steam folder, other accounts' `Temp`) at least 2 levels below a drive root. It refuses protected roots (your profile, `AppData`, `ProgramData`, `C:\Windows`, `System32`), UNC paths, `..` segments, and a `%TEMP%` redirected to your profile.
- Before any deletion, every folder is scanned **without following links**: a target that contains a directory junction or symlink — or a folder that cannot be inspected — is **refused** (`! SAFETY`). `robocopy /MIR` would otherwise purge *through* the link and delete the files at its destination.

---

## Prerequisites

- Windows 11 (also works on Windows 10, not the primary target for testing).
- PowerShell 5.1 (built into Windows) or PowerShell 7+.
- Administrator rights. The script self-elevates if launched from a non-admin session (UAC prompt).
- `robocopy.exe` and `DISM.exe` present (built into Windows by default).
- The reports folder must be writable: `%USERPROFILE%\Desktop\Maintenance_Reports\Windows-Preflight-Cleaner` (automatically created on first run if missing).
- If the script is digitally signed (recommended in environments using `-ExecutionPolicy AllSigned`/`RemoteSigned`): the signing certificate must be trusted on the target machine, otherwise PowerShell will refuse to run it.

---

## First run (step by step)

1. Copy `Windows-Preflight-Cleaner.ps1` to the target machine (for example into a `C:\Scripts\Maintenance` folder).

2. Open a PowerShell terminal — preferably as Administrator. This isn't required (the script self-elevates on its own if you don't), but launching it directly via "Run as administrator" opens the modern Windows Terminal window instead of the classic console (`conhost`), with cleaner font rendering and less risk of visual misalignment if you resize the window mid-run (see [Troubleshooting](#troubleshooting)).

   Then go to the folder that contains the script (adjust the path; keep the quotes if it contains spaces):

   ```powershell
   cd "$HOME\Downloads"
   ```

3. **Unblock the script** if you downloaded it from the Internet. Windows flags downloaded files, and PowerShell's execution policy (`RemoteSigned`, for example) refuses to run a flagged script. From the script's folder:

   ```powershell
   Unblock-File .\Windows-Preflight-Cleaner.ps1
   ```

   If PowerShell says instead that running scripts is disabled on this system (the Windows default policy is `Restricted`), allow scripts for the current account first (the change applies to this account only, not to the whole machine):

   ```powershell
   Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
   ```

   Still blocked? See the [step-by-step guide](https://github.com/NephVx2/Script-blocked-Look-at-this).

4. Check system prerequisites **without cleaning anything**:

   ```powershell
   .\Windows-Preflight-Cleaner.ps1 -SelfTest
   ```

   Runs 24 automated checks (admin rights, presence of robocopy/DISM, required services, internal script functions, safety guard and junction refusal, filters, elevation relay) and displays PASS/FAIL for each. The script exits without touching any files. Expected exit code: `0` (see [Exit codes](#exit-codes)).

5. Run a **full simulation** before the first real cleanup, to preview what would be removed without removing anything:

   ```powershell
   .\Windows-Preflight-Cleaner.ps1 -DryRun
   ```

   Calculates potential gains per target, generates an HTML report flagged `[SIMULATION MODE]`, and performs no deletion, no DISM run, and no DNS flush or Recycle Bin emptying. It never overwrites the baseline of your last real run. Opt-in targets appear as `» skipped (opt-in: ...)`; add `-IncludeAll` to simulate them too.

6. Read the generated HTML report (the script offers to open it automatically, unless `-Silent` is used) to confirm the targets and estimated volumes make sense on this particular machine.

7. Run the **first real cleanup**:

   ```powershell
   .\Windows-Preflight-Cleaner.ps1
   ```

   Answer the interactive prompts (open report, final ENTER confirmation). The full cleanup typically takes under 10 seconds excluding DISM (`StartComponentCleanup` can take several minutes depending on the state of the WinSxS folder).

8. *(Optional, for automated deployment)* once the behavior has been validated manually, schedule the run via Windows Task Scheduler with `-Silent` (see [Multi-machine deployment](#multi-machine-deployment)).

---

## Desktop shortcut

For a machine you'll clean by hand every so often, a desktop shortcut is faster than opening a terminal each time.

1. Right-click the Desktop → **New** → **Shortcut**.
2. In **"Type the location of the item"**, paste one of the two commands below (pick the one for your PowerShell version — see the flag table for what each part actually does), then **Next** → give it a name → **Finish**.

| PowerShell version | Command |
|---|---|
| **PowerShell 7+** (`pwsh.exe`, separate install) | `pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "C:\path\to\Windows-Preflight-Cleaner.ps1"` |
| **Windows PowerShell 5.1** (`powershell.exe`, built into every Windows install, no setup needed) | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\path\to\Windows-Preflight-Cleaner.ps1"` |

The script itself works identically either way (its `-SelfTest` checks compatibility with both editions) — use whichever PowerShell you already have. If you're not sure, `powershell.exe` is always present and needs no extra step.

**What the command actually does, flag by flag:**

| Flag | What it does |
|---|---|
| `pwsh.exe` / `powershell.exe` | The PowerShell engine itself — PowerShell 7+ or the Windows-native 5.1, respectively. |
| `-NoProfile` | Skips loading your personal PowerShell profile script (`$PROFILE`) on startup. Faster, and avoids any custom function/alias/module you've set up interfering with the script's own environment. |
| `-ExecutionPolicy Bypass` | Overrides the execution policy for **this one process only** — it does not change your system-wide policy. Needed because scripts downloaded from the internet are tagged with the "Mark of the Web" and the common `RemoteSigned` policy blocks them from running otherwise. |
| `-File "..."` | Runs this specific `.ps1` file with the given path. |

The script re-elevates itself (UAC prompt) on its own when it detects it isn't running as Administrator, so nothing in the shortcut itself needs a "Run as administrator" checkbox to *work*.

**That said, a plain double-click still opens the classic console window (`conhost`)**, which has slightly rougher font rendering than the modern Windows Terminal window Explorer's own **"Run as administrator"** uses — and can occasionally misalign already-printed lines if you resize the window mid-run (cosmetic only, see [Troubleshooting](#troubleshooting)). If you'd rather have the nicer rendering from the start, right-click the shortcut and choose **"Run as administrator"** instead of double-clicking it — functionally identical, just a better-looking window.

---

## Parameters

| Parameter | Description |
|---|---|
| `-Silent` | Suppresses interactive prompts (`-ResetBase` confirmation, final ENTER pause) and does not automatically open the HTML report. Use consistently for scheduled tasks. |
| `-DryRun` | Simulation mode: calculates potential gains without deleting anything, without running DISM, and without flushing DNS/Recycle Bin. The baseline is not overwritten; the history CSV row is flagged `DryRunMode=True` and ignored by the trend. |
| `-SelfTest` | Checks prerequisites and 10 internal script functions (formatting, safety guard, file lock detection, JSON/CSV round-trip, LibreWolf/Steam detection), then exits without cleaning. 24 checks total (v5.4.0 adds the allow-list guard, redirected `%TEMP%`, filters and opt-in, junction refusal, report purge, elevation relay, native stderr handling). |
| `-CreateRestorePoint` | Creates a system restore point before the DISM cleanup. Subject to Windows' 1-checkpoint-per-24h throttle for `MODIFY_SETTINGS` (the result is verified: a new restore point must exist afterwards, otherwise `not created` is reported — normal Windows behavior, not a bug). |
| `-ResetBase` | Adds `/ResetBase` to the DISM cleanup: **permanently** removes old WinSxS component versions. No update rollback possible afterwards. Requires interactive confirmation unless `-Silent` is used. |
| `-SkipTargets "Name1","Name2"` | List of target names to skip (exact names as shown in the console; a comma-separated list in one value is accepted). Also covers `DNS Cache`, `Recycle Bin`, `DISM StartComponentCleanup` and `Restore Point`. A typo that matches no real target triggers an explicit warning at the end of the run. |
| `-OnlyTargets "Name1","Name2"` | List of target names to process exclusively (all others skipped, **including** `DNS Cache`, `Recycle Bin` and DISM). Naming an opt-in target enables it. Same typo detection as `-SkipTargets`. |
| `-RetainReportsDays <number>` | Days HTML/JSON/Transcript reports are retained before automatic purge (default: `60`). CSV history and JSON baseline are never purged. Use `0` to disable the purge. |
| `-IncludePrefetch` | Opt-in: also clears `C:\Windows\Prefetch` (warns on a non-SSD system drive). |
| `-IncludeDiagnosticLogs` | Opt-in: also deletes the CBS, DISM, WindowsUpdate and Panther logs. |
| `-IncludeShaderCaches` | Opt-in: also clears the DirectX and NVIDIA shader caches. |
| `-IncludeShellCaches` | Opt-in: also clears the Explorer icon/thumbnail caches, `IconCache.db` and `FNTCACHE.DAT`. |
| `-IncludeJumpLists` | Opt-in: also clears the jump lists. **Removes pinned items.** |
| `-IncludeOfflineDownloads` | Opt-in: also clears Spotify Storage (cache **and** offline downloads) and Steam incomplete downloads. **User data.** |
| `-IncludeWebView2` | Opt-in: also clears the per-application WebView2 caches. |
| `-IncludeAll` | Enables every opt-in group above, **including the user-data groups**. |
| `-ForceRunningApps` | Also cleans the caches of an application that is currently open (Brave, LibreWolf, Spotify, Steam, VS Code). By default such targets are skipped. |

**Examples:**

```powershell
.\Windows-Preflight-Cleaner.ps1 -DryRun
.\Windows-Preflight-Cleaner.ps1 -Silent -SkipTargets "Recycle Bin","Steam AppCache"
.\Windows-Preflight-Cleaner.ps1 -CreateRestorePoint -ResetBase
.\Windows-Preflight-Cleaner.ps1 -RetainReportsDays 30
.\Windows-Preflight-Cleaner.ps1 -IncludeShaderCaches -IncludeWebView2
.\Windows-Preflight-Cleaner.ps1 -DryRun -IncludeAll
```

---

## Exit codes

Useful for integrating the script into multi-machine monitoring without parsing the text transcript.

| Code | Meaning |
|---|---|
| `0` | Full run completed, nothing to report |
| `1` | Run completed but locked/protected targets were detected (files in use during cleanup), a target was refused by the safety guard, the DISM cleanup failed, **or** `-SelfTest` failed |
| `2` | Unhandled fatal error (caught by a global safety net that displays the error message before exiting) |

A normal run can end with `1` when a file in `%TEMP%` is held open by a running application.

Check after a run:

```powershell
echo $LASTEXITCODE
```

---

## Generated reports

On every run (including `-DryRun`, and partially `-SelfTest`), the script writes to:

```
%USERPROFILE%\Desktop\Maintenance_Reports\Windows-Preflight-Cleaner\
```

| File | Content |
|---|---|
| `Windows-Preflight-Cleaner-YYYY-MM-DD_HH-mm-ss.html` | Visual report: summary tiles, disk usage bar, 10-run trend, per-target detail with color-coded status, action log |
| `Windows-Preflight-Cleaner-YYYY-MM-DD_HH-mm-ss.json` | Full export of all run data |
| `Transcript-YYYY-MM-DD_HH-mm-ss.log` | Raw PowerShell transcript |
| `Windows-Preflight-Cleaner-History.csv` | Cumulative history (append-only), never purged |
| `Windows-Preflight-Cleaner-Baseline.json` | State of the last real run, used to compute the delta on the next run, never purged, never overwritten by `-DryRun` |
| `Windows-Preflight-Cleaner-crash.log` | Only written after an unhandled fatal error (exit code `2`) |

HTML/JSON/Transcript reports older than `-RetainReportsDays` (60 days by default) are purged automatically at the end of the run (the baseline and the history are never candidates).

The headline figure of the report is labelled **Free space change**: it is a signed free-space delta (it can be negative, and includes whatever else wrote to the disk meanwhile), whereas **Recovered** is the sum of the per-target gains.

In the HTML report, each target displays a status badge:

| Badge | Meaning |
|---|---|
| ✅ green | Cleaned |
| 🟡 `~` | Partially cleaned (partly locked/protected) |
| 🔴 `!` | Locked or protected (nothing could be removed) |
| ⬜ `-` | Already empty |
| 🟡 `≈` | Simulation (`-DryRun` only) |

---

## Multi-machine deployment

The script is self-contained (no external dependencies other than `robocopy.exe` and `DISM.exe`, both built into Windows).

1. **Distribute** the `.ps1` file (network copy, GPO, deployment tool, or a clone of this repository) to a local folder on each machine.

2. **Trust the signing certificate** if a strict execution policy is enforced (`-ExecutionPolicy AllSigned`/`RemoteSigned`) — either "Trusted Root Certification Authorities" or "Trusted Publishers", depending on the policy in place. Otherwise PowerShell refuses to run it.

3. **Run `-SelfTest` first** on each machine to validate prerequisites before any real cleanup. The exit code makes this easy to automate.

4. **Schedule via Windows Task Scheduler** (or your enterprise equivalent), with `-Silent` mandatory to avoid getting stuck on an interactive prompt:

   | Field | Value |
   |---|---|
   | Program/script | `pwsh.exe` (or `powershell.exe`) |
   | Arguments | `-NoProfile -ExecutionPolicy Bypass -File "C:\Scripts\Maintenance\Windows-Preflight-Cleaner.ps1" -Silent` |
   | Run with highest privileges | Yes (required for administrator rights) |

   **Opt-in groups:** targets that can hold user data are opt-in. `-IncludeAll` enables all of them, including offline downloads and pinned jump lists: avoid it in a scheduled task unless that is intended. Browser/application caches are skipped while the application has a visible window, so schedule the task for a time when the machine is idle.

5. **Monitor via `$LASTEXITCODE`** rather than parsing the transcript: a code of `1` or `2` warrants a manual check or an alert in your monitoring tool (a code of `1` can also occur on a normal run when a file in `%TEMP%` is held open by a running application).

6. The CSV history and JSON baseline are **local to each machine** (stored in the profile of the user running the script) — no data is centralized automatically. A centralized rollup (network share, JSON collection) is left to be implemented separately if a consolidated multi-machine view is needed.

---

## Troubleshooting

<details>
<summary><strong>A target shows up red (!) or yellow (~) in the report</strong></summary>

Some files were open in an application at the time of cleanup (e.g. a browser running while its cache was being cleaned). Close the relevant application and re-run the script to finish cleaning that target. The end-of-run summary lists the affected targets along with the exact amount of space that could not be recovered.

<p align="center">
  <img src="https://raw.githubusercontent.com/NephVx2/Windows-Preflight-Cleaner/main/screenshots/09_html-report-detail-table-locked.png" width="80%">
</p>

The detail table (above) and the action log both flag partial (`~`) and locked (`!`) targets with a left border and an explicit item count, e.g. `VS Code Logs : partial cleanup (41 removed, 29 locked)`.
</details>

<details>
<summary><strong><code>-OnlyTargets</code> or <code>-SkipTargets</code> seems to do nothing</strong></summary>

Double-check the exact target name spelling (see [What it cleans](#what-it-cleans), or the names shown in the console during a normal run). The script displays an explicit warning at the end of the run if a provided name matches no real target. These parameters also govern `DNS Cache`, `Recycle Bin`, `DISM StartComponentCleanup` and `Restore Point`, and a comma-separated list in a single value is accepted.
</details>

<details>
<summary><strong><code>-SelfTest</code> reports a FAIL</strong></summary>

Read the label of the failing test: it generally points to a missing system prerequisite (admin rights, a stopped Windows service, robocopy/DISM missing from a restricted environment, a non-writable reports folder). Fix the prerequisite, then re-run `-SelfTest`.
</details>

<details>
<summary><strong>The system restore point consistently fails</strong></summary>

Normal Windows behavior if a checkpoint was already created within the last 24 hours for the `MODIFY_SETTINGS` type (Windows throttling, not a script bug). The script verifies that a new restore point exists afterwards and reports `not created` otherwise.
</details>

<details>
<summary><strong>The measured disk gain is close to 0 even though items were deleted</strong></summary>

Normal: Windows can reclaim freed space almost instantly for its own purposes (disk cache, temporary system files generated in parallel). Refer instead to the per-target "Gain" column in the HTML report, which precisely measures the space freed for each cleaned folder. The headline figure is labelled **Free space change**: it is a signed free-space delta and can be negative.
</details>

<details>
<summary><strong>Lines look misaligned after resizing the console window</strong></summary>

Resizing the console mid-run (or after completion, before closing it) can visually misalign already-printed lines. This is an inherent `conhost`/Windows Terminal reflow limitation, not a script bug: each console line is built from several separate colored `Write-Host` segments, and the terminal host doesn't always redraw them correctly against a new width. Purely cosmetic — the actual data (HTML/JSON/CSV/transcript) is unaffected either way. Avoid resizing the window while the script is running, or use "Run as administrator" instead of a plain double-click, which renders through the more reflow-friendly Windows Terminal (see [Desktop shortcut](#desktop-shortcut)).
</details>

<details>
<summary><strong>A target shows <code>» skipped (...)</code></strong></summary>

The message gives the reason:

- `opt-in: -Include...` — the target belongs to an opt-in group; enable it with the switch shown, `-IncludeAll`, or by naming it in `-OnlyTargets` (see [Opt-in targets](#opt-in-targets)).
- `<app> is open - close it or use -ForceRunningApps` — the application has a visible window. Close it and re-run, or pass `-ForceRunningApps`.
- `Windows servicing in progress: TiWorker.exe is running` — Windows is installing or cleaning up components. Re-run a few minutes later (DISM itself starts `TiWorker.exe`, so two runs in a row can trigger this).
- `-SkipTargets` / `outside -OnlyTargets` — your own filters.
</details>

<details>
<summary><strong>A target shows <code>! SAFETY ... target refused</code></strong></summary>

The target contains a directory junction or symlink (or a folder that cannot be inspected), or its path is not on the allow-list. The script refuses it on purpose: `robocopy /MIR` would purge through the link and delete files at its destination. The message names the link found. Remove the link, or leave the target alone. A refusal ends the run with exit code `1`.
</details>

<details>
<summary><strong>The script exits with code 1 although the run looked fine</strong></summary>

Usually a file in `%TEMP%` held open by a running application (the `User Temp` line shows `~ ... locked/protected`). Close the application and re-run, or ignore it: the end-of-run summary lists what was not reclaimed.
</details>

---

<sub>Windows-Preflight-Cleaner v5.4.0 — built and hardened through iterative real-machine testing.</sub>
