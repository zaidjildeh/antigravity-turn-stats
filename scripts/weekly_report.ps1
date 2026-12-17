param(
    [int]$Weeks = 8,
    [string]$SetResetWeekday = '',
    [string]$SetResetTime = '',
    [string]$ShowIntermediate = ''
)

$ErrorActionPreference = 'Stop'
$inv = [System.Globalization.CultureInfo]::InvariantCulture

if ($Weeks -lt 1) { $Weeks = 1 }
if ($Weeks -gt 9) { $Weeks = 9 }

function Format-Tokens {
    param([int64]$Count)
    if ($Count -lt 0) { $Count = 0 }
    if ($Count -lt 1000) { return "$Count t" }
    elseif ($Count -lt 1000000) { return "$(($Count / 1000.0).ToString('0.#', $inv)) k t" }
    else { return "$(($Count / 1000000.0).ToString('0.#', $inv)) M t" }
}

function Get-DataDir {
    if (-not [string]::IsNullOrWhiteSpace($env:PLUGIN_DATA)) {
        return $env:PLUGIN_DATA
    }
    return (Join-Path $env:USERPROFILE '.gemini\turn-stats-data')
}

$dataDir = Get-DataDir
$configPath = Join-Path $dataDir 'config.json'
$isUpdatingConfig = (-not [string]::IsNullOrWhiteSpace($SetResetWeekday)) -or (-not [string]::IsNullOrWhiteSpace($SetResetTime)) -or (-not [string]::IsNullOrWhiteSpace($ShowIntermediate))

# Load or initialize config
$cfg = [pscustomobject]@{ resetWeekday = 'Monday'; resetTime = '00:00'; showIntermediate = $true }
if (Test-Path -LiteralPath $configPath) {
    try {
        $loaded = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($loaded.resetWeekday) { $cfg.resetWeekday = [string]$loaded.resetWeekday }
        if ($loaded.resetTime) { $cfg.resetTime = [string]$loaded.resetTime }
        if ($null -ne $loaded.showIntermediate) { $cfg.showIntermediate = [bool]$loaded.showIntermediate }
    } catch {}
}

$toggleOnly = $false
if (-not [string]::IsNullOrWhiteSpace($ShowIntermediate)) {
    $norm = $ShowIntermediate.Trim().ToLowerInvariant()
    if ($norm -in @('on', 'true', '1', 'yes')) {
        $cfg.showIntermediate = $true
    }
    elseif ($norm -in @('off', 'false', '0', 'no')) {
        $cfg.showIntermediate = $false
    }
    else {
        Write-Error "Invalid ShowIntermediate value '$ShowIntermediate'. Use 'on' or 'off'."
        exit 1
    }
    if ([string]::IsNullOrWhiteSpace($SetResetWeekday) -and [string]::IsNullOrWhiteSpace($SetResetTime)) {
        $toggleOnly = $true
    }
}

if (-not [string]::IsNullOrWhiteSpace($SetResetWeekday)) {
    $validDays = @('Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday')
    $matched = $validDays | Where-Object { $_ -ieq $SetResetWeekday } | Select-Object -First 1
    if (-not $matched) {
        Write-Error "Invalid weekday '$SetResetWeekday'. Use Sunday..Saturday."
        exit 1
    }
    $cfg.resetWeekday = $matched
}

if (-not [string]::IsNullOrWhiteSpace($SetResetTime)) {
    if ($SetResetTime -notmatch '^\d{1,2}:\d{2}$') {
        Write-Error "Invalid time '$SetResetTime'. Use 24-hour HH:mm (e.g. 09:00 or 14:30)."
        exit 1
    }
    $parts = $SetResetTime.Split(':')
    $h = [int]$parts[0]; $m = [int]$parts[1]
    if ($h -lt 0 -or $h -gt 23 -or $m -lt 0 -or $m -gt 59) {
        Write-Error "Invalid time '$SetResetTime'."
        exit 1
    }
    $cfg.resetTime = "{0:D2}:{1:D2}" -f $h, $m
}

try {
    if (-not (Test-Path -LiteralPath $dataDir)) {
        New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    }
    if ($isUpdatingConfig -or -not (Test-Path -LiteralPath $configPath)) {
        [System.IO.File]::WriteAllText($configPath, ($cfg | ConvertTo-Json -Compress) + "`n", [System.Text.Encoding]::UTF8)
    }
}
catch {
    if ($isUpdatingConfig) {
        Write-Error "Could not save config to $configPath : $_"
        exit 1
    }
}

if ($toggleOnly) {
    $stateLabel = if ($cfg.showIntermediate) { 'enabled (showing △ per-step deltas and Σ final totals)' } else { 'disabled (showing only Σ final totals)' }
    Write-Output "Intermediate turn stats: $stateLabel"
    Write-Output "Config saved: $configPath"
    exit 0
}

# Compute current quota week start in local time
$targetDow = [int][System.DayOfWeek]::Parse([System.DayOfWeek], $cfg.resetWeekday, $true)
$timeParts = $cfg.resetTime.Split(':')
$resetHour = [int]$timeParts[0]
$resetMin = [int]$timeParts[1]

$nowLocal = [DateTime]::Now
$todayReset = New-Object DateTime($nowLocal.Year, $nowLocal.Month, $nowLocal.Day, $resetHour, $resetMin, 0, [DateTimeKind]::Local)
$daysBack = (([int]$nowLocal.DayOfWeek - $targetDow) + 7) % 7
$currentWeekStart = $todayReset.AddDays(-$daysBack)
if ($currentWeekStart -gt $nowLocal) {
    $currentWeekStart = $currentWeekStart.AddDays(-7)
}

$oldestWeekStart = $currentWeekStart.AddDays(-7 * ($Weeks - 1))

# Deduplicated map: key = "$cid|$step" -> @{ ts = DateTime; r = int64; w = int64 }
$dedup = @{}

# 1. Load local history.jsonl
$historyPath = Join-Path $dataDir 'history.jsonl'
if (Test-Path -LiteralPath $historyPath) {
    foreach ($line in [System.IO.File]::ReadAllLines($historyPath, [System.Text.Encoding]::UTF8)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try {
            $obj = $line | ConvertFrom-Json
            if (-not $obj.ts) { continue }
            $dtLocal = [DateTimeOffset]::Parse([string]$obj.ts, $inv).ToLocalTime().DateTime
            if ($dtLocal -lt $oldestWeekStart) { continue }
            $key = "$($obj.cid)|$($obj.step)"
            $dedup[$key] = @{ ts = $dtLocal; r = [int64]$obj.r; w = [int64]$obj.w }
        } catch {}
    }
}

# 2. Backfill / merge from transcripts on disk
$geminiRoot = Join-Path $env:USERPROFILE '.gemini'
foreach ($product in @('antigravity', 'antigravity-cli', 'antigravity-ide')) {
    $brainDir = Join-Path $geminiRoot "$product\brain"
    if (-not (Test-Path -LiteralPath $brainDir)) { continue }
    $convDirs = Get-ChildItem -LiteralPath $brainDir -Directory -ErrorAction SilentlyContinue
    foreach ($convDir in $convDirs) {
        $tPath = Join-Path $convDir.FullName '.system_generated\logs\transcript.jsonl'
        if (-not (Test-Path -LiteralPath $tPath)) { continue }
        $cid = $convDir.Name
        try {
            foreach ($line in [System.IO.File]::ReadAllLines($tPath, [System.Text.Encoding]::UTF8)) {
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                if ($line.IndexOf('"PLANNER_RESPONSE"') -lt 0) { continue }
                try {
                    $obj = $line | ConvertFrom-Json
                    if ($obj.type -ne 'PLANNER_RESPONSE' -or -not $obj.created_at) { continue }
                    $dtLocal = [DateTimeOffset]::Parse([string]$obj.created_at, $inv).ToLocalTime().DateTime
                    if ($dtLocal -lt $oldestWeekStart) { continue }
                    [int64]$r = 0; [int64]$w = 0
                    if ($null -ne $obj.input_tokens) { $r += [int64]$obj.input_tokens }
                    if ($null -ne $obj.cache_read_tokens) { $r += [int64]$obj.cache_read_tokens }
                    if ($null -ne $obj.output_tokens) { $w += [int64]$obj.output_tokens }
                    $key = "$cid|$($obj.step_index)"
                    $dedup[$key] = @{ ts = $dtLocal; r = $r; w = $w }
                } catch {}
            }
        } catch {}
    }
}

# Build weekly buckets (oldest -> newest)
$buckets = @()
for ($i = $Weeks - 1; $i -ge 0; $i--) {
    $wStart = $currentWeekStart.AddDays(-7 * $i)
    $wEnd = $wStart.AddDays(7)
    $buckets += [pscustomobject]@{
        Start = $wStart
        End   = $wEnd
        Label = $wStart.ToString('MMM dd', $inv)
        Range = "$($wStart.ToString('MMM dd', $inv)) - $($wEnd.AddMinutes(-1).ToString('MMM dd', $inv))"
        Read  = [int64]0
        Write = [int64]0
    }
}

foreach ($ev in $dedup.Values) {
    $offsetDays = ($ev.ts - $oldestWeekStart).TotalDays
    if ($offsetDays -lt 0) { continue }
    $idx = [int][Math]::Floor($offsetDays / 7.0)
    if ($idx -ge 0 -and $idx -lt $buckets.Count) {
        $buckets[$idx].Read += $ev.r
        $buckets[$idx].Write += $ev.w
    }
}

# Trim leading empty weeks while always keeping at least the current week
$firstNonZero = -1
for ($i = 0; $i -lt $buckets.Count; $i++) {
    if ($buckets[$i].Read -gt 0 -or $buckets[$i].Write -gt 0) {
        $firstNonZero = $i
        break
    }
}
if ($firstNonZero -lt 0) {
    $activeBuckets = @($buckets[$buckets.Count - 1])
}
else {
    $activeBuckets = @($buckets[$firstNonZero..($buckets.Count - 1)])
}

# Determine chart Y-axis scale (k or M tokens)
[int64]$maxVal = 0
foreach ($b in $activeBuckets) {
    if ($b.Read -gt $maxVal) { $maxVal = $b.Read }
    if ($b.Write -gt $maxVal) { $maxVal = $b.Write }
}
if ($maxVal -ge 1000000) {
    $divisor = 1000000.0
    $unitLabel = 'M tokens'
}
else {
    $divisor = 1000.0
    $unitLabel = 'k tokens'
}

$xLabels = ($activeBuckets | ForEach-Object { "`"$($_.Label)`"" }) -join ', '
$readSeries = ($activeBuckets | ForEach-Object { [Math]::Round($_.Read / $divisor, 2).ToString('0.##', $inv) }) -join ', '
$writeSeries = ($activeBuckets | ForEach-Object { [Math]::Round($_.Write / $divisor, 2).ToString('0.##', $inv) }) -join ', '

Write-Output "### Weekly Token Usage (Reset: $($cfg.resetWeekday) $($cfg.resetTime) local time)"
Write-Output ""
Write-Output '```mermaid'
Write-Output 'xychart-beta'
Write-Output "    title `"Weekly Token Usage ($unitLabel) — Read (bars) vs Write (line)`""
Write-Output "    x-axis [$xLabels]"
Write-Output "    y-axis `"$unitLabel`""
Write-Output "    bar [$readSeries]"
Write-Output "    line [$writeSeries]"
Write-Output '```'
Write-Output ""
Write-Output "| Quota Week | Read | Write | Total | WoW Change |"
Write-Output "| :--- | ---: | ---: | ---: | ---: |"

[int64]$prevTotal = -1
[int64]$grandRead = 0
[int64]$grandWrite = 0

foreach ($b in $activeBuckets) {
    $tot = $b.Read + $b.Write
    $grandRead += $b.Read
    $grandWrite += $b.Write
    if ($prevTotal -le 0) {
        $wow = '—'
    }
    else {
        $pct = (($tot - $prevTotal) / [double]$prevTotal) * 100.0
        $sign = if ($pct -ge 0) { '+' } else { '' }
        $wow = "$sign$($pct.ToString('0.0', $inv))%"
    }
    $prevTotal = $tot
    Write-Output "| $($b.Range) | $(Format-Tokens $b.Read) | $(Format-Tokens $b.Write) | $(Format-Tokens $tot) | $wow |"
}

$grandTotal = $grandRead + $grandWrite
Write-Output "| **Total ($($activeBuckets.Count) wk)** | **$(Format-Tokens $grandRead)** | **$(Format-Tokens $grandWrite)** | **$(Format-Tokens $grandTotal)** | |"
Write-Output ""
Write-Output "_Deduplicated events: $($dedup.Count) · Config: ``$configPath``_"
