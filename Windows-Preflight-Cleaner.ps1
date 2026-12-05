<#
.SYNOPSIS
    Windows-Preflight-Cleaner v5.4.0 - Windows 11 maintenance and cleanup suite

.DESCRIPTION
    Cleans system and application caches, stale logs, multi-user temp files and
    WinSxS components. Generates an HTML report (dark theme, dashboard-style:
    summary tiles, disk usage bar, Top Gains, system info, trend across recent
    runs, duration per target), a CSV history export, a complete JSON export,
    and a JSON baseline enabling a delta calculation against the previous run.
    Automatically purges old reports beyond -RetainReportsDays.

    Targets that can hold user data or diagnostic value are OPT-IN (shown in the
    console as "skipped (opt-in: -Include...)"): Prefetch, offline downloads
    (Spotify Storage, Steam incomplete downloads), jump lists, diagnostic logs,
    shader caches, shell caches and per-application WebView2 caches. Enable them
    with the matching -Include... switch, with -IncludeAll, or by naming the
    target in -OnlyTargets.

.PARAMETER Silent
    Suppresses interactive prompts (ResetBase confirmation, ENTER pause) and
    does not automatically open the HTML report in the browser (useful for a
    scheduled task).

.PARAMETER DryRun
    Simulation mode: computes potential gains without deleting anything or
    running DISM. The baseline is NOT overwritten; the history CSV row is
    flagged DryRunMode=True and ignored by the trend sparkline.

.PARAMETER SelfTest
    Checks prerequisites (admin rights, robocopy, DISM, reports folder write
    access, services) and runs the internal unit tests (safety guard, filters,
    junction refusal, CSV parsing, report purge, elevation relay), then exits
    without performing any cleanup.

.PARAMETER CreateRestorePoint
    Creates a system restore point before the DISM cleanup. The result is
    verified (a new restore point must exist afterwards); Windows' 1 point/24h
    throttle for the MODIFY_SETTINGS type is reported as "not created".

.PARAMETER ResetBase
    Adds /ResetBase to the DISM cleanup: PERMANENTLY removes old versions of
    WinSxS components (no more update rollback possible). Asks for interactive
    confirmation unless -Silent is used.

.PARAMETER SkipTargets
    List of target names to skip (see the names shown in the console, e.g.
    "npm Cache"). Also covers "DNS Cache", "Recycle Bin", "DISM
    StartComponentCleanup" and "Restore Point". A comma-separated list in a
    single value is accepted.

.PARAMETER OnlyTargets
    List of target names to process exclusively (all others, including
    "DNS Cache", "Recycle Bin" and "DISM StartComponentCleanup", are skipped).
    Naming an opt-in target here enables it.

.PARAMETER RetainReportsDays
    Number of days to retain HTML/JSON/Transcript reports before automatic
    purge at the end of the run (default: 60). The history CSV and the JSON
    baseline are never purged. Use -RetainReportsDays 0 to disable the purge.

.PARAMETER IncludePrefetch
    Opt-in: also clears C:\Windows\Prefetch. Warns when the system drive is not
    an SSD (HDD/unknown), where this slows the next boots and application launches.

.PARAMETER IncludeDiagnosticLogs
    Opt-in: also deletes the CBS, DISM, WindowsUpdate and Panther logs (the logs
    that explain failed updates).

.PARAMETER IncludeShaderCaches
    Opt-in: also clears the DirectX and NVIDIA shader caches (games recompile
    shaders on their next launch).

.PARAMETER IncludeShellCaches
    Opt-in: also clears the Explorer icon/thumbnail caches, IconCache.db and
    FNTCACHE.DAT (rebuilt by Windows within minutes).

.PARAMETER IncludeJumpLists
    Opt-in: also clears the jump lists. WARNING: this removes pinned items
    (Quick Access pins, taskbar jump list pins).

.PARAMETER IncludeOfflineDownloads
    Opt-in: also clears the Spotify Storage folder (cache AND offline
    downloads) and the Steam incomplete downloads (resume data of paused
    downloads). WARNING: user data.

.PARAMETER IncludeWebView2
    Opt-in: also clears the Cache / Code Cache / GPUCache folders of every
    per-application WebView2 profile found under %LOCALAPPDATA%.

.PARAMETER IncludeAll
    Enables every opt-in group above (closest to the pre-5.4 behavior).

.PARAMETER ForceRunningApps
    Also cleans the caches of an application that is currently open (Brave,
    LibreWolf, Spotify, Steam, VS Code). By default such targets are skipped.

.EXAMPLE
    .\Windows-Preflight-Cleaner.ps1 -DryRun
    Full simulation with no deletions, to preview the gains.

.EXAMPLE
    .\Windows-Preflight-Cleaner.ps1 -Silent -SkipTargets "Recycle Bin","Steam AppCache"
    Silent run (scheduled task) skipping two sensitive targets.

.EXAMPLE
    .\Windows-Preflight-Cleaner.ps1 -CreateRestorePoint -ResetBase
    Isolated run with a restore point and a permanent WinSxS purge (confirmation required).

.EXAMPLE
    .\Windows-Preflight-Cleaner.ps1 -RetainReportsDays 30
    Standard run, keeps only 30 days of reports instead of 60.

.EXAMPLE
    .\Windows-Preflight-Cleaner.ps1 -IncludeShaderCaches -IncludePrefetch
    Standard run plus two opt-in groups.

.NOTES
    Author  : Nephren
    Version : 5.4.0
    To be signed via Manage-ScriptSignatures.ps1 before production use.

.NOTES
    Exit codes (useful for monitoring via Scheduled Task):
      0 = complete run, nothing to report
      1 = complete run but with locked/protected targets, a target refused by the
          safety guard, a failed DISM cleanup, or SelfTest failed
      2 = unhandled fatal error
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [switch]$Silent,
    [switch]$DryRun,
    [switch]$SelfTest,
    [switch]$CreateRestorePoint,
    [switch]$ResetBase,
    [string[]]$SkipTargets,
    [string[]]$OnlyTargets,
    [int]$RetainReportsDays = 60,
    [switch]$IncludePrefetch,
    [switch]$IncludeDiagnosticLogs,
    [switch]$IncludeShaderCaches,
    [switch]$IncludeShellCaches,
    [switch]$IncludeJumpLists,
    [switch]$IncludeOfflineDownloads,
    [switch]$IncludeWebView2,
    [switch]$IncludeAll,
    [switch]$ForceRunningApps
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$ScriptVersion = "5.4.0"

# -SkipTargets / -OnlyTargets: with "-File", a comma-joined value ("A,B") arrives as ONE
# element, and the elevation relay below passes arrays that way. Split on commas (no
# target name contains one) so both forms behave like -SkipTargets "A","B".
if ($SkipTargets) { $SkipTargets = @($SkipTargets | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
if ($OnlyTargets) { $OnlyTargets = @($OnlyTargets | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }

# Opt-in groups (see .DESCRIPTION). A target of a disabled group is skipped unless it is
# named in -OnlyTargets.
$script:OptInEnabled = @{
    Prefetch         = [bool]($IncludePrefetch.IsPresent         -or $IncludeAll.IsPresent)
    DiagnosticLogs   = [bool]($IncludeDiagnosticLogs.IsPresent   -or $IncludeAll.IsPresent)
    ShaderCaches     = [bool]($IncludeShaderCaches.IsPresent     -or $IncludeAll.IsPresent)
    ShellCaches      = [bool]($IncludeShellCaches.IsPresent      -or $IncludeAll.IsPresent)
    JumpLists        = [bool]($IncludeJumpLists.IsPresent        -or $IncludeAll.IsPresent)
    OfflineDownloads = [bool]($IncludeOfflineDownloads.IsPresent -or $IncludeAll.IsPresent)
    WebView2         = [bool]($IncludeWebView2.IsPresent         -or $IncludeAll.IsPresent)
}

# Builds the argument list of the elevated relaunch from the bound parameters, so that
# every parameter is relayed (v5.3.10 silently dropped -RetainReportsDays). Arrays are
# relayed as ONE comma-joined value, which the normalisation above splits back.
function Get-RelayArguments {
    param([System.Collections.IDictionary]$Bound, [string]$ScriptPath)
    $relay = New-Object System.Collections.Generic.List[string]
    foreach ($a in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ScriptPath)) { $relay.Add($a) }
    foreach ($key in $Bound.Keys) {
        $v = $Bound[$key]
        if ($v -is [System.Management.Automation.SwitchParameter]) {
            if ($v.IsPresent) { $relay.Add("-$key") }
        } elseif ($v -is [System.Array]) {
            $relay.Add("-$key")
            $relay.Add((@($v | ForEach-Object { [string]$_ }) -join ','))
        } else {
            $relay.Add("-$key")
            $relay.Add([string]$v)
        }
    }
    return ,$relay
}

# Global safety net: any terminating error not caught locally (i.e. not
# handled by the existing try/catch blocks) bubbles up here instead of
# crashing silently with an ambiguous exit code. Lets a Scheduled Task /
# multi-machine monitoring setup tell apart a genuine failure (code 2) from
# a normal run (code 0) or a run with locked targets (code 1).
# The crash log goes to the reports folder once it exists (it used to be written to
# %TEMP%, which the "User Temp" target erased on the next run).
trap {
    $crashLog = Join-Path $env:TEMP "Windows-Preflight-Cleaner-crash.log"
    try {
        $rf = Get-Variable -Name ReportFolder -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        if ($rf -and (Test-Path -LiteralPath $rf)) { $crashLog = Join-Path $rf "Windows-Preflight-Cleaner-crash.log" }
        "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') - $($_.Exception.GetType().FullName): $($_.Exception.Message)`r`n$($_.ScriptStackTrace)`r`n---" |
            Out-File -LiteralPath $crashLog -Append -Encoding utf8
    } catch {}
    Write-Host ""
    Write-Host "====================================================" -ForegroundColor Red
    Write-Host "  FATAL ERROR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "  (also logged to $crashLog)" -ForegroundColor Red
    Write-Host "====================================================" -ForegroundColor Red
    if (-not $Silent) { Read-Host "  Press ENTER to close" | Out-Null }
    exit 2
}

# ============================================================================
#  AUTO-ELEVATION
# ============================================================================
$CurrentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $CurrentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    # Resolve the exact path of the executable currently running this script
    # (rather than the bare name 'pwsh') so the elevated relaunch works
    # regardless of where/how pwsh.exe is installed (Program Files, Microsoft
    # Store, portable...). A bare name relies on -Verb RunAs's ShellExecute
    # PATH lookup, which can silently fail to elevate on some installs.
    $HostExePath = (Get-Process -Id $PID).Path
    $RelayArgs = Get-RelayArguments -Bound $PSBoundParameters -ScriptPath $PSCommandPath

    # Start-Process -ArgumentList joins an array into a single command-line
    # string WITHOUT quoting elements that contain spaces. $PSCommandPath
    # (or a -SkipTargets/-OnlyTargets value) can contain spaces - e.g. a
    # folder literally named "Script Anglais" - which then silently split
    # into extra arguments and made the elevated relaunch exit immediately,
    # before ever reaching the script body. This was the actual root cause
    # of the double-click launch silently failing while a direct "Run as
    # administrator" (which never goes through this code path) worked fine.
    # Build one pre-quoted command-line string instead of handing an array
    # to -ArgumentList.
    $RelayCommandLine = ($RelayArgs | ForEach-Object {
        $value = [string]$_
        $escaped = $value -replace '(\\*)"', '$1$1\"'
        $escaped = $escaped -replace '(\\+)$', '$1$1'
        '"' + $escaped + '"'
    }) -join ' '

    # A relaunch through Windows Terminal (wt.exe) was tried here to match
    # Explorer's nicer console rendering, but Windows Terminal's default
    # profile doesn't auto-close on a non-zero exit code (e.g. when locked
    # targets make the script exit 1), leaving a second "press Enter to
    # restart" prompt stacked on top of the script's own - confusing, not
    # an improvement. Reverted to the plain relaunch below, which closes
    # cleanly on every exit code.
    try {
        Start-Process -FilePath $HostExePath -Verb RunAs -ArgumentList $RelayCommandLine -ErrorAction Stop
    } catch {
        # UAC denied/cancelled, or the relaunch genuinely failed to start:
        # surface it instead of exiting silently, so a double-click doesn't
        # just look like "nothing happened".
        Write-Host ""
        Write-Host "Elevation was cancelled or failed to start: $($_.Exception.Message)" -ForegroundColor Red
        if (-not $Silent) { Read-Host "Press ENTER to close" | Out-Null }
        exit 2
    }
    exit
}

# ============================================================================
#  UTILITY FUNCTIONS
# ============================================================================
function He {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return "" }
    return [System.Net.WebUtility]::HtmlEncode($Text)
}

function Format-Size {
    param([int64]$Bytes)
    $ci = [System.Globalization.CultureInfo]::InvariantCulture
    if ($Bytes -ge 1GB) { return ($Bytes / 1GB).ToString("N2", $ci) + " GB" }
    elseif ($Bytes -ge 1MB) { return ($Bytes / 1MB).ToString("N2", $ci) + " MB" }
    elseif ($Bytes -ge 1KB) { return ($Bytes / 1KB).ToString("N2", $ci) + " KB" }
    else { return "$Bytes bytes" }
}

# Formats a value in GB, always with an invariant-culture period decimal
# separator (never the current machine's locale), so the console and HTML
# report display consistently in English whether the script runs on a
# French-language or English-language Windows install. Not used for values
# written to JSON/CSV: those must remain raw numbers.
function Format-GB {
    param([double]$Value)
    return $Value.ToString("N2", [System.Globalization.CultureInfo]::InvariantCulture)
}

# Percentage with an invariant-culture period decimal, for display text only
# (never inside a CSS/SVG attribute).
function Format-Pct {
    param([double]$Value)
    return $Value.ToString("N1", [System.Globalization.CultureInfo]::InvariantCulture)
}

# Invariant-culture formatting (decimal point), mandatory for any value
# inserted into a CSS attribute (e.g. width:12.3%) or SVG: a locale-dependent
# format with a comma would break the rendering there (same bug class as the
# v5.0 sparkline).
function Format-NumInvariant {
    param([double]$Value, [string]$NumFormat = "F1")
    return $Value.ToString($NumFormat, [System.Globalization.CultureInfo]::InvariantCulture)
}

function Write-Step {
    param([string]$Message, [string]$Status = "INFO")
    $color = switch ($Status) {
        "OK"    { "Green" }
        "WARN"  { "Yellow" }
        "ERROR" { "Red" }
        default { "Cyan" }
    }
    Write-Host $Message -ForegroundColor $color
}

# Category header shown in the console to visually break up the 46 cleanup
# targets (purely cosmetic grouping, no impact on the HTML/CSV/JSON reports,
# which stay based on $Results).
function Write-Category {
    param([string]$Title)
    Write-Host ""
    Write-Host "  $Title" -ForegroundColor DarkCyan
}

# Composes a target line as a single aligned print: gray [n/46] prefix,
# colored status icon, target name aligned on a fixed column, then a dimmed
# detail (or nothing if not relevant). Replaces the old two-line format
# (Before/After/Gain/Duration measurement + status line) which produced a
# visual mismatch between the figures line and the one qualifying it.
function Write-TargetLine {
    param(
        [string]$Prefix,
        [string]$Name,
        [string]$Icon,
        [string]$IconColor,
        [string]$Detail = "",
        [string]$DetailColor = "DarkGray"
    )
    $padWidth = 34
    Write-Host $Prefix -NoNewline -ForegroundColor DarkGray
    Write-Host "$Icon " -NoNewline -ForegroundColor $IconColor
    if ($Name.Length -ge $padWidth) {
        # Name too long for the column (e.g. LibreWolf profiles with a
        # suffix): the detail moves to the next line, indented to stay
        # readable rather than breaking the alignment of the other lines.
        Write-Host $Name -ForegroundColor White
        if ($Detail) {
            $indent = " " * ($Prefix.Length + 2)
            Write-Host "$indent$Detail" -ForegroundColor $DetailColor
        }
    } else {
        Write-Host $Name.PadRight($padWidth) -NoNewline
        if ($Detail) { Write-Host $Detail -ForegroundColor $DetailColor } else { Write-Host "" }
    }
}

# Variant of Write-TargetLine for actions outside the 46-target loop (DNS,
# recycle bin, DISM, restore point): same icon+column rendering, but without
# the [n/46] counter. The 8-space prefix reproduces the width of "[ 1/46] "
# to keep the columns aligned between the two line styles.
function Write-ActionLine {
    param(
        [string]$Name,
        [string]$Icon,
        [string]$IconColor,
        [string]$Detail = "",
        [string]$DetailColor = "DarkGray"
    )
    Write-TargetLine -Prefix "        " -Name $Name -Icon $Icon -IconColor $IconColor -Detail $Detail -DetailColor $DetailColor
}

function Get-FolderSizeBytes {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 0L }
    try {
        $sum = (Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue |
            Where-Object { -not $_.PSIsContainer } |
            Measure-Object -Property Length -Sum).Sum
        if ($null -eq $sum) { return 0L }
        return [int64]$sum
    } catch {
        return 0L
    }
}

function Add-Result {
    param([string]$Name, [int64]$Before, [int64]$After, [int]$Count, [Nullable[int64]]$GainOverride = $null, [int64]$ElapsedMs = 0, [int]$Remaining = 0)
    [int64]$gain = if ($null -ne $GainOverride) { $GainOverride } else { [math]::Max(0L, $Before - $After) }
    $null = $Results.Add([pscustomobject]@{
        Target           = $Name
        BeforeBytes      = $Before
        AfterBytes       = $After
        GainBytes        = $gain
        BeforeFormatted  = Format-Size $Before
        AfterFormatted   = Format-Size $After
        GainFormatted    = Format-Size $gain
        ItemsRemoved     = $Count
        ItemsRemaining   = $Remaining
        DurationMs       = $ElapsedMs
    })
}

# Safety guard for every folder/file handed to the cleanup engine (robocopy /MIR is
# inherently destructive). v5.4.0: allow-list instead of the former depth-only rule.
#  - local drive-letter paths only (no UNC / device / relative path), no ".." segment
#  - at least 2 levels below the drive root
#  - never a protected root itself (user profile, AppData, ProgramData, Windows, System32...)
#  - must sit on an allow-listed location: the Windows folders the script cleans, the
#    user's AppData\Local / AppData\Roaming / .cargo, the detected Steam folder, another
#    user's AppData\Local\Temp, or a redirected %TEMP% that is really named Temp/Tmp
function Test-SafeCleanupPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if ($Path -match '(^|[\\/])\.\.([\\/]|$)') { return $false }
    if ($Path -notmatch '^[A-Za-z]:[\\/]') { return $false }
    try { $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { return $false }
    if ($full -notmatch '^[A-Za-z]:\\[^\\]+\\[^\\]+') { return $false }

    # 1) Protected roots are refused whatever their depth
    $protected = New-Object System.Collections.Generic.List[string]
    foreach ($p in @($env:USERPROFILE, $env:APPDATA, $env:LOCALAPPDATA, $env:ProgramData, $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($p) { $protected.Add($p.TrimEnd('\')) }
    }
    if ($env:SystemRoot)  { $protected.Add((Join-Path $env:SystemRoot 'System32')) }
    if ($env:USERPROFILE) { $protected.Add((Split-Path -Path $env:USERPROFILE -Parent)) }
    foreach ($p in $protected) { if ($full -ieq $p) { return $false } }

    # 2) Exact files
    if ($env:SystemRoot) {
        foreach ($f in @((Join-Path $env:SystemRoot 'System32\FNTCACHE.DAT'), (Join-Path $env:SystemRoot 'MEMORY.DMP'))) {
            if ($full -ieq $f) { return $true }
        }
    }

    # 3) Folders allowed as themselves or below
    $selfOrUnder = New-Object System.Collections.Generic.List[string]
    if ($env:SystemRoot) {
        foreach ($s in @('SoftwareDistribution', 'Temp', 'Logs', 'Prefetch', 'Minidump', 'Panther', 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization')) {
            $selfOrUnder.Add((Join-Path $env:SystemRoot $s))
        }
    }
    if ($env:ProgramData) { $selfOrUnder.Add((Join-Path $env:ProgramData 'Microsoft\Windows\WER')) }
    foreach ($root in $selfOrUnder) {
        if ($full -ieq $root -or $full.StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }

    # 4) Folders allowed strictly below
    $under = New-Object System.Collections.Generic.List[string]
    if ($env:LOCALAPPDATA) { $under.Add($env:LOCALAPPDATA.TrimEnd('\')) }
    if ($env:APPDATA)      { $under.Add($env:APPDATA.TrimEnd('\')) }
    if ($env:USERPROFILE)  { $under.Add((Join-Path $env:USERPROFILE '.cargo')) }
    $steam = Get-Variable -Name SteamPath -Scope Script -ErrorAction SilentlyContinue
    if ($steam -and $steam.Value -and (Test-Path -LiteralPath (Join-Path ([string]$steam.Value) 'steam.exe'))) {
        $under.Add(([string]$steam.Value).TrimEnd('\'))
    }
    foreach ($root in $under) {
        if ($full.StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }

    # 5) Other users' Temp, and a redirected %TEMP% only if it is really named Temp/Tmp
    if ($full -match '^[A-Za-z]:\\Users\\[^\\]+\\AppData\\Local\\Temp$') { return $true }
    if ($env:TEMP) {
        try { $tempFull = [System.IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') } catch { $tempFull = $null }
        if ($tempFull -and ($full -ieq $tempFull) -and ((Split-Path -Path $full -Leaf) -match '^(temp|tmp)$')) { return $true }
    }
    return $false
}

# robocopy /MIR purges THROUGH directory junctions/symlinks found inside the target and
# deletes the files of the link's destination (confirmed on Windows 11 build 26200, with
# or without /XJ /XJD). This walk does NOT follow links: it returns the directory
# junctions/symlinks found (max 5), or "UNREADABLE: <dir>" for a folder that cannot be
# verified. Any returned entry makes the caller refuse the target (fail-safe).
function Find-ReparsePoint {
    param([string]$Root, [int]$MaxFound = 5)
    $found = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Root)
    while ($stack.Count -gt 0 -and $found.Count -lt $MaxFound) {
        $dir = $stack.Pop()
        try { $children = [System.IO.Directory]::GetDirectories($dir) }
        catch [System.IO.DirectoryNotFoundException] { continue }
        catch { $found.Add("UNREADABLE: $dir"); continue }
        foreach ($c in $children) {
            try { $attr = [System.IO.File]::GetAttributes($c) } catch { $found.Add("UNREADABLE: $c"); continue }
            if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $found.Add($c) }
            else { $stack.Push($c) }
        }
    }
    return $found.ToArray()
}

# Runs a native command silently and returns its exit code. In Windows PowerShell 5.1 a
# line written on stderr becomes a TERMINATING error under $ErrorActionPreference='Stop'
# even with "*> $null" (confirmed), so the preference is relaxed locally.
function Invoke-NativeQuiet {
    param([string]$FilePath, [string[]]$Arguments = @())
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $FilePath @Arguments *> $null
        return $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
}

# Culture-tolerant number parsing for the history CSV: Export-Csv writes "0,08" under
# fr-FR (and "0.08" under other cultures), while a plain [double] cast reads "0,08" as 8.
function ConvertTo-InvariantDouble {
    param([string]$Text)
    $d = 0.0
    $norm = ([string]$Text).Trim() -replace ',', '.'
    if ([double]::TryParse($norm, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    return $null
}

# Old reports eligible for the automatic purge. The baseline and the history CSV are
# never candidates, whatever their age.
function Get-ReportPurgeCandidates {
    param([string]$Folder, [datetime]$Cutoff)
    $protectedNames = @('Windows-Preflight-Cleaner-Baseline.json', 'Windows-Preflight-Cleaner-History.csv')
    Get-ChildItem -LiteralPath $Folder -File -ErrorAction SilentlyContinue | Where-Object {
        $_.LastWriteTime -lt $Cutoff -and $protectedNames -notcontains $_.Name -and
        ($_.Name -like 'Windows-Preflight-Cleaner-*.html' -or $_.Name -like 'Windows-Preflight-Cleaner-*.json' -or $_.Name -like 'Transcript-*.log')
    }
}

# True when the application owns a visible window (= the user is actively using it).
# Background-only processes (tray / background mode) do not count; their locks, if any,
# are still reported by the lock detection.
function Test-AppInUse {
    param([string[]]$ProcessName)
    foreach ($pn in $ProcessName) {
        foreach ($p in @(Get-Process -Name $pn -ErrorAction SilentlyContinue)) {
            try { if ($p.MainWindowHandle.ToInt64() -ne 0) { return $true } } catch {}
        }
    }
    return $false
}

# Single decision point for -SkipTargets, -OnlyTargets, opt-in groups, servicing in
# progress and running applications. Returns the console reason when the target must be
# skipped, $null otherwise. Used by Clear-Target AND by the actions that are not folder
# targets (DNS Cache, Recycle Bin, DISM StartComponentCleanup, Restore Point).
function Get-TargetSkipReason {
    param([string]$Name, [string]$Group = '', [string[]]$App = @())
    if ($SkipTargets -and ($SkipTargets -contains $Name)) {
        $null = $script:SkipTargetsMatched.Add($Name)
        return "skipped (-SkipTargets)"
    }
    if ($OnlyTargets) {
        if ($OnlyTargets -notcontains $Name) { return "skipped (outside -OnlyTargets)" }
        $null = $script:OnlyTargetsMatched.Add($Name)
    }
    if ($Group) {
        $named = ($OnlyTargets -and ($OnlyTargets -contains $Name))
        if (-not [bool]$script:OptInEnabled[$Group] -and -not $named) { return "skipped (opt-in: -Include$Group)" }
    }
    if ($script:BusyReason -and $script:BusyTargets.Contains($Name)) { return "skipped ($($script:BusyReason))" }
    if ($App.Count -gt 0 -and -not $ForceRunningApps -and (Test-AppInUse -ProcessName $App)) {
        return "skipped ($($App[0]) is open - close it or use -ForceRunningApps)"
    }
    return $null
}

# Stops a service only if it is running and returns $true in that case, so the caller can
# restore the initial state (a service that was stopped or disabled on purpose is left alone).
function Suspend-ServiceIfRunning {
    param([string]$Name)
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') {
        Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue
        return $true
    }
    return $false
}

# Windows servicing (TiWorker.exe) uses C:\Windows\Temp and the user %TEMP% as scratch
# space: cleaning them, or the SoftwareDistribution download cache, mid-update is unsafe.
function Get-ServicingBusyReason {
    if (Get-Process -Name 'TiWorker' -ErrorAction SilentlyContinue) { return 'Windows servicing in progress: TiWorker.exe is running' }
    return $null
}

# 'SSD', 'HDD' or 'Unknown' for the system drive.
function Get-SystemDriveMediaType {
    try {
        $part = Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction Stop
        $pd = Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq [string]$part.DiskNumber } | Select-Object -First 1
        if ($pd -and ([string]$pd.MediaType -eq 'SSD' -or [string]$pd.MediaType -eq 'HDD')) { return [string]$pd.MediaType }
    } catch {}
    return 'Unknown'
}

function Get-LastRestorePointSequence {
    try {
        $rp = Get-ComputerRestorePoint -ErrorAction Stop | Sort-Object SequenceNumber | Select-Object -Last 1
        if ($rp) { return [int]$rp.SequenceNumber }
    } catch {}
    return -1
}

# Current user's recycle bin on every fixed drive (Clear-RecycleBin without -DriveLetter
# empties all of them). Bytes = logical size of the $R* payloads, Items = top-level entries.
function Get-RecycleBinStats {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    [int64]$bytes = 0
    [int]$items = 0
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        if ($d.DriveType -ne [System.IO.DriveType]::Fixed -or -not $d.IsReady) { continue }
        $bin = Join-Path $d.RootDirectory.FullName ('$Recycle.Bin\' + $sid)
        if (-not (Test-Path -LiteralPath $bin)) { continue }
        $entries = @(Get-ChildItem -LiteralPath $bin -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '$R*' })
        $items += $entries.Count
        foreach ($e in $entries) {
            if ($e.PSIsContainer) { $bytes += Get-FolderSizeBytes $e.FullName } else { $bytes += $e.Length }
        }
    }
    return [pscustomobject]@{ Bytes = $bytes; Items = $items }
}

# DISM StartComponentCleanup, judged on its exit code (0 = success, 3010 = success +
# reboot required, anything else = failure).
function Invoke-DismCleanup {
    param([bool]$ResetBaseFlag)
    $dismArgs = @('/Online', '/Cleanup-Image', '/StartComponentCleanup')
    if ($ResetBaseFlag) { $dismArgs += '/ResetBase' }
    $code = Invoke-NativeQuiet -FilePath 'DISM.exe' -Arguments $dismArgs
    return [pscustomobject]@{ ExitCode = [int]$code }
}

# Fast folder removal via robocopy /MIR (mirrors an empty folder onto the
# target). Much faster than Remove-Item -Recurse on folders containing a
# large number of small files (browser caches, npm...). The before/after
# count stays independent of robocopy's output language (no localized text
# parsing is ever involved, unlike robocopy's console output text).
# The empty source folder lives OUTSIDE every cleanup target (it used to be created in
# %TEMP%, i.e. inside the "User Temp" target itself). Callers must have run
# Test-SafeCleanupPath and Find-ReparsePoint on the target first.
function Remove-DirectoryFast {
    param([string]$Path)
    [int]$before = 0
    try {
        $before = (Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object).Count
    } catch {}

    $emptyDir = $null
    try {
        $emptyRoot = Join-Path $env:LOCALAPPDATA "Windows-Preflight-Cleaner"
        $emptyDir  = Join-Path $emptyRoot ("RoboEmpty_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $emptyDir -Force -ErrorAction Stop | Out-Null
        $null = Invoke-NativeQuiet -FilePath 'robocopy.exe' -Arguments @($emptyDir, $Path, '/MIR', '/R:0', '/W:0', '/NP', '/NFL', '/NDL', '/NJH', '/NJS')
    } catch {
    } finally {
        if ($emptyDir) {
            Remove-Item -LiteralPath $emptyDir -Recurse -Force -ErrorAction SilentlyContinue
            try { [System.IO.Directory]::Delete($emptyRoot) } catch {}
        }
    }

    [int]$after = 0
    try {
        $after = (Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object).Count
    } catch {}

    # Remaining > 0 while before > 0 signals a lock (files currently in use)
    # rather than an already-empty folder: that distinction is made by the
    # caller (Clear-Target), not here, to keep this a low-level function.
    return [pscustomobject]@{
        Removed   = [math]::Max(0, $before - $after)
        Remaining = $after
    }
}

# Cleans a target (folder OR single file). Handles -DryRun, -SkipTargets, -OnlyTargets,
# the opt-in groups (-Group), running applications (-App), and refuses any target that is
# not on the allow-list or that contains a junction/symlink.
function Clear-Target {
    param([string]$Name, [string]$Path, [string]$Group = '', [string[]]$App = @())

    $script:StepCounter++
    $prefix = "[{0,2}/{1}] " -f $script:StepCounter, $script:TotalSteps

    if (-not (Test-SafeCleanupPath -Path $Path)) {
        Write-TargetLine -Prefix $prefix -Name $Name -Icon "!" -IconColor "Red" -Detail "SAFETY: path refused (not on the allow-list)" -DetailColor "Red"
        $null = $Actions.Add("$Name : SAFETY - path refused ($Path)")
        $script:SafetyRefused = $true
        return
    }

    $skipReason = Get-TargetSkipReason -Name $Name -Group $Group -App $App
    if ($skipReason) {
        Write-TargetLine -Prefix $prefix -Name $Name -Icon "»" -IconColor "DarkGray" -Detail $skipReason
        return
    }

    if (-not (Test-Path -LiteralPath $Path)) {
        Write-TargetLine -Prefix $prefix -Name $Name -Icon "·" -IconColor "DarkGray" -Detail "absent"
        return
    }

    $item = Get-Item -LiteralPath $Path -Force
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Write-TargetLine -Prefix $prefix -Name $Name -Icon "!" -IconColor "Red" -Detail "SAFETY: target is a junction/symlink - refused" -DetailColor "Red"
        $null = $Actions.Add("$Name : SAFETY - target is a reparse point, refused ($Path)")
        $script:SafetyRefused = $true
        return
    }
    if ($item.PSIsContainer) {
        $links = @(Find-ReparsePoint -Root $Path)
        if ($links.Count -gt 0) {
            Write-TargetLine -Prefix $prefix -Name $Name -Icon "!" -IconColor "Red" -Detail "SAFETY: junction/symlink or unreadable folder inside ($($links[0])) - target refused" -DetailColor "Red"
            $null = $Actions.Add("$Name : SAFETY - reparse point inside, target refused ($($links[0]))")
            $script:SafetyRefused = $true
            return
        }
        # Nothing inside: no need to launch robocopy (about 50 ms per empty target).
        if (-not $DryRun -and -not (Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) {
            Add-Result $Name 0 0 0 $null 0 0
            $null = $Actions.Add("$Name : nothing to clean")
            Write-TargetLine -Prefix $prefix -Name $Name -Icon "-" -IconColor "DarkGray" -Detail "nothing to clean"
            return
        }
    }
    [int64]$before = 0
    if ($item.PSIsContainer) { $before = Get-FolderSizeBytes $Path } else { $before = $item.Length }

    if ($DryRun) {
        Write-TargetLine -Prefix $prefix -Name $Name -Icon "≈" -IconColor "Yellow" -Detail "simulation: $(Format-Size $before) would be freed" -DetailColor "Yellow"
        Add-Result $Name $before $before 0 $before
        $null = $Actions.Add("$Name : simulation ($(Format-Size $before))")
        return
    }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    [int64]$after = 0
    [int]$count = 0
    [int]$remaining = 0

    if ($item.PSIsContainer) {
        $rd = Remove-DirectoryFast -Path $Path
        $count = $rd.Removed
        $remaining = $rd.Remaining
        $after = Get-FolderSizeBytes $Path
    } else {
        Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $Path) {
            $after = (Get-Item -LiteralPath $Path -Force).Length
            $count = 0
            $remaining = 1
        } else {
            $after = 0
            $count = 1
            $remaining = 0
        }
    }
    $sw.Stop()

    [int64]$gain = [math]::Max(0L, $before - $after)
    Add-Result $Name $before $after $count $null $sw.ElapsedMilliseconds $remaining
    $script:TotalFilesRemoved += $count

    if ($count -eq 0 -and $remaining -gt 0) {
        # Total lock: the folder/file had content, the removal attempt
        # removed nothing at all. Distinct from "nothing to clean" (which
        # means the target was already empty before attempting anything).
        $null = $Actions.Add("$Name : locked ($remaining item(s) not removed)")
        Write-TargetLine -Prefix $prefix -Name $Name -Icon "!" -IconColor "Red" -Detail "not removed - locked or protected ($remaining item(s))" -DetailColor "Red"
    } elseif ($remaining -gt 0 -and $count -gt 0) {
        # Partial lock: part was removed, the rest is blocked (files held
        # open by a process at cleanup time).
        $line = "{0} removed, {1} locked/protected   {2} -> {3}  (gain {4}, {5} ms)" -f $count, $remaining, (Format-Size $before), (Format-Size $after), (Format-Size $gain), $sw.ElapsedMilliseconds
        $null = $Actions.Add("$Name : partial cleanup ($count removed, $remaining locked)")
        Write-TargetLine -Prefix $prefix -Name $Name -Icon "~" -IconColor "Yellow" -Detail $line -DetailColor "Yellow"
    } elseif ($count -gt 0 -or $gain -gt 0) {
        $detailTxt = "$count item(s)"
        $null = $Actions.Add("$Name cleaned ($detailTxt)")
        $line = "{0}   {1} -> {2}  (gain {3}, {4} ms)" -f $detailTxt, (Format-Size $before), (Format-Size $after), (Format-Size $gain), $sw.ElapsedMilliseconds
        Write-TargetLine -Prefix $prefix -Name $Name -Icon "✓" -IconColor "Green" -Detail $line -DetailColor "Gray"
    } else {
        $null = $Actions.Add("$Name : nothing to clean")
        Write-TargetLine -Prefix $prefix -Name $Name -Icon "-" -IconColor "DarkGray" -Detail "nothing to clean"
    }
}

function Show-Notification {
    param([string]$Title, [string]$Message)
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        $icon = New-Object System.Windows.Forms.NotifyIcon
        $icon.Icon = [System.Drawing.SystemIcons]::Information
        $icon.Visible = $true
        $icon.ShowBalloonTip(6000, $Title, $Message, [System.Windows.Forms.ToolTipIcon]::Info)
        Start-Sleep -Milliseconds 500
        $icon.Dispose()
    } catch {}
}

function Get-SparklineSvg {
    param([double[]]$Values, [string]$Color = '#4f8cff')
    if (-not $Values -or $Values.Count -lt 2) { return '' }
    $w = 260; $h = 44; $pad = 4
    $max = ($Values | Measure-Object -Maximum).Maximum
    $min = ($Values | Measure-Object -Minimum).Minimum
    if ($max -eq $min) { $max = $min + 1 }
    $stepX = ($w - 2 * $pad) / [math]::Max(1, ($Values.Count - 1))
    $pts = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $Values.Count; $i++) {
        $x = $pad + $i * $stepX
        $y = $h - $pad - ((($Values[$i] - $min) / ($max - $min)) * ($h - 2 * $pad))
        $ci = [System.Globalization.CultureInfo]::InvariantCulture
        $pts.Add($x.ToString("F1", $ci) + "," + $y.ToString("F1", $ci))
    }
    $pointsStr = [string]::Join(' ', $pts)
    return "<svg viewBox='0 0 $w $h' width='$w' height='$h' class='spark'><polyline points='$pointsStr' fill='none' stroke='$Color' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/></svg>"
}

function Invoke-SelfTest {
    Write-Host ""
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host "  SelfTest - Windows-Preflight-Cleaner v$ScriptVersion" -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host ""

    $checks = New-Object System.Collections.ArrayList

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $null = $checks.Add([pscustomobject]@{ Test = "Administrator rights";                 Resultat = $isAdmin;                                                                                Warn = $false })
    $null = $checks.Add([pscustomobject]@{ Test = "robocopy.exe available";               Resultat = [bool](Get-Command robocopy.exe -ErrorAction SilentlyContinue);                        Warn = $false })
    $null = $checks.Add([pscustomobject]@{ Test = "DISM.exe available";                   Resultat = [bool](Get-Command DISM.exe -ErrorAction SilentlyContinue);                            Warn = $false })
    $null = $checks.Add([pscustomobject]@{ Test = "wuauserv service present";             Resultat = [bool](Get-Service wuauserv -ErrorAction SilentlyContinue);                            Warn = $false })
    $null = $checks.Add([pscustomobject]@{ Test = "FontCache service present";            Resultat = [bool](Get-Service FontCache -ErrorAction SilentlyContinue);                          Warn = $false })

    # Checkpoint-Computer is a WinPS 5.1 cmdlet, not cold-loaded in PS7.
    # An import via the compatibility layer is attempted before Get-Command.
    # If still not found after import: WARN (not FAIL) since this only affects -CreateRestorePoint.
    $checkpointAvail = [bool](Get-Command Checkpoint-Computer -ErrorAction SilentlyContinue)
    if (-not $checkpointAvail) {
        try {
            Import-Module Microsoft.PowerShell.Management -UseWindowsPowerShell -ErrorAction Stop
            $checkpointAvail = [bool](Get-Command Checkpoint-Computer -ErrorAction SilentlyContinue)
        } catch {}
    }
    $null = $checks.Add([pscustomobject]@{ Test = "Checkpoint-Computer cmdlet (optional)"; Resultat = $checkpointAvail; Warn = $true })

    $reportWritable = $false
    try {
        if (-not (Test-Path $script:ReportFolder)) { New-Item -ItemType Directory -Path $script:ReportFolder -Force | Out-Null }
        $testFile = Join-Path $script:ReportFolder ("selftest_" + [guid]::NewGuid().ToString('N') + ".tmp")
        "test" | Out-File -LiteralPath $testFile -ErrorAction Stop
        Remove-Item -LiteralPath $testFile -Force -ErrorAction SilentlyContinue
        $reportWritable = $true
    } catch {}
    $null = $checks.Add([pscustomobject]@{ Test = "Reports folder writable"; Resultat = $reportWritable; Warn = $false })

    # ------------------------------------------------------------------
    # Unit tests for internal functions (beyond the system prerequisites)
    # ------------------------------------------------------------------
    $selfTestTemp = Join-Path $env:TEMP ("PreflightCleanerSelfTest_" + [guid]::NewGuid().ToString('N'))

    # Format-Size() : bytes / KB / MB boundaries
    $fmtOk = $true
    try {
        if ((Format-Size 0) -ne "0 bytes") { $fmtOk = $false }
        if ((Format-Size 512) -notmatch "512") { $fmtOk = $false }
        if ((Format-Size 1024) -notmatch "1.00 KB") { $fmtOk = $false }
        if ((Format-Size 1048576) -notmatch "1.00 MB") { $fmtOk = $false }
    } catch { $fmtOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Format-Size() - bytes/KB/MB boundaries"; Resultat = $fmtOk; Warn = $false })

    # Format-GB() : simple conversion
    $fmtGoOk = $true
    try {
        if ((Format-GB 1.5) -notmatch "1.5") { $fmtGoOk = $false }
    } catch { $fmtGoOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Format-GB() - conversion"; Resultat = $fmtGoOk; Warn = $false })

    # Test-SafeCleanupPath() : the safety guard must refuse roots and only
    # accept paths 2+ levels below the drive root.
    $guardOk = $true
    try {
        if ((Test-SafeCleanupPath "C:\") -ne $false) { $guardOk = $false }
        if ((Test-SafeCleanupPath "C:\Windows") -ne $false) { $guardOk = $false }
        if ((Test-SafeCleanupPath "C:\Users") -ne $false) { $guardOk = $false }
        if ((Test-SafeCleanupPath "") -ne $false) { $guardOk = $false }
        if ((Test-SafeCleanupPath $null) -ne $false) { $guardOk = $false }
        if ((Test-SafeCleanupPath "C:\Windows\Prefetch") -ne $true) { $guardOk = $false }
        if ((Test-SafeCleanupPath "C:\Windows\SoftwareDistribution\Download") -ne $true) { $guardOk = $false }
    } catch { $guardOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Test-SafeCleanupPath() - root guard"; Resultat = $guardOk; Warn = $false })

    # Get-FolderSizeBytes() : byte sum on a known test folder
    $folderSizeOk = $true
    try {
        New-Item -ItemType Directory -Path $selfTestTemp -Force | Out-Null
        "0123456789" | Out-File -LiteralPath (Join-Path $selfTestTemp "a.txt") -NoNewline -Encoding ascii
        "01234" | Out-File -LiteralPath (Join-Path $selfTestTemp "b.txt") -NoNewline -Encoding ascii
        $sz = Get-FolderSizeBytes $selfTestTemp
        if ($sz -ne 15) { $folderSizeOk = $false }
    } catch { $folderSizeOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Get-FolderSizeBytes() - sum on test folder"; Resultat = $folderSizeOk; Warn = $false })

    # Remove-DirectoryFast() : full removal of an unlocked folder
    $removeFullOk = $true
    try {
        $rd = Remove-DirectoryFast -Path $selfTestTemp
        if ($rd.Removed -ne 2 -or $rd.Remaining -ne 0) { $removeFullOk = $false }
        if (Test-Path (Join-Path $selfTestTemp "a.txt")) { $removeFullOk = $false }
    } catch { $removeFullOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Remove-DirectoryFast() - full removal"; Resultat = $removeFullOk; Warn = $false })

    # Remove-DirectoryFast() : detection of a locked file (core of the v5.2
    # fix distinguishing "nothing to clean" vs "locked"). An exclusive
    # FileStream is opened on a file to simulate an application holding it open.
    $lockDetectOk = $true
    $lockedFileStream = $null
    try {
        New-Item -ItemType Directory -Path $selfTestTemp -Force | Out-Null
        $lockedFile = Join-Path $selfTestTemp "locked.txt"
        "locked" | Out-File -LiteralPath $lockedFile -NoNewline -Encoding ascii
        $lockedFileStream = [System.IO.File]::Open($lockedFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
        $rd2 = Remove-DirectoryFast -Path $selfTestTemp
        if ($rd2.Removed -ne 0 -or $rd2.Remaining -ne 1) { $lockDetectOk = $false }
    } catch { $lockDetectOk = $false }
    finally {
        if ($lockedFileStream) { $lockedFileStream.Dispose() }
        try { Remove-Item -LiteralPath $selfTestTemp -Recurse -Force -ErrorAction SilentlyContinue } catch {}
    }
    $null = $checks.Add([pscustomobject]@{ Test = "Remove-DirectoryFast() - lock detection"; Resultat = $lockDetectOk; Warn = $false })

    # Baseline JSON round-trip (write then re-read, same mechanism as a real run)
    $jsonRoundTripOk = $true
    try {
        $tmpBaseline = Join-Path $env:TEMP ("selftest_baseline_" + [guid]::NewGuid().ToString('N') + ".json")
        @{ Test = "value"; Number = 42 } | ConvertTo-Json | Out-File -LiteralPath $tmpBaseline -Encoding utf8 -Force
        $reread = Get-Content -LiteralPath $tmpBaseline -Raw | ConvertFrom-Json
        if ($reread.Number -ne 42) { $jsonRoundTripOk = $false }
        Remove-Item -LiteralPath $tmpBaseline -Force -ErrorAction SilentlyContinue
    } catch { $jsonRoundTripOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Baseline JSON round-trip"; Resultat = $jsonRoundTripOk; Warn = $false })

    # History CSV round-trip (';' delimiter, same convention as a real run).
    # Uses a DECIMAL value: an integer would not exercise the fr-FR "0,08" case.
    $csvRoundTripOk = $true
    try {
        $tmpCsv = Join-Path $env:TEMP ("selftest_history_" + [guid]::NewGuid().ToString('N') + ".csv")
        [pscustomobject]@{ Target = "Test"; Gain = 0.08 } | Export-Csv -LiteralPath $tmpCsv @CsvTypeParams -Delimiter ';' -Encoding UTF8
        $rereadCsv = Import-Csv -LiteralPath $tmpCsv -Delimiter ';'
        $parsedGain = ConvertTo-InvariantDouble $rereadCsv.Gain
        if ($null -eq $parsedGain -or [math]::Abs($parsedGain - 0.08) -gt 1e-9) { $csvRoundTripOk = $false }
        if ((ConvertTo-InvariantDouble '0,08') -ne 0.08) { $csvRoundTripOk = $false }
        if ((ConvertTo-InvariantDouble '6.04') -ne 6.04) { $csvRoundTripOk = $false }
        if ((ConvertTo-InvariantDouble '0') -ne 0) { $csvRoundTripOk = $false }
        if ($null -ne (ConvertTo-InvariantDouble 'abc')) { $csvRoundTripOk = $false }
        Remove-Item -LiteralPath $tmpCsv -Force -ErrorAction SilentlyContinue
    } catch { $csvRoundTripOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "History CSV round-trip (decimals)"; Resultat = $csvRoundTripOk; Warn = $false })

    # LibreWolf detection: must never throw, even if the profiles folders are
    # absent (user without LibreWolf installed). Caches live under %LOCALAPPDATA%.
    $librewolfDetectOk = $true
    try {
        foreach ($lwRoot in @((Join-Path $env:LOCALAPPDATA "LibreWolf\Profiles"), (Join-Path $env:APPDATA "LibreWolf\Profiles"))) {
            $null = @(Get-ChildItem -LiteralPath $lwRoot -Directory -ErrorAction SilentlyContinue)
        }
    } catch { $librewolfDetectOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "LibreWolf profile detection (no exception)"; Resultat = $librewolfDetectOk; Warn = $false })

    # Steam detection via registry: must never throw, even if the
    # HKCU:\Software\Valve\Steam key is absent (Steam not installed).
    $steamDetectOk = $true
    try {
        $null = Get-ItemProperty -Path "HKCU:\Software\Valve\Steam" -ErrorAction SilentlyContinue
    } catch { $steamDetectOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Steam detection via registry (no exception)"; Resultat = $steamDetectOk; Warn = $false })

    # ---- v5.4.0 assertions ----------------------------------------------------

    # Safety guard v2: allow-list, UNC, traversal, protected roots
    $guard2Ok = $true
    try {
        foreach ($bad in @($env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA,
                           "$env:USERPROFILE\..\..\Windows", '\\server\share\folder',
                           'C:\Users\Public\Documents', 'D:\Data\Stuff', 'relative\path')) {
            if (Test-SafeCleanupPath $bad) { $guard2Ok = $false }
        }
        foreach ($good in @((Join-Path $env:SystemRoot 'Prefetch'), (Join-Path $env:SystemRoot 'Logs\CBS'),
                            (Join-Path $env:LOCALAPPDATA 'D3DSCache'), (Join-Path $env:APPDATA 'Code\Cache'))) {
            if (-not (Test-SafeCleanupPath $good)) { $guard2Ok = $false }
        }
    } catch { $guard2Ok = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Safety guard - allow-list"; Resultat = $guard2Ok; Warn = $false })

    # A %TEMP% redirected to the profile must be refused
    $tempRedirOk = $true
    $oldTemp = $env:TEMP
    try {
        $env:TEMP = $env:USERPROFILE
        if (Test-SafeCleanupPath $env:TEMP) { $tempRedirOk = $false }
    } catch { $tempRedirOk = $false } finally { $env:TEMP = $oldTemp }
    $null = $checks.Add([pscustomobject]@{ Test = "Safety guard - redirected TEMP refused"; Resultat = $tempRedirOk; Warn = $false })

    # -OnlyTargets / -SkipTargets / opt-in groups must govern every action
    $selOk = $true
    $savedSkip = $SkipTargets; $savedOnly = $OnlyTargets; $savedPrefetch = $script:OptInEnabled['Prefetch']
    try {
        $script:SkipTargets = @('Recycle Bin'); $script:OnlyTargets = $null
        if (-not (Get-TargetSkipReason 'Recycle Bin')) { $selOk = $false }
        if (Get-TargetSkipReason 'DNS Cache')          { $selOk = $false }
        $script:SkipTargets = $null; $script:OnlyTargets = @('Brave Cache')
        if (Get-TargetSkipReason 'Brave Cache')                       { $selOk = $false }
        if (-not (Get-TargetSkipReason 'Recycle Bin'))                { $selOk = $false }
        if (-not (Get-TargetSkipReason 'DISM StartComponentCleanup')) { $selOk = $false }
        $script:SkipTargets = $null; $script:OnlyTargets = $null
        $script:OptInEnabled['Prefetch'] = $false
        if (-not (Get-TargetSkipReason 'Prefetch' 'Prefetch')) { $selOk = $false }
        $script:OnlyTargets = @('Prefetch')
        if (Get-TargetSkipReason 'Prefetch' 'Prefetch') { $selOk = $false }
    } catch { $selOk = $false } finally {
        $script:SkipTargets = $savedSkip; $script:OnlyTargets = $savedOnly; $script:OptInEnabled['Prefetch'] = $savedPrefetch
    }
    $null = $checks.Add([pscustomobject]@{ Test = "Filters: -Only/-Skip/opt-in on all actions"; Resultat = $selOk; Warn = $false })

    # A junction inside a target: detected, target refused, nothing deleted behind the link
    $ctOk = $true
    $sb = Join-Path $env:TEMP ('PFC_ct_' + [guid]::NewGuid().ToString('N'))
    $victim = Join-Path $sb 'victim'; $tgt = Join-Path $sb 'target'
    $savedTotal = $script:TotalSteps; $savedStep = $script:StepCounter; $savedRefused = $script:SafetyRefused
    try {
        New-Item -ItemType Directory $victim, $tgt -Force | Out-Null
        'keep' | Out-File (Join-Path $victim 'keep.txt') -Encoding ascii
        'x'    | Out-File (Join-Path $tgt 'a.txt') -Encoding ascii
        cmd /c mklink /J (Join-Path $tgt 'link') $victim | Out-Null
        if (@(Find-ReparsePoint -Root $tgt).Count -lt 1) { $ctOk = $false }
        $script:TotalSteps = 1; $script:StepCounter = 0
        Clear-Target 'SelfTest sandbox' $tgt
        if (-not (Test-Path -LiteralPath (Join-Path $victim 'keep.txt'))) { $ctOk = $false }
        if (-not (Test-Path -LiteralPath (Join-Path $tgt 'a.txt')))       { $ctOk = $false }
        if (-not ($Actions[$Actions.Count - 1] -match 'reparse')) { $ctOk = $false }
    } catch { $ctOk = $false } finally {
        if (Test-Path -LiteralPath (Join-Path $tgt 'link')) { cmd /c rmdir (Join-Path $tgt 'link') | Out-Null }
        Remove-Item -LiteralPath $sb -Recurse -Force -ErrorAction SilentlyContinue
        $script:TotalSteps = $savedTotal; $script:StepCounter = $savedStep; $script:SafetyRefused = $savedRefused
    }
    $null = $checks.Add([pscustomobject]@{ Test = "Clear-Target - junction inside refused"; Resultat = $ctOk; Warn = $false })

    # Report purge must never select the baseline or the history
    $purgeOk = $true
    $pd = Join-Path $env:TEMP ('PFC_purge_' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory $pd -Force | Out-Null
        foreach ($n in @('Windows-Preflight-Cleaner-Baseline.json', 'Windows-Preflight-Cleaner-History.csv',
                         'Windows-Preflight-Cleaner-old.json', 'Windows-Preflight-Cleaner-old.html', 'Transcript-old.log')) {
            $f = Join-Path $pd $n
            'x' | Out-File -LiteralPath $f
            (Get-Item -LiteralPath $f).LastWriteTime = (Get-Date).AddDays(-100)
        }
        $names = @(Get-ReportPurgeCandidates -Folder $pd -Cutoff (Get-Date).AddDays(-60) | ForEach-Object { $_.Name })
        if ($names -contains 'Windows-Preflight-Cleaner-Baseline.json') { $purgeOk = $false }
        if ($names -contains 'Windows-Preflight-Cleaner-History.csv')   { $purgeOk = $false }
        if ($names.Count -ne 3) { $purgeOk = $false }
    } catch { $purgeOk = $false } finally { Remove-Item -LiteralPath $pd -Recurse -Force -ErrorAction SilentlyContinue }
    $null = $checks.Add([pscustomobject]@{ Test = "Report purge spares Baseline/History"; Resultat = $purgeOk; Warn = $false })

    # The elevation relay must carry every bound parameter
    $relayOk = $true
    try {
        $r = Get-RelayArguments -Bound @{ Silent = [switch]$true; RetainReportsDays = 0; SkipTargets = @('A', 'B c') } -ScriptPath 'C:\Test Dir\x.ps1'
        if ($r -notcontains '-Silent')            { $relayOk = $false }
        if ($r -notcontains '-RetainReportsDays') { $relayOk = $false }
        elseif ($r[$r.IndexOf('-RetainReportsDays') + 1] -ne '0') { $relayOk = $false }
        if ($r -notcontains 'A,B c')              { $relayOk = $false }
    } catch { $relayOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Elevation relay - all parameters"; Resultat = $relayOk; Warn = $false })

    # A native command writing on stderr must neither throw nor hide its exit code
    $nativeOk = $true
    try {
        $code = Invoke-NativeQuiet -FilePath 'cmd.exe' -Arguments @('/c', 'echo err 1>&2 & exit 3')
        if ($code -ne 3) { $nativeOk = $false }
    } catch { $nativeOk = $false }
    $null = $checks.Add([pscustomobject]@{ Test = "Invoke-NativeQuiet - stderr + exit code"; Resultat = $nativeOk; Warn = $false })
    foreach ($c in $checks) {
        if ($c.Resultat) {
            Write-Step ("  {0,-49} : PASS" -f $c.Test) "OK"
        } elseif ($c.Warn) {
            Write-Step ("  {0,-49} : WARN (optional)" -f $c.Test) "WARN"
        } else {
            Write-Step ("  {0,-49} : FAIL" -f $c.Test) "ERROR"
        }
    }

    $failCount = @($checks | Where-Object { -not $_.Resultat -and -not $_.Warn }).Count
    $warnCount = @($checks | Where-Object { -not $_.Resultat -and $_.Warn }).Count
    $script:SelfTestFailCount = $failCount
    Write-Host ""
    if ($failCount -eq 0 -and $warnCount -eq 0) {
        Write-Host "  All tests passed." -ForegroundColor Green
    } elseif ($failCount -eq 0) {
        Write-Host "  $warnCount optional warning(s) - no blocking issue." -ForegroundColor Yellow
    } else {
        Write-Host "  $failCount test(s) failed, $warnCount warning(s)." -ForegroundColor Red
    }
    Write-Host ""
}

# ============================================================================
#  INITIALIZATION
# ============================================================================
$StartTime  = Get-Date
$TimeStamp  = $StartTime.ToString("yyyy-MM-dd_HH-mm-ss")
$ReportFolder = "$env:USERPROFILE\Desktop\Maintenance_Reports\Windows-Preflight-Cleaner"
if (-not (Test-Path $ReportFolder)) { New-Item -ItemType Directory -Path $ReportFolder -Force | Out-Null }

$HtmlFile     = Join-Path $ReportFolder "Windows-Preflight-Cleaner-$TimeStamp.html"
$JsonFile     = Join-Path $ReportFolder "Windows-Preflight-Cleaner-$TimeStamp.json"
$HistoryFile  = Join-Path $ReportFolder "Windows-Preflight-Cleaner-History.csv"
$BaselineFile = Join-Path $ReportFolder "Windows-Preflight-Cleaner-Baseline.json"
$TranscriptFile = Join-Path $ReportFolder "Transcript-$TimeStamp.log"

# Export-Csv: -NoTypeInformation is required on Windows PowerShell 5.1 (otherwise a "#TYPE" line
# is written) but obsolete, with a warning, on PowerShell 7+ where it is the default.
$CsvTypeParams = @{}
if ($PSVersionTable.PSVersion.Major -lt 6) { $CsvTypeParams['NoTypeInformation'] = $true }

# Run state. Initialised BEFORE the SelfTest dispatch so that the unit tests can call
# Clear-Target / Get-TargetSkipReason.
$Results = New-Object System.Collections.ArrayList
$Actions = New-Object System.Collections.ArrayList
$script:StepCounter = 0
$script:TotalSteps = 0
$script:TotalFilesRemoved = 0
$script:SafetyRefused = $false
$script:DismFailed = $false
$script:DismExitCode = $null
# Names recognised by -OnlyTargets / -SkipTargets while the run executes. Compared with
# the requested names at the end of the run to flag a typo (a mistyped name would
# otherwise silently match nothing).
$script:OnlyTargetsMatched = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$script:SkipTargetsMatched = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
# Targets skipped while Windows servicing (TiWorker.exe) is running: the servicing logs are
# open and being written (CBS.log), and deleting them would lose the very diagnostics
# needed if the servicing fails.
$script:BusyReason = $null
$script:BusyTargets = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($busyName in @('Windows Update', 'Windows Temp', 'DISM StartComponentCleanup', 'CBS Logs', 'DISM Logs', 'WindowsUpdate Logs')) { $null = $script:BusyTargets.Add($busyName) }
if ($SelfTest) {
    Invoke-SelfTest
    if (-not $Silent) { Read-Host "  Press ENTER to close" | Out-Null }
    $selfTestExitCode = 0
    if ($script:SelfTestFailCount -gt 0) { $selfTestExitCode = 1 }
    exit $selfTestExitCode
}

try { Start-Transcript -Path $TranscriptFile -ErrorAction SilentlyContinue | Out-Null } catch {}


Write-Host ""
Write-Host "====================================================" -ForegroundColor Magenta
Write-Host "   Windows-Preflight-Cleaner v$ScriptVersion$(if($DryRun){' [DRY RUN MODE]'})" -ForegroundColor Magenta
Write-Host "====================================================" -ForegroundColor Magenta
Write-Host ""

# Previous baseline (for the delta calculation)
$PreviousBaseline = $null
if (Test-Path $BaselineFile) {
    try { $PreviousBaseline = Get-Content -LiteralPath $BaselineFile -Raw | ConvertFrom-Json } catch {}
}

# Previous history (for the trend sparkline)
$PreviousHistoryRows = @()
if (Test-Path $HistoryFile) {
    try { $PreviousHistoryRows = Import-Csv -LiteralPath $HistoryFile -Delimiter ';' } catch {}
}

# ============================================================================
#  DYNAMIC TARGET DETECTION
# ============================================================================
# LibreWolf (Firefox-based): cache2 and startupCache live under %LOCALAPPDATA%, while
# %APPDATA% only holds the profile data (the v5.3.x paths never matched anything).
# Profile names are the union of both roots; the cache base is the Local profile folder
# when it exists, the Roaming one otherwise (legacy fallback).
$LibreWolfLocalRoot   = Join-Path $env:LOCALAPPDATA "LibreWolf\Profiles"
$LibreWolfRoamingRoot = Join-Path $env:APPDATA "LibreWolf\Profiles"
$LibreWolfProfiles = @()
$lwSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($lwRoot in @($LibreWolfLocalRoot, $LibreWolfRoamingRoot)) {
    if (Test-Path -LiteralPath $lwRoot) {
        foreach ($lwDir in @(Get-ChildItem -LiteralPath $lwRoot -Directory -ErrorAction SilentlyContinue)) {
            if ($lwSeen.Add($lwDir.Name)) {
                $lwBase = Join-Path $LibreWolfLocalRoot $lwDir.Name
                if (-not (Test-Path -LiteralPath $lwBase)) { $lwBase = $lwDir.FullName }
                $LibreWolfProfiles += [pscustomobject]@{ Name = $lwDir.Name; CacheBase = $lwBase }
            }
        }
    }
}

# Per-application WebView2 profiles (opt-in): every <app>\EBWebView folder found under
# %LOCALAPPDATA% has its own Default\Cache, Code Cache and GPUCache. The enumeration
# only runs when the group is enabled or a WebView2 target is named in -OnlyTargets.
$WebView2Targets = @()
$wantWebView2 = [bool]$script:OptInEnabled['WebView2'] -or [bool]($OnlyTargets | Where-Object { $_ -like 'WebView2*' })
if ($wantWebView2) {
    try {
        foreach ($wv in @(Get-ChildItem -LiteralPath $env:LOCALAPPDATA -Directory -Filter 'EBWebView' -Recurse -Depth 4 -Force -ErrorAction SilentlyContinue)) {
            $wvRel = $wv.Parent.FullName.Substring($env:LOCALAPPDATA.Length).TrimStart('\')
            $wvLabel = if ($wvRel -match '^Packages\\([^\\_]+)_') { $Matches[1] } else { $wvRel -replace '\\', '/' }
            foreach ($wvSub in @('Cache', 'Code Cache', 'GPUCache')) {
                $wvPath = Join-Path $wv.FullName ("Default\" + $wvSub)
                if (Test-Path -LiteralPath $wvPath) { $WebView2Targets += [pscustomobject]@{ Name = "WebView2 $wvSub [$wvLabel]"; Path = $wvPath } }
            }
        }
    } catch {}
}

# Windows servicing in progress (TiWorker.exe): the Windows Update download cache,
# C:\Windows\Temp and DISM are skipped (see $script:BusyTargets).
$script:BusyReason = Get-ServicingBusyReason

$SteamPath = $null
try {
    $regSteam = Get-ItemProperty -Path "HKCU:\Software\Valve\Steam" -ErrorAction SilentlyContinue
    if ($regSteam -and $regSteam.SteamPath -and (Test-Path $regSteam.SteamPath)) {
        $SteamPath = ($regSteam.SteamPath -replace '/', '\')
    }
} catch {}
$SteamSteps = if ($SteamPath) { 3 } else { 0 }

$OtherUserTempTargets = @()
try {
    $OtherUserDirs = Get-ChildItem "C:\Users" -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notin @($env:USERNAME, 'Public', 'Default', 'Default User', 'All Users') }
    foreach ($u in $OtherUserDirs) {
        $p = Join-Path $u.FullName "AppData\Local\Temp"
        if (Test-Path $p) { $OtherUserTempTargets += [pscustomobject]@{ Owner = $u.Name; Path = $p } }
    }
} catch {}

$script:TotalSteps = 36 + ($LibreWolfProfiles.Count * 2) + $OtherUserTempTargets.Count + $SteamSteps + $WebView2Targets.Count

# ============================================================================
#  INITIAL DISK STATE
# ============================================================================
$DriveC = Get-PSDrive C
[int64]$FreeBeforeBytes = $DriveC.Free
$FreeBeforeGB = [math]::Round($FreeBeforeBytes / 1GB, 2)
Write-Step "Free space before cleanup: $(Format-GB $FreeBeforeGB) GB" "INFO"
Write-Host ""
Write-Host "  " -NoNewline
Write-Host "✓" -NoNewline -ForegroundColor Green
Write-Host " cleaned   " -NoNewline -ForegroundColor DarkGray
Write-Host "~" -NoNewline -ForegroundColor Yellow
Write-Host " partial   " -NoNewline -ForegroundColor DarkGray
Write-Host "!" -NoNewline -ForegroundColor Red
Write-Host " locked/protected   " -NoNewline -ForegroundColor DarkGray
Write-Host "-" -NoNewline -ForegroundColor DarkGray
Write-Host " empty   " -NoNewline -ForegroundColor DarkGray
Write-Host "·" -NoNewline -ForegroundColor DarkGray
Write-Host " absent   " -NoNewline -ForegroundColor DarkGray
Write-Host "»" -NoNewline -ForegroundColor DarkGray
Write-Host " skipped" -ForegroundColor DarkGray
Write-Host ""

$optInActive = @($script:OptInEnabled.Keys | Where-Object { $script:OptInEnabled[$_] } | Sort-Object)
if ($optInActive.Count -gt 0) {
    Write-Step "Opt-in groups enabled: $($optInActive -join ', ')" "WARN"
    if ($script:OptInEnabled['OfflineDownloads']) { Write-Step "  OfflineDownloads can delete Spotify offline tracks and paused Steam downloads" "WARN" }
    if ($script:OptInEnabled['JumpLists'])        { Write-Step "  JumpLists removes pinned items (Quick Access, taskbar jump lists)" "WARN" }
    Write-Host ""
}
if ($script:BusyReason) {
    Write-Step "$($script:BusyReason) - Windows Update, Windows Temp, the servicing logs and DISM are skipped" "WARN"
    Write-Host ""
}

# ============================================================================
#  CLEANUP - WINDOWS UPDATE (stop/restart service)
#  The service is restarted only if this run stopped it (it may have been stopped or
#  disabled on purpose).
# ============================================================================
Write-Category "Windows Update"
$wuStopped = $false
try {
    if (-not $DryRun -and -not (Get-TargetSkipReason -Name "Windows Update")) { $wuStopped = Suspend-ServiceIfRunning -Name "wuauserv" }
    Clear-Target "Windows Update" "C:\Windows\SoftwareDistribution\Download"
} finally {
    if ($wuStopped) { Start-Service wuauserv -ErrorAction SilentlyContinue }
}

# ============================================================================
#  CLEANUP - TEMP FILES & SYSTEM CACHES
# ============================================================================
Write-Category "Temp files and system caches"
Clear-Target "User Temp"               $env:TEMP
Clear-Target "Windows Temp"            "C:\Windows\Temp"
Clear-Target "DirectX Cache"           (Join-Path $env:LOCALAPPDATA "D3DSCache") -Group "ShaderCaches"
Clear-Target "Delivery Optimization"   "C:\Windows\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache"
Clear-Target "Explorer Thumbnails"     (Join-Path $env:LOCALAPPDATA "Microsoft\Windows\Explorer") -Group "ShellCaches"
Clear-Target "WER ReportArchive"       "C:\ProgramData\Microsoft\Windows\WER\ReportArchive"
Clear-Target "WER ReportQueue"         "C:\ProgramData\Microsoft\Windows\WER\ReportQueue"
Clear-Target "WER Temp"                (Join-Path $env:LOCALAPPDATA "Microsoft\Windows\WER\Temp")
Clear-Target "CrashDumps"              (Join-Path $env:LOCALAPPDATA "CrashDumps")

# ============================================================================
#  CLEANUP - LOGS (opt-in: -IncludeDiagnosticLogs)
#  These logs explain failed updates and servicing errors.
# ============================================================================
Write-Category "Logs"
Clear-Target "WindowsUpdate Logs"  "C:\Windows\Logs\WindowsUpdate" -Group "DiagnosticLogs"
Clear-Target "CBS Logs"            "C:\Windows\Logs\CBS" -Group "DiagnosticLogs"
Clear-Target "DISM Logs"           "C:\Windows\Logs\DISM" -Group "DiagnosticLogs"
Clear-Target "Panther Setup Logs"  "C:\Windows\Panther" -Group "DiagnosticLogs"

# ============================================================================
#  CLEANUP - PREFETCH / MEMORY DUMPS
#  Prefetch is opt-in (-IncludePrefetch): it is often disabled already, and on a
#  non-SSD system drive clearing it slows the next boots and application launches.
# ============================================================================
Write-Category "Prefetch and memory dumps"
if ([bool]$script:OptInEnabled['Prefetch'] -or ($OnlyTargets -and ($OnlyTargets -contains 'Prefetch'))) {
    $pfEnabled = $true
    try {
        $pfValue = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' -Name EnablePrefetcher -ErrorAction Stop).EnablePrefetcher
        if ($pfValue -eq 0) { $pfEnabled = $false }
    } catch {}
    if (-not $pfEnabled) {
        Write-Step "  Prefetch is disabled on this system (EnablePrefetcher=0): nothing is collected" "INFO"
    } else {
        $pfMedia = Get-SystemDriveMediaType
        if ($pfMedia -ne 'SSD') { Write-Step "  System drive type is '$pfMedia': clearing Prefetch slows the next boots and application launches" "WARN" }
    }
}
Clear-Target "Prefetch"                "C:\Windows\Prefetch" -Group "Prefetch"
Clear-Target "Memory Dumps (Minidump)" "C:\Windows\Minidump"
Clear-Target "MEMORY.DMP"              "C:\Windows\MEMORY.DMP"

# ============================================================================
#  CLEANUP - SINGLE-FILE SYSTEM CACHES (opt-in: -IncludeShellCaches; FontCache is
#  stopped for the delete and restarted only if it was running)
# ============================================================================
Write-Category "Single-file system caches"
Clear-Target "IconCache.db" (Join-Path $env:LOCALAPPDATA "IconCache.db") -Group "ShellCaches"

$fontStopped = $false
try {
    if (-not $DryRun -and -not (Get-TargetSkipReason -Name "FNTCACHE.DAT" -Group "ShellCaches")) { $fontStopped = Suspend-ServiceIfRunning -Name "FontCache" }
    Clear-Target "FNTCACHE.DAT" "C:\Windows\System32\FNTCACHE.DAT" -Group "ShellCaches"
} finally {
    if ($fontStopped) { Start-Service FontCache -ErrorAction SilentlyContinue }
}

# ============================================================================
#  CLEANUP - DEV TOOLS
# ============================================================================
Write-Category "Development tools"
Clear-Target "npm Cache"   (Join-Path $env:APPDATA "npm-cache")
Clear-Target "pip Cache"   (Join-Path $env:LOCALAPPDATA "pip\Cache")
Clear-Target "cargo Cache" (Join-Path $env:USERPROFILE ".cargo\registry\cache")
Clear-Target "VS Code Cache"       (Join-Path $env:APPDATA "Code\Cache") -App "Code"
Clear-Target "VS Code CachedData"  (Join-Path $env:APPDATA "Code\CachedData") -App "Code"
Clear-Target "VS Code Logs"        (Join-Path $env:APPDATA "Code\logs") -App "Code"
Clear-Target "VS Code GPUCache"    (Join-Path $env:APPDATA "Code\GPUCache") -App "Code"

# ============================================================================
#  CLEANUP - WEBVIEW2 (opt-in: -IncludeWebView2)
#  WebView2 caches are per application (<app>\EBWebView\Default\...), not in a single
#  shared folder: the generic EdgeWebView\User Data path of v5.1-5.3 never existed.
#  Cache only: regenerates automatically.
# ============================================================================
Write-Category "WebView2"
if ($WebView2Targets.Count -gt 0) {
    foreach ($wvTarget in $WebView2Targets) { Clear-Target $wvTarget.Name $wvTarget.Path }
} else {
    Write-Step "WebView2: per-application caches are opt-in (-IncludeWebView2), none processed" "INFO"
}

# ============================================================================
#  CLEANUP - RECENT ACCESS HISTORY (opt-in: -IncludeJumpLists)
#  WARNING: AutomaticDestinations also stores the PINNED items (Quick Access pins,
#  taskbar jump list pins): they are lost when these folders are cleared.
# ============================================================================
Write-Category "Recent access history"
Clear-Target "Automatic JumpLists" (Join-Path $env:APPDATA "Microsoft\Windows\Recent\AutomaticDestinations") -Group "JumpLists"
Clear-Target "Custom JumpLists"    (Join-Path $env:APPDATA "Microsoft\Windows\Recent\CustomDestinations") -Group "JumpLists"

# ============================================================================
#  CLEANUP - NVIDIA (opt-in: -IncludeShaderCaches)
# ============================================================================
Write-Category "NVIDIA"
Clear-Target "NVIDIA DXCache"    (Join-Path $env:LOCALAPPDATA "NVIDIA\DXCache") -Group "ShaderCaches"
Clear-Target "NVIDIA GLCache"    (Join-Path $env:LOCALAPPDATA "NVIDIA\GLCache") -Group "ShaderCaches"
Clear-Target "NVIDIA OptixCache" (Join-Path $env:LOCALAPPDATA "NVIDIA\OptixCache") -Group "ShaderCaches"

# ============================================================================
#  CLEANUP - SPOTIFY
#  Storage holds the cache AND the offline downloads: opt-in (-IncludeOfflineDownloads).
# ============================================================================
Write-Category "Spotify"
Clear-Target "Spotify Storage Cache" (Join-Path $env:LOCALAPPDATA "Spotify\Storage") -Group "OfflineDownloads" -App "Spotify"
Clear-Target "Spotify Data Cache"    (Join-Path $env:LOCALAPPDATA "Spotify\Data") -App "Spotify"

# ============================================================================
#  CLEANUP - STEAM (conditional on registry detection)
#  htmlcache lives under %LOCALAPPDATA%\Steam in current Steam versions (legacy: Steam
#  folder). steamapps\downloading holds the resume data of paused downloads: opt-in.
# ============================================================================
Write-Category "Steam"
if ($SteamPath) {
    $steamHtmlPath = Join-Path $env:LOCALAPPDATA "Steam\htmlcache"
    if (-not (Test-Path -LiteralPath $steamHtmlPath)) { $steamHtmlPath = Join-Path $SteamPath "htmlcache" }
    Clear-Target "Steam AppCache"          (Join-Path $SteamPath "appcache") -App "steam"
    Clear-Target "Steam HtmlCache"         $steamHtmlPath -App "steam"
    Clear-Target "Steam Incomplete Downloads" (Join-Path $SteamPath "steamapps\downloading") -Group "OfflineDownloads" -App "steam"
} else {
    Write-Step "Steam: not detected via the registry, targets skipped" "WARN"
}

# ============================================================================
#  CLEANUP - BROWSERS (skipped while the browser is open, see -ForceRunningApps)
# ============================================================================
Write-Category "Browsers"
Clear-Target "Brave Cache"      (Join-Path $env:LOCALAPPDATA "BraveSoftware\Brave-Browser\User Data\Default\Cache") -App "brave"
Clear-Target "Brave Code Cache" (Join-Path $env:LOCALAPPDATA "BraveSoftware\Brave-Browser\User Data\Default\Code Cache") -App "brave"
Clear-Target "Brave GPU Cache"  (Join-Path $env:LOCALAPPDATA "BraveSoftware\Brave-Browser\User Data\Default\GPUCache") -App "brave"

foreach ($lw in $LibreWolfProfiles) {
    Clear-Target "LibreWolf Cache [$($lw.Name)]"        (Join-Path $lw.CacheBase "cache2") -App "librewolf"
    Clear-Target "LibreWolf StartupCache [$($lw.Name)]" (Join-Path $lw.CacheBase "startupCache") -App "librewolf"
}

# ============================================================================
#  CLEANUP - MULTI-USER TEMP PROFILES (new in v5)
# ============================================================================
if ($OtherUserTempTargets -and $OtherUserTempTargets.Count -gt 0) {
    Write-Category "Multi-user temp profiles"
    foreach ($t in $OtherUserTempTargets) {
        Clear-Target "Temp [$($t.Owner)]" $t.Path
    }
}

# ============================================================================
#  DNS & RECYCLE BIN
#  Both are named targets: they honour -SkipTargets / -OnlyTargets. The Recycle Bin is
#  measured before/after and "emptied" is only reported when it is actually empty.
# ============================================================================
Write-Category "DNS and recycle bin"
$dnsSkip = Get-TargetSkipReason -Name "DNS Cache"
if ($dnsSkip) {
    Write-ActionLine -Name "DNS Cache" -Icon "»" -IconColor "DarkGray" -Detail $dnsSkip
} elseif ($DryRun) {
    Write-ActionLine -Name "DNS Cache" -Icon "≈" -IconColor "Yellow" -Detail "simulation: skipped" -DetailColor "Yellow"
} else {
    try {
        $dnsCode = Invoke-NativeQuiet -FilePath 'ipconfig.exe' -Arguments @('/flushdns')
        if ($dnsCode -eq 0) {
            Write-ActionLine -Name "DNS Cache" -Icon "✓" -IconColor "Green" -Detail "flushed" -DetailColor "Gray"
            $null = $Actions.Add("DNS Cache flushed")
        } else {
            Write-ActionLine -Name "DNS Cache" -Icon "~" -IconColor "Yellow" -Detail "exit code $dnsCode" -DetailColor "Yellow"
        }
    } catch {
        Write-ActionLine -Name "DNS Cache" -Icon "!" -IconColor "Red" -Detail "flush failed" -DetailColor "Red"
    }
}

$rbSkip = Get-TargetSkipReason -Name "Recycle Bin"
if ($rbSkip) {
    Write-ActionLine -Name "Recycle Bin" -Icon "»" -IconColor "DarkGray" -Detail $rbSkip
} else {
    $rbBefore = Get-RecycleBinStats
    if ($DryRun) {
        Write-ActionLine -Name "Recycle Bin" -Icon "≈" -IconColor "Yellow" -Detail "simulation: $(Format-Size $rbBefore.Bytes) would be freed" -DetailColor "Yellow"
        Add-Result "Recycle Bin" $rbBefore.Bytes $rbBefore.Bytes 0 $rbBefore.Bytes
    } elseif ($rbBefore.Items -eq 0) {
        Write-ActionLine -Name "Recycle Bin" -Icon "-" -IconColor "DarkGray" -Detail "nothing to clean"
    } else {
        $swRb = [System.Diagnostics.Stopwatch]::StartNew()
        $rbError = ""
        try { Clear-RecycleBin -Force -ErrorAction Stop } catch { $rbError = $_.Exception.Message }
        $swRb.Stop()
        $rbAfter = Get-RecycleBinStats
        [int]$rbRemoved = [math]::Max(0, $rbBefore.Items - $rbAfter.Items)
        Add-Result "Recycle Bin" $rbBefore.Bytes $rbAfter.Bytes $rbRemoved $null $swRb.ElapsedMilliseconds $rbAfter.Items
        $script:TotalFilesRemoved += $rbRemoved
        $rbGain = [math]::Max(0L, $rbBefore.Bytes - $rbAfter.Bytes)
        if ($rbAfter.Items -eq 0) {
            Write-ActionLine -Name "Recycle Bin" -Icon "✓" -IconColor "Green" -Detail "emptied ($(Format-Size $rbGain))" -DetailColor "Gray"
            $null = $Actions.Add("Recycle Bin emptied ($rbRemoved item(s))")
        } else {
            Write-ActionLine -Name "Recycle Bin" -Icon "~" -IconColor "Yellow" -Detail "partial: $($rbAfter.Items) item(s) left $rbError" -DetailColor "Yellow"
            $null = $Actions.Add("Recycle Bin : partial cleanup ($rbRemoved removed, $($rbAfter.Items) locked)")
        }
    }
}

# ============================================================================
#  SYSTEM RESTORE POINT (optional)
#  "created" is only reported when a NEW restore point exists afterwards (Windows can
#  silently refuse one inside its throttle window, or when System Protection is off).
# ============================================================================
if ($CreateRestorePoint) {
    Write-Category "System restore point"
    $rpSkip = Get-TargetSkipReason -Name "Restore Point"
    if ($rpSkip) {
        Write-ActionLine -Name "Restore Point" -Icon "»" -IconColor "DarkGray" -Detail $rpSkip
    } elseif ($DryRun) {
        Write-ActionLine -Name "Restore Point" -Icon "≈" -IconColor "Yellow" -Detail "simulation: skipped" -DetailColor "Yellow"
    } else {
        Write-Step "Creating a system restore point..."
        try {
            $rpBefore = Get-LastRestorePointSequence
            Enable-ComputerRestore -Drive "C:\" -ErrorAction SilentlyContinue
            Checkpoint-Computer -Description "Before Windows-Preflight-Cleaner v5 ($TimeStamp)" -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop -WarningVariable rpWarn
            $rpAfter = Get-LastRestorePointSequence
            if ($rpAfter -gt $rpBefore) {
                Write-ActionLine -Name "Restore Point" -Icon "✓" -IconColor "Green" -Detail "created" -DetailColor "Gray"
                $null = $Actions.Add("System restore point created")
            } else {
                Write-ActionLine -Name "Restore Point" -Icon "~" -IconColor "Yellow" -Detail "not created (Windows throttle 1/24h or System Protection disabled) $rpWarn" -DetailColor "Yellow"
                $null = $Actions.Add("System restore point NOT created")
            }
        } catch {
            Write-ActionLine -Name "Restore Point" -Icon "~" -IconColor "Yellow" -Detail "failed or Windows throttle (1 max/24h) - $($_.Exception.Message)" -DetailColor "Yellow"
        }
    }
}

# ============================================================================
#  DISM - COMPONENT CLEANUP (with optional ResetBase)
#  Judged on the DISM exit code (0 = success, 3010 = success + reboot required).
# ============================================================================
Write-Category "DISM - component cleanup"
$dismSkip = Get-TargetSkipReason -Name "DISM StartComponentCleanup"
if ($dismSkip) {
    Write-ActionLine -Name "DISM StartComponentCleanup" -Icon "»" -IconColor "DarkGray" -Detail $dismSkip
} elseif ($DryRun) {
    Write-ActionLine -Name "DISM StartComponentCleanup" -Icon "≈" -IconColor "Yellow" -Detail "simulation: not run" -DetailColor "Yellow"
} else {
    if ($ResetBase -and -not $Silent) {
        Write-Host ""
        Write-Host "  WARNING: -ResetBase PERMANENTLY removes old versions of" -ForegroundColor Red
        Write-Host "  Windows components (WinSxS). No update rollback will be" -ForegroundColor Red
        Write-Host "  possible after this operation." -ForegroundColor Red
        $confirmReset = Read-Host "  Confirm ResetBase? [y/N]"
        if ($confirmReset -notmatch '^[Yy]') {
            Write-ActionLine -Name "ResetBase" -Icon "~" -IconColor "Yellow" -Detail "cancelled by the user, standard StartComponentCleanup kept" -DetailColor "Yellow"
            $ResetBase = $false
        }
    }

    $dismSuffix = if ($ResetBase) { ' /ResetBase' } else { '' }
    Write-Step "DISM StartComponentCleanup$dismSuffix running (can take several minutes)..."
    try {
        $dism = Invoke-DismCleanup -ResetBaseFlag ([bool]$ResetBase)
        $script:DismExitCode = $dism.ExitCode
        switch ($dism.ExitCode) {
            0 {
                Write-ActionLine -Name "DISM StartComponentCleanup" -Icon "✓" -IconColor "Green" -Detail "completed" -DetailColor "Gray"
                $null = $Actions.Add("DISM StartComponentCleanup$dismSuffix completed")
            }
            3010 {
                Write-ActionLine -Name "DISM StartComponentCleanup" -Icon "✓" -IconColor "Green" -Detail "completed - reboot required (3010)" -DetailColor "Gray"
                $null = $Actions.Add("DISM StartComponentCleanup$dismSuffix completed (reboot required)")
            }
            default {
                $script:DismFailed = $true
                $dismHex = '0x{0:X8}' -f $dism.ExitCode
                Write-ActionLine -Name "DISM StartComponentCleanup" -Icon "!" -IconColor "Red" -Detail "failed - exit code $($dism.ExitCode) ($dismHex) - see C:\Windows\Logs\DISM\dism.log" -DetailColor "Red"
                $null = $Actions.Add("DISM StartComponentCleanup$dismSuffix FAILED (exit code $($dism.ExitCode))")
            }
        }
    } catch {
        $script:DismFailed = $true
        Write-ActionLine -Name "DISM StartComponentCleanup" -Icon "!" -IconColor "Red" -Detail "failed - $($_.Exception.Message)" -DetailColor "Red"
        $null = $Actions.Add("DISM StartComponentCleanup$dismSuffix FAILED ($($_.Exception.Message))")
    }
}

# ============================================================================
#  FINAL CALCULATIONS
# ============================================================================
Write-Host ""
$DriveC = Get-PSDrive C
[int64]$FreeAfterBytes = $DriveC.Free
$FreeAfterGB = [math]::Round($FreeAfterBytes / 1GB, 2)
$DiskGainGB  = [math]::Round(($FreeAfterBytes - $FreeBeforeBytes) / 1GB, 2)   # signed: free space change, may be negative
if ($DiskGainGB -eq 0) { $DiskGainGB = [double]0 }   # no "-0" (negative zero is printed by PowerShell 7)

$RecoveredMeasure = $Results | Measure-Object -Property GainBytes -Sum
[int64]$RecoveredBytes = if ($RecoveredMeasure -and $null -ne $RecoveredMeasure.Sum) { $RecoveredMeasure.Sum } else { 0L }
$RecoveredGB = [math]::Round($RecoveredBytes / 1GB, 2)

$EndTime  = Get-Date
$ElapsedSpan = $EndTime - $StartTime
$Duration = "{0:00} min {1:00} s" -f [int][math]::Floor($ElapsedSpan.TotalMinutes), $ElapsedSpan.Seconds

Write-Step "Free space after cleanup: $(Format-GB $FreeAfterGB) GB (free space change: $(Format-GB $DiskGainGB) GB)" "OK"
Write-Step "Total volume identified as cleanable: $(Format-GB $RecoveredGB) GB" "OK"
Write-Step "Items removed: $($script:TotalFilesRemoved)" "OK"
$LockedTargets = @($Results | Where-Object { $_.ItemsRemaining -gt 0 })
if ($LockedTargets.Count -gt 0) {
    $lockedNames = ($LockedTargets | Select-Object -ExpandProperty Target) -join ", "
    # AfterBytes for a locked target corresponds exactly to what could not be
    # removed (robocopy /MIR would have removed everything otherwise): this
    # is therefore a reliable measurement, not an estimate, of the space
    # blocked by the lock/protection.
    $lockedMeasure = $LockedTargets | Measure-Object -Property AfterBytes -Sum
    $lockedBytes = if ($lockedMeasure -and $null -ne $lockedMeasure.Sum) { $lockedMeasure.Sum } else { 0L }
    Write-Step "Targets with items not removed (locked/protected): $($LockedTargets.Count) -> $lockedNames ($(Format-Size $lockedBytes) not reclaimed)" "WARN"
}

# Typo detection in -OnlyTargets/-SkipTargets: if a name supplied by the
# user matched no real target during the whole run, that's most likely a
# typing mistake that silently made the filter a no-op for that name
# (without raising a PowerShell error, since -contains does not validate
# that the target exists).
if ($OnlyTargets) {
    $unmatchedOnly = @($OnlyTargets | Where-Object { -not $script:OnlyTargetsMatched.Contains($_) })
    if ($unmatchedOnly.Count -gt 0) {
        Write-Step "WARNING -OnlyTargets: no target matches '$($unmatchedOnly -join "', '")' (check spelling)" "WARN"
    }
}
if ($SkipTargets) {
    $unmatchedSkip = @($SkipTargets | Where-Object { -not $script:SkipTargetsMatched.Contains($_) })
    if ($unmatchedSkip.Count -gt 0) {
        Write-Step "WARNING -SkipTargets: no target matches '$($unmatchedSkip -join "', '")' (check spelling)" "WARN"
    }
}

Write-Step "Total duration: $Duration" "OK"
Write-Host ""

# Delta vs previous run
$DeltaText = $null
if ($PreviousBaseline -and $PreviousBaseline.FreeAfterGB) {
    $deltaVal  = [math]::Round($FreeAfterGB - [double]$PreviousBaseline.FreeAfterGB, 2)
    if ($deltaVal -eq 0) { $deltaVal = [double]0 }
    $deltaSign = if ($deltaVal -ge 0) { '+' } else { '' }
    $DeltaText = "Free space change since the run on $($PreviousBaseline.Date): $deltaSign$(Format-GB $deltaVal) GB"
    Write-Step $DeltaText "INFO"
}

# ============================================================================
#  BASELINE JSON EXPORT (for the next run's delta)
# ============================================================================
# The baseline feeds the next run's delta: a simulation must not overwrite it.
if (-not $DryRun) {
    try {
        [pscustomobject]@{
            Date         = $StartTime.ToString("yyyy-MM-dd HH:mm:ss")
            Version      = $ScriptVersion
            DiskGainGB   = $DiskGainGB
            RecoveredGB  = $RecoveredGB
            FilesRemoved = $script:TotalFilesRemoved
            FreeAfterGB  = $FreeAfterGB
            Duration     = $Duration
        } | ConvertTo-Json | Out-File -LiteralPath $BaselineFile -Encoding utf8 -Force
    } catch {}
}

# ============================================================================
#  TREND SPARKLINE (last 10 runs)
# ============================================================================
# Culture-tolerant parsing (the CSV holds "0,08" under fr-FR); simulation rows are ignored.
$TrendValues = @()
try {
    $TrendValues = @($PreviousHistoryRows |
        Where-Object { -not ($_.PSObject.Properties['DryRunMode'] -and $_.DryRunMode -eq 'True') } |
        Select-Object -Last 9 |
        ForEach-Object { ConvertTo-InvariantDouble $_.DiskGainGB } |
        Where-Object { $null -ne $_ })
} catch {}
if (-not $DryRun) { $TrendValues += [double]$DiskGainGB }
$SparklineSvg = Get-SparklineSvg -Values $TrendValues

# ============================================================================
#  HISTORY CSV EXPORT
# ============================================================================
try {
    [pscustomobject]@{
        Date              = $StartTime.ToString("yyyy-MM-dd HH:mm:ss")
        Version           = $ScriptVersion
        DiskGainGB        = $DiskGainGB
        CumulativeGainGB  = $RecoveredGB
        FilesRemoved      = $script:TotalFilesRemoved
        FreeAfterGB       = $FreeAfterGB
        Duration          = $Duration
        DryRunMode        = [bool]$DryRun
    } | Export-Csv -LiteralPath $HistoryFile -Append @CsvTypeParams -Delimiter ';' -Encoding UTF8
} catch {
    Write-Step "History CSV: write failed - $($_.Exception.Message)" "WARN"
}

# ============================================================================
#  FULL JSON EXPORT
# ============================================================================
try {
    [pscustomobject]@{
        Version           = $ScriptVersion
        Date              = $StartTime.ToString("yyyy-MM-dd HH:mm:ss")
        Machine           = $env:COMPUTERNAME
        User              = $env:USERNAME
        DryRunMode        = [bool]$DryRun
        DurationSeconds   = [math]::Round(($EndTime - $StartTime).TotalSeconds, 1)
        FreeBeforeGB      = $FreeBeforeGB
        FreeAfterGB       = $FreeAfterGB
        DiskGainGB        = $DiskGainGB
        CumulativeGainGB  = $RecoveredGB
        FilesRemoved      = $script:TotalFilesRemoved
        RestorePoint      = [bool]$CreateRestorePoint
        ResetBaseUsed     = [bool]$ResetBase
        RecoveredGB       = $RecoveredGB
        DismExitCode      = $script:DismExitCode
        OptInGroups       = @($script:OptInEnabled.Keys | Where-Object { $script:OptInEnabled[$_] } | Sort-Object)
        SafetyRefused     = [bool]$script:SafetyRefused
        Results           = $Results
        Actions           = $Actions
    } | ConvertTo-Json -Depth 6 | Out-File -LiteralPath $JsonFile -Encoding utf8 -Force
} catch {
    Write-Step "JSON export: write failed - $($_.Exception.Message)" "WARN"
}

# ============================================================================
#  SYSTEM INFO & TOP GAINS (for the HTML report)
# ============================================================================
$OsCaption = "Windows"
$CpuName   = "N/A"
$RamGB     = 0.0
[int64]$DiskTotalBytes = 0

try {
    $osInfo = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($osInfo) { $OsCaption = "$($osInfo.Caption) - Build $($osInfo.BuildNumber)" }
} catch {}
try {
    $cpuInfo = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cpuInfo) { $CpuName = $cpuInfo.Name.Trim() }
} catch {}
try {
    $csInfo = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($csInfo) { $RamGB = [math]::Round($csInfo.TotalPhysicalMemory / 1GB, 1) }
} catch {}
try {
    $diskInfo = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction SilentlyContinue
    if ($diskInfo) { $DiskTotalBytes = [int64]$diskInfo.Size }
} catch {}

$DiskTotalGB     = if ($DiskTotalBytes -gt 0) { [math]::Round($DiskTotalBytes / 1GB, 1) } else { 0 }
$DiskUsedPercent = if ($DiskTotalBytes -gt 0) { [math]::Round((($DiskTotalBytes - $FreeAfterBytes) / $DiskTotalBytes) * 100, 1) } else { 0 }
$DiskGainPercent = if ($DiskTotalBytes -gt 0) { [math]::Round(($RecoveredBytes / $DiskTotalBytes) * 100, 2) } else { 0 }

$TopGains = @($Results | Where-Object { $_.GainBytes -gt 0 } | Sort-Object -Property GainBytes -Descending | Select-Object -First 5)

# ============================================================================
#  HTML REPORT
# ============================================================================
$RowsHtml = New-Object System.Collections.Generic.List[string]
foreach ($r in $Results) {
    # Same classification logic as Clear-Target in the console (console/HTML
    # consistency): distinguishes cleaned / partial / locked / empty /
    # simulation, instead of the sole "GainBytes=0 and ItemsRemoved=0"
    # criterion, which conflated "already empty folder" with "locked,
    # nothing could be removed".
    $remaining = if ($r.PSObject.Properties.Name -contains 'ItemsRemaining') { $r.ItemsRemaining } else { 0 }
    if ($DryRun) {
        if ($r.GainBytes -gt 0) {
            $rowClass = " class='row-partial'"
            $statusBadge = "<span class='status-badge status-sim' title='Simulation'>&#8776;</span>"
        } else {
            $rowClass = " class='row-empty'"
            $statusBadge = "<span class='status-badge status-empty' title='Empty'>-</span>"
        }
    } elseif ($remaining -gt 0 -and $r.ItemsRemoved -eq 0) {
        $rowClass = " class='row-locked'"
        $statusBadge = "<span class='status-badge status-locked' title='Locked or protected'>&#33;</span>"
    } elseif ($remaining -gt 0 -and $r.ItemsRemoved -gt 0) {
        $rowClass = " class='row-partial'"
        $statusBadge = "<span class='status-badge status-partial' title='Partially cleaned'>~</span>"
    } elseif ($r.ItemsRemoved -gt 0 -or $r.GainBytes -gt 0) {
        $rowClass = ""
        $statusBadge = "<span class='status-badge status-ok' title='Cleaned'>&#10003;</span>"
    } else {
        $rowClass = " class='row-empty'"
        $statusBadge = "<span class='status-badge status-empty' title='Empty'>-</span>"
    }
    $gainClass = if ($r.GainBytes -gt 0) { "gain-pos" } else { "gain-zero" }
    $durationTxt = if ($r.DurationMs -gt 0) { "$($r.DurationMs) ms" } else { "-" }
    $RowsHtml.Add("<tr$rowClass><td class='num'>$statusBadge</td><td>$(He $r.Target)</td><td class='num'>$(He $r.BeforeFormatted)</td><td class='num'>$(He $r.AfterFormatted)</td><td class='num $gainClass'>$(He $r.GainFormatted)</td><td class='num'>$($r.ItemsRemoved)</td><td class='num'>$(He $durationTxt)</td></tr>")
}
$ResultsTableRows = [string]::Join("`n", $RowsHtml)
if ($Results.Count -eq 0) {
    # Same fallback logic as the "Top gains" section (No significant gain)
    # for a fully empty table: happens if -OnlyTargets matches no target
    # (typo) or if -SkipTargets excludes everything, instead of an empty
    # table body with no explanation.
    $unmatchedOnlyHtml = @()
    if ($OnlyTargets) { $unmatchedOnlyHtml = @($OnlyTargets | Where-Object { -not $script:OnlyTargetsMatched.Contains($_) }) }
    $emptyReason = if ($OnlyTargets -and $unmatchedOnlyHtml.Count -gt 0) { "no target matches -OnlyTargets (check spelling)" }
                   elseif ($OnlyTargets) { "the targets named in -OnlyTargets are actions, see the action log" }
                   elseif ($SkipTargets) { "all targets were excluded by -SkipTargets" }
                   else { "no target processed" }
    $ResultsTableRows = "<tr><td colspan='7' style='text-align:center; color: var(--muted); padding: 20px;'>No target processed - $(He $emptyReason)</td></tr>"
}

$ActionsHtml = New-Object System.Collections.Generic.List[string]
foreach ($a in $Actions) {
    if ($a -match ' : locked ' -or $a -match 'SAFETY' -or $a -match 'FAILED') {
        $ActionsHtml.Add("<li class='action-locked'><span class='action-icon'>&#33;</span>$(He $a)</li>")
    } elseif ($a -match 'partial cleanup' -or $a -match 'NOT created') {
        $ActionsHtml.Add("<li class='action-partial'><span class='action-icon'>~</span>$(He $a)</li>")
    } elseif ($a -match ' : simulation ') {
        $ActionsHtml.Add("<li class='action-sim'><span class='action-icon'>&#8776;</span>$(He $a)</li>")
    } elseif ($a -match 'nothing to clean') {
        $ActionsHtml.Add("<li class='action-neutral'><span class='action-icon'>&#9675;</span>$(He $a)</li>")
    } else {
        $ActionsHtml.Add("<li class='action-ok'><span class='action-icon'>&#10003;</span>$(He $a)</li>")
    }
}
$ActionsListItems = [string]::Join("`n", $ActionsHtml)

$TopGainsHtml = New-Object System.Collections.Generic.List[string]
foreach ($g in $TopGains) {
    $TopGainsHtml.Add("<li><span class='top-gain-name'>$(He $g.Target)</span><span class='top-gain-size'>$(He $g.GainFormatted)</span></li>")
}
if ($TopGainsHtml.Count -eq 0) {
    $TopGainsHtml.Add("<li><span class='top-gain-name'>No significant gain on this run</span></li>")
}
$TopGainsListItems = [string]::Join("`n", $TopGainsHtml)

$DeltaBlockHtml = ""
if ($DeltaText) {
    $DeltaBlockHtml = "<div class='card-sub'>$(He $DeltaText)</div>"
}

$DryRunBadgeHtml = ""
if ($DryRun) {
    $DryRunBadgeHtml = "<span class='badge-sim'>DRY RUN MODE</span>"
}

$SparklineSectionHtml = ""
if ($SparklineSvg) {
    $SparklineSectionHtml = @"
<div class="section-title">Trend (last 10 runs)</div>
<div class="card">$SparklineSvg</div>
"@
}

$Html = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Cleanup Report - $env:COMPUTERNAME</title>
<style>
  :root {
    --bg:        #0d1117;
    --surface:   #161b22;
    --surface2:  #1f2937;
    --border:    #30363d;
    --accent:    #3b82f6;
    --accent2:   #22d3ee;
    --green:     #22c55e;
    --yellow:    #eab308;
    --red:       #ef4444;
    --text:      #e6edf3;
    --muted:     #8b949e;
    --radius:    10px;
  }
  *, *::before, *::after { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    font-family: 'Segoe UI', system-ui, sans-serif;
    background: var(--bg);
    color: var(--text);
    font-size: 14px;
    line-height: 1.6;
    padding: 28px 20px;
  }
  .wrap { max-width: 960px; margin: 0 auto; }

  .header {
    display: flex; align-items: center; gap: 16px;
    border-bottom: 1px solid var(--border);
    padding-bottom: 20px; margin-bottom: 24px;
  }
  .header-icon {
    width: 48px; height: 48px; border-radius: 12px;
    background: linear-gradient(135deg, var(--accent), var(--accent2));
    display: flex; align-items: center; justify-content: center;
    font-size: 22px; flex-shrink: 0;
  }
  .header h1 { font-size: 22px; font-weight: 700; letter-spacing: -.3px; }
  .header .sub { color: var(--muted); font-size: 12px; margin-top: 2px; }
  .badge-sim {
    background-color: #b35900; color: #fff;
    padding: 3px 9px; border-radius: 6px;
    font-size: 12px; margin-left: 10px; vertical-align: middle;
  }

  .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 14px; margin-bottom: 20px; }
  .card {
    background: var(--surface); border: 1px solid var(--border);
    border-radius: var(--radius); padding: 18px 20px;
  }
  .card.wide { grid-column: 1 / -1; }
  .card-label { font-size: 11px; color: var(--muted); text-transform: uppercase; letter-spacing: .06em; margin-bottom: 6px; }
  .card-value { font-size: 28px; font-weight: 700; line-height: 1.1; }
  .card-value.accent  { color: var(--accent2); }
  .card-value.green   { color: var(--green); }
  .card-sub { font-size: 12px; color: var(--muted); margin-top: 4px; }

  .disk-bar-wrap { margin-top: 12px; }
  .disk-bar-labels { display: flex; justify-content: space-between; font-size: 11px; color: var(--muted); margin-bottom: 5px; }
  .disk-bar-track { height: 8px; background: var(--surface2); border-radius: 4px; overflow: hidden; }
  .disk-bar-used  { height: 100%; background: var(--border); border-radius: 4px; position: relative; }
  .disk-bar-gain  { position: absolute; right: 0; top: 0; height: 100%; background: linear-gradient(90deg, var(--accent), var(--accent2)); border-radius: 4px; }

  .section-title {
    font-size: 13px; font-weight: 600; color: var(--muted);
    text-transform: uppercase; letter-spacing: .06em;
    margin: 24px 0 12px;
  }

  table { width: 100%; border-collapse: collapse; }
  th {
    background: var(--surface2); color: var(--muted);
    font-size: 11px; font-weight: 600;
    text-transform: uppercase; letter-spacing: .05em;
    padding: 10px 12px; text-align: left;
    border-bottom: 1px solid var(--border);
  }
  td { padding: 9px 12px; border-bottom: 1px solid var(--border); vertical-align: middle; }
  tr:last-child td { border-bottom: none; }
  tr:hover td { background: var(--surface2); }
  .num { text-align: right; font-variant-numeric: tabular-nums; font-size: 13px; }
  .gain-pos  { color: var(--green); font-weight: 600; }
  .gain-zero { color: var(--muted); }
  tr.row-empty td { color: var(--muted); opacity: .55; }
  tr.row-empty:hover td { opacity: 1; }
  tr.row-locked td { border-left: 3px solid var(--red); }
  tr.row-partial td { border-left: 3px solid var(--yellow); }
  .status-badge { display: inline-flex; align-items: center; justify-content: center; width: 18px; height: 18px; border-radius: 4px; font-size: 12px; font-weight: 700; }
  .status-ok      { color: var(--green); }
  .status-locked  { color: var(--red); }
  .status-partial { color: var(--yellow); }
  .status-empty   { color: var(--muted); }
  .status-sim     { color: var(--yellow); }
  .status-legend { display: flex; flex-wrap: wrap; gap: 16px; margin: -6px 0 14px 2px; font-size: 12px; color: var(--muted); }
  .status-legend span { display: inline-flex; align-items: center; gap: 5px; }

  .action-list { list-style: none; display: flex; flex-direction: column; gap: 6px; }
  .action-list li {
    padding: 7px 12px; background: var(--surface2);
    border-radius: 6px; font-size: 13px;
    display: flex; align-items: center; gap: 8px;
  }
  .action-list li.action-ok { color: var(--text); border-left: 3px solid var(--green); }
  .action-list li.action-neutral { color: var(--muted); border-left: 3px solid var(--border); }
  .action-list li.action-locked { color: var(--text); border-left: 3px solid var(--red); }
  .action-list li.action-partial { color: var(--text); border-left: 3px solid var(--yellow); }
  .action-list li.action-sim { color: var(--muted); border-left: 3px solid var(--yellow); }
  .action-icon { font-size: 12px; flex-shrink: 0; width: 14px; text-align: center; }
  .action-ok .action-icon { color: var(--green); }
  .action-neutral .action-icon { color: var(--muted); }
  .action-locked .action-icon { color: var(--red); }
  .action-partial .action-icon { color: var(--yellow); }
  .action-sim .action-icon { color: var(--yellow); }

  .top-gains-list { list-style: none; display: flex; flex-direction: column; gap: 6px; }
  .top-gains-list li {
    display: flex; justify-content: space-between; align-items: center;
    padding: 8px 12px; background: var(--surface2);
    border-radius: 6px; font-size: 13px;
    border-left: 3px solid var(--accent2);
  }
  .top-gain-name { color: var(--text); }
  .top-gain-size { color: var(--green); font-weight: 600; font-variant-numeric: tabular-nums; }

  .spark { display: block; }

  .filter-box {
    width: 100%; box-sizing: border-box; padding: 9px 12px; margin-bottom: 12px;
    background: var(--surface2); border: 1px solid var(--border); border-radius: 6px;
    color: var(--text); font-size: 13px; font-family: inherit;
  }
  .filter-box:focus { outline: none; border-color: var(--accent); }
  .filter-box::placeholder { color: var(--muted); }

  .footer { margin-top: 30px; padding-top: 14px; border-top: 1px solid var(--border); color: var(--muted); font-size: 11px; text-align: center; }
  @media (max-width: 700px) {
    .grid { grid-template-columns: 1fr; }
  }
</style>
</head>
<body>
<div class="wrap">

  <div class="header">
    <div class="header-icon">&#129529;</div>
    <div>
      <h1>Windows 11 Cleanup Report $DryRunBadgeHtml</h1>
      <div class="sub">$env:COMPUTERNAME - $OsCaption - $TimeStamp</div>
    </div>
  </div>

  <div class="grid">
    <div class="card">
      <div class="card-label">Free space change (drive C:)</div>
      <div class="card-value accent">$(Format-GB $DiskGainGB) GB</div>
      <div class="card-sub">Free space: $(Format-GB $FreeBeforeGB) GB &rarr; $(Format-GB $FreeAfterGB) GB</div>
      $DeltaBlockHtml
    </div>
    <div class="card">
      <div class="card-label">Recovered (sum of targets)</div>
      <div class="card-value green">$(Format-GB $RecoveredGB) GB</div>
      <div class="card-sub">Sum of per-target gains</div>
    </div>
    <div class="card">
      <div class="card-label">Items removed</div>
      <div class="card-value">$($script:TotalFilesRemoved)</div>
      <div class="card-sub">Files &amp; folders</div>
    </div>
    <div class="card">
      <div class="card-label">Duration</div>
      <div class="card-value">$Duration</div>
      <div class="card-sub">Started $($StartTime.ToString('HH:mm:ss'))</div>
    </div>

    <div class="card wide">
      <div class="card-label">Drive C: usage after cleanup</div>
      <div class="disk-bar-wrap">
        <div class="disk-bar-labels">
          <span>0</span>
          <span>$(Format-Pct $DiskUsedPercent) % used - $(Format-GB $FreeAfterGB) GB free out of $(Format-GB $DiskTotalGB) GB</span>
          <span>$(Format-GB $DiskTotalGB) GB</span>
        </div>
        <div class="disk-bar-track">
          <div class="disk-bar-used" style="width:$(Format-NumInvariant $DiskUsedPercent)%">
            <div class="disk-bar-gain" style="width:$(Format-NumInvariant $DiskGainPercent)%"></div>
          </div>
        </div>
        <div class="card-sub" style="margin-top:6px">The gradient portion represents the space reclaimed by this cleanup ($(Format-Pct $DiskGainPercent) % of the total disk)</div>
      </div>
    </div>
  </div>

$SparklineSectionHtml

  <div class="section-title">Top gains</div>
  <div class="card">
    <ul class="top-gains-list">
$TopGainsListItems
    </ul>
  </div>

  <div class="section-title">System</div>
  <div class="card">
    <table>
      <tr><th>OS</th><th>CPU</th><th>RAM</th><th>Machine</th><th>User</th></tr>
      <tr>
        <td>$(He $OsCaption)</td>
        <td>$(He $CpuName)</td>
        <td class="num">$("{0:N1}" -f $RamGB) GB</td>
        <td>$(He $env:COMPUTERNAME)</td>
        <td>$(He $env:USERNAME)</td>
      </tr>
    </table>
  </div>

  <div class="section-title">Detail per target ($($Results.Count) targets processed)</div>
  <div class="status-legend">
    <span><span class="status-badge status-ok">&#10003;</span> Cleaned</span>
    <span><span class="status-badge status-partial">~</span> Partial</span>
    <span><span class="status-badge status-locked">&#33;</span> Locked/protected</span>
    <span><span class="status-badge status-empty">-</span> Empty</span>
    <span><span class="status-badge status-sim">&#8776;</span> Simulation (-DryRun)</span>
  </div>
  <div class="card">
    <input type="text" id="filterInput" onkeyup="filterTable()" placeholder="Filter by target name..." class="filter-box">
    <table id="resultsTable">
      <thead>
        <tr>
          <th></th>
          <th>Target</th>
          <th style="text-align:right">Before</th>
          <th style="text-align:right">After</th>
          <th style="text-align:right">Gain</th>
          <th style="text-align:right">Items</th>
          <th style="text-align:right">Duration</th>
        </tr>
      </thead>
      <tbody>
$ResultsTableRows
      </tbody>
    </table>
  </div>

  <div class="section-title">Action log ($($Actions.Count))</div>
  <div class="card">
    <ul class="action-list">
$ActionsListItems
    </ul>
  </div>

  <div class="footer">
    Windows-Preflight-Cleaner v$ScriptVersion - Generated on $($EndTime.ToString('yyyy-MM-dd \a\t HH:mm:ss')) -
    JSON: $(Split-Path $JsonFile -Leaf) - History: $(Split-Path $HistoryFile -Leaf)
  </div>

</div>
<script>
function filterTable() {
  var input = document.getElementById("filterInput");
  var filter = input.value.toLowerCase();
  var table = document.getElementById("resultsTable");
  var rows = table.getElementsByTagName("tbody")[0].getElementsByTagName("tr");
  for (var i = 0; i < rows.length; i++) {
    var cell = rows[i].getElementsByTagName("td")[1];
    if (cell) {
      var txt = cell.textContent || cell.innerText;
      rows[i].style.display = txt.toLowerCase().indexOf(filter) > -1 ? "" : "none";
    }
  }
}
</script>
</body>
</html>
"@

try {
    $Html | Out-File -LiteralPath $HtmlFile -Encoding utf8 -Force
    Write-Step "HTML report generated: $HtmlFile" "OK"
} catch {
    Write-Step "HTML report: write failed - $($_.Exception.Message)" "ERROR"
}

# ============================================================================
#  OLD REPORT PURGE (new in v5.1)
#  The history CSV (Windows-Preflight-Cleaner-History.csv) and the baseline
#  (Windows-Preflight-Cleaner-Baseline.json) are never purged: they feed the
#  trend and the inter-run delta.
# ============================================================================
if ($RetainReportsDays -gt 0) {
    try {
        $cutoff = (Get-Date).AddDays(-$RetainReportsDays)
        $oldReports = @(Get-ReportPurgeCandidates -Folder $ReportFolder -Cutoff $cutoff)
        if ($oldReports.Count -gt 0) {
            $purgedCount = 0
            foreach ($f in $oldReports) {
                try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $purgedCount++ } catch {}
            }
            if ($purgedCount -gt 0) {
                Write-Step "Report purge: $purgedCount file(s) older than $RetainReportsDays day(s) removed" "OK"
                $null = $Actions.Add("Automatic purge: $purgedCount old report(s) removed (retention $RetainReportsDays d)")
            }
        }
    } catch {
        Write-Step "Report purge: failed - $($_.Exception.Message)" "WARN"
    }
}

# ============================================================================
#  NOTIFICATION & WRAP-UP
# ============================================================================
Show-Notification -Title "Windows 11 cleanup complete" -Message "Free space change: $(Format-GB $DiskGainGB) GB | Items removed: $($script:TotalFilesRemoved) | Duration: $Duration"

Write-Host ""
if (-not $Silent) {
    $openBrowser = Read-Host "Open the report in the browser? [Y/n]"
    if ($openBrowser -notmatch '^[Nn]') {
        try { Start-Process $HtmlFile } catch {}
    }
}
# In -Silent mode (e.g. scheduled task), the report is not opened automatically.

try { Stop-Transcript | Out-Null } catch {}

if (-not $Silent) {
    Write-Host ""
    Write-Host "====================================================" -ForegroundColor Magenta
    Read-Host "Press ENTER to close"
}

$finalExitCode = 0
if ($LockedTargets.Count -gt 0 -or $script:DismFailed -or $script:SafetyRefused) { $finalExitCode = 1 }
exit $finalExitCode

# SIG # Begin signature block
# MIIFwgYJKoZIhvcNAQcCoIIFszCCBa8CAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCBL7rTb5/OIVI5Z
# N7My4nghESJpzz0vYr6bPMfDs1oiDKCCAygwggMkMIICDKADAgECAhB6X4r8AlBU
# p0MV3JpMuQ6sMA0GCSqGSIb3DQEBCwUAMCoxKDAmBgNVBAMMH05lcGhyZW4gUG93
# ZXJTaGVsbCBDb2RlIFNpZ25pbmcwHhcNMjYwNzA0MDIzMzIwWhcNMzEwNzA0MDI0
# MzIwWjAqMSgwJgYDVQQDDB9OZXBocmVuIFBvd2VyU2hlbGwgQ29kZSBTaWduaW5n
# MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA1JnV5AocUnAMNIG3nYF9
# 5mOQz5NzMYJqc9D6mq3pjRlmuYIgvYEuJL5dvt8eoAiUKd+XHTaY5wl+zt7LUon+
# TmEldVwfrYvROpI+5TDyBRc5BzY4uACsA4JUM4ienjX04BBKT3uH6JwHzBluWqcG
# Xrg16NqzDiae7WNzVrev+BME00mgSvBo3hKp3sHIvFQaAmjGXLyJd+llfnBpmoD9
# JnOxMKO7VFIlhAz5cEUnFu/xDLHgARdBUfXA5odScWKiDvygNZsH1vHo07Oo7pDK
# awR3bT6lcXWRXSUmawgE1mZra+b9qpeNol+5J+86zN83RccBKZBUtQQoyy+cv20x
# VQIDAQABo0YwRDAOBgNVHQ8BAf8EBAMCB4AwEwYDVR0lBAwwCgYIKwYBBQUHAwMw
# HQYDVR0OBBYEFNxVaDYoNv8UXQWnbtEy/DTaQHjYMA0GCSqGSIb3DQEBCwUAA4IB
# AQCE4NqZbeximmbNEORyLxvIYiMQwP59B9R95blQQ/zugPSt4wab61yBbgO1E3mH
# mUdN0fCHhN/u0uB7h7ZBYw1w4hnzoiBac4UYzsXH4/D41gBjutbtDllRy6/zs3dl
# /hbbHAmwKXdjNVLG9cPkpWlkvKR1DJLMugU2uj+S6k+U7DfHo76sbAKqiu3biXtd
# mao6PP99EU7JBYZjsJ+BsnYcZ2KcnZ8TKiRuhSXoxAyPman7Z0BVo1H2O+fxd96b
# 4W8VclmpFh7T2CyRAHolwEy5coFYyueisO0PZg+nKwXr66+m1T1CBLQYwh79/SKO
# wGUJyU5RtTryD+hfLwkTQKVCMYIB8DCCAewCAQEwPjAqMSgwJgYDVQQDDB9OZXBo
# cmVuIFBvd2VyU2hlbGwgQ29kZSBTaWduaW5nAhB6X4r8AlBUp0MV3JpMuQ6sMA0G
# CWCGSAFlAwQCAQUAoIGEMBgGCisGAQQBgjcCAQwxCjAIoAKAAKECgAAwGQYJKoZI
# hvcNAQkDMQwGCisGAQQBgjcCAQQwHAYKKwYBBAGCNwIBCzEOMAwGCisGAQQBgjcC
# ARUwLwYJKoZIhvcNAQkEMSIEILQZxO+OoD8b+H6acbr/s8ExKcd4lAHE9Y0Shdbm
# xLHGMA0GCSqGSIb3DQEBAQUABIIBAKXVcOQZ0YswRaoUR3osqleGFNuG/ZkAunsQ
# OPjceSppG/lcRNDITVgxmxn1By4lQBy+tKfQmfi2gfbzhnVP3+7M6LqZHkcHSkac
# Solz9zp5SgNuguGtaW5GwTdOWkRbA4aN2v9RpDZxytSlJ0L6PFTslpJ/vb1/j/kr
# BXrQBLSf97aeX5AQVa62Ol8651xdobVxVFmB7aGr5Sac0ZJkR6Ddpp6W7sIdnn/9
# u45BtZY9Vfv46+PXgW4ehS0SPrTFlombDbOI8qwnXhDtE/z4aWN9J4XOxJl9/31r
# u2o/XzdYclEcCeKuGG1+sn9Sm31JZk2AiycjTcvRKOy45ebzNw0=
# SIG # End signature block
