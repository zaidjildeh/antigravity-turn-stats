$ErrorActionPreference = 'Stop'

function Format-Duration {
    param([double]$Seconds)
    if ($Seconds -lt 0) { $Seconds = 0 }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($Seconds -lt 59.5) {
        return "$([int][Math]::Round($Seconds)) s"
    }
    elseif ($Seconds -lt 3600) {
        return "$([int][Math]::Round($Seconds / 60.0)) min"
    }
    else {
        $hours = ($Seconds / 3600.0).ToString('0.#', $inv)
        return "$hours h"
    }
}

function Format-Tokens {
    param([int64]$Count)
    if ($Count -lt 0) { $Count = 0 }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($Count -lt 1000) {
        return "$Count t"
    }
    elseif ($Count -lt 1000000) {
        $val = ($Count / 1000.0).ToString('0.#', $inv)
        return "$val k t"
    }
    else {
        $val = ($Count / 1000000.0).ToString('0.#', $inv)
        return "$val M t"
    }
}

function Escape-JsonString {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    return $Text.Replace('\', '\\').Replace('"', '\"')
}

function ConvertTo-TitleToken {
    param([string]$Token)
    if ([string]::IsNullOrEmpty($Token)) { return '' }
    if ($Token -eq 'gpt') { return 'GPT' }
    if ($Token.Length -eq 1) { return $Token.ToUpperInvariant() }
    return $Token.Substring(0, 1).ToUpperInvariant() + $Token.Substring(1)
}

function Format-ModelTokens {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return '' }
    $tmp = [regex]::Replace($Raw, '(?<=\d)-(?=\d)', '.')
    $parts = $tmp.Split('-') | Where-Object { -not [string]::IsNullOrEmpty($_) } | ForEach-Object { ConvertTo-TitleToken $_ }
    return ($parts -join ' ')
}

function Format-ModelShort {
    param([string]$Model)
    if ([string]::IsNullOrWhiteSpace($Model)) { return '' }
    $s = $Model.Trim().ToLowerInvariant()

    # 1. Extract trailing thinking level
    $think = ''
    if ($s -match '-(xhigh|extra|max)$') {
        $think = 'XH'
        $s = $s.Substring(0, $s.Length - $Matches[0].Length)
    }
    elseif ($s -match '-high$') {
        $think = 'H'
        $s = $s.Substring(0, $s.Length - $Matches[0].Length)
    }
    elseif ($s -match '-(medium|med)$') {
        $think = 'M'
        $s = $s.Substring(0, $s.Length - $Matches[0].Length)
    }
    elseif ($s -match '-low$') {
        $think = 'L'
        $s = $s.Substring(0, $s.Length - $Matches[0].Length)
    }
    elseif ($s -match '-(minimal|min)$') {
        $think = 'Min'
        $s = $s.Substring(0, $s.Length - $Matches[0].Length)
    }
    elseif ($s -match '-(none|off)$') {
        $think = ''
        $s = $s.Substring(0, $s.Length - $Matches[0].Length)
    }

    # 2. Strip non-essential modifier segments
    $s = [regex]::Replace($s, '-(?:tiered|preview|latest|exp)(?=-|$)', '')

    # 3. Normalize base model name
    $base = ''
    if ($s -match '^gemini-(?:pro-)?orchestrator-(.+)$') {
        $base = 'Orch ' + (Format-ModelTokens $Matches[1])
    }
    elseif ($s -match '^gemini-(?:\d+(?:[.-]\d+)?-)?(neon|carbon|hydrogen|helium|argon|pro|flash|flash-lite)$') {
        $fam = $Matches[1]
        if ($fam -eq 'flash-lite') {
            $base = 'Flash Lite'
        }
        else {
            $base = ConvertTo-TitleToken $fam
        }
    }
    elseif ($s -match '^claude-(opus|sonnet|haiku)(?:-(.+))?$') {
        $fam = ConvertTo-TitleToken $Matches[1]
        $ver = $Matches[2]
        if (-not [string]::IsNullOrWhiteSpace($ver)) {
            $base = "$fam $(Format-ModelTokens $ver)"
        }
        else {
            $base = $fam
        }
    }
    else {
        $stripped = [regex]::Replace($s, '^(?:gemini-\d+(?:[.-]\d+)?-|gemini-|claude-)', '')
        $base = Format-ModelTokens $stripped
    }

    if ([string]::IsNullOrWhiteSpace($base)) { return '' }
    if ($think) { return "$base $think" }
    return $base
}

function Get-DataDir {
    if (-not [string]::IsNullOrWhiteSpace($env:PLUGIN_DATA)) {
        return $env:PLUGIN_DATA
    }
    return (Join-Path $env:USERPROFILE '.gemini\turn-stats-data')
}

function Append-HistoryEntry {
    param(
        [string]$ConversationId,
        [int]$StepIndex,
        [string]$Timestamp,
        [int64]$ReadTokens,
        [int64]$WriteTokens
    )
    try {
        $dataDir = Get-DataDir
        if (-not (Test-Path -LiteralPath $dataDir)) {
            New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
        }
        $configPath = Join-Path $dataDir 'config.json'
        if (-not (Test-Path -LiteralPath $configPath)) {
            [System.IO.File]::WriteAllText($configPath, "{`"resetWeekday`":`"Monday`",`"resetTime`":`"00:00`",`"showIntermediate`":true}`n", [System.Text.Encoding]::UTF8)
        }
        $historyPath = Join-Path $dataDir 'history.jsonl'
        $safeCid = if ($ConversationId) { $ConversationId.Replace('\', '\\').Replace('"', '\"') } else { 'unknown' }
        $safeTs = if ($Timestamp) { $Timestamp.Replace('"', '\"') } else { [DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ') }
        $rec = "{`"cid`":`"$safeCid`",`"step`":$StepIndex,`"ts`":`"$safeTs`",`"r`":$ReadTokens,`"w`":$WriteTokens}`n"
        [System.IO.File]::AppendAllText($historyPath, $rec, [System.Text.Encoding]::UTF8)
    }
    catch {
        # Never fail the hook if history logging cannot write
    }
}

try {
    $rawInput = [Console]::In.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($rawInput)) {
        Write-Output '{}'
        exit 0
    }

    $payload = $rawInput | ConvertFrom-Json
    $transcriptPath = $payload.transcriptPath
    if ([string]::IsNullOrWhiteSpace($transcriptPath) -or -not (Test-Path -LiteralPath $transcriptPath)) {
        Write-Output '{}'
        exit 0
    }

    $lines = [System.IO.File]::ReadAllLines($transcriptPath, [System.Text.Encoding]::UTF8)
    $entries = New-Object System.Collections.Generic.List[object]
    $lastUserIdx = -1

    for ($i = 0; $i -lt $lines.Length; $i++) {
        $line = $lines[$i]
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try {
            $obj = $line | ConvertFrom-Json
            $entries.Add($obj)
            if ($obj.type -eq 'USER_INPUT') {
                $lastUserIdx = $entries.Count - 1
            }
        }
        catch {
            continue
        }
    }

    if ($lastUserIdx -lt 0) {
        Write-Output '{}'
        exit 0
    }

    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $nowUtc = [DateTimeOffset]::UtcNow

    [int64]$cumRead = 0
    [int64]$cumWrite = 0
    $latestPlanner = $null
    $turnModels = New-Object System.Collections.Generic.List[string]

    for ($i = $lastUserIdx + 1; $i -lt $entries.Count; $i++) {
        $entry = $entries[$i]
        if ($entry.type -eq 'PLANNER_RESPONSE') {
            $latestPlanner = $entry
            if ($null -ne $entry.input_tokens) { $cumRead += [int64]$entry.input_tokens }
            if ($null -ne $entry.cache_read_tokens) { $cumRead += [int64]$entry.cache_read_tokens }
            if ($null -ne $entry.output_tokens) { $cumWrite += [int64]$entry.output_tokens }
            $mShort = Format-ModelShort -Model ([string]$entry.model)
            if ($mShort -and -not $turnModels.Contains($mShort)) {
                $turnModels.Add($mShort)
            }
        }
    }

    if ($null -eq $latestPlanner) {
        Write-Output '{}'
        exit 0
    }

    [int64]$stepRead = 0
    [int64]$stepWrite = 0
    if ($null -ne $latestPlanner.input_tokens) { $stepRead += [int64]$latestPlanner.input_tokens }
    if ($null -ne $latestPlanner.cache_read_tokens) { $stepRead += [int64]$latestPlanner.cache_read_tokens }
    if ($null -ne $latestPlanner.output_tokens) { $stepWrite += [int64]$latestPlanner.output_tokens }

    # Persist this step's delta to local history for weekly usage reports
    $cid = if ($payload.conversationId) { [string]$payload.conversationId } else { 'unknown' }
    $stepIdx = if ($null -ne $latestPlanner.step_index) { [int]$latestPlanner.step_index } else { -1 }
    Append-HistoryEntry -ConversationId $cid -StepIndex $stepIdx -Timestamp ([string]$latestPlanner.created_at) -ReadTokens $stepRead -WriteTokens $stepWrite

    # Intermediate step if the latest planner response emitted tool calls; final answer otherwise
    $hasToolCalls = ($null -ne $latestPlanner.tool_calls) -and (@($latestPlanner.tool_calls).Count -gt 0)

    # Check showIntermediate setting (defaults to true)
    $showIntermediate = $true
    try {
        $cfgFile = Join-Path (Get-DataDir) 'config.json'
        if (Test-Path -LiteralPath $cfgFile) {
            $cfgObj = Get-Content -LiteralPath $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $cfgObj.showIntermediate) {
                $showIntermediate = [bool]$cfgObj.showIntermediate
            }
        }
    } catch {}

    if ($hasToolCalls) {
        if (-not $showIntermediate) {
            Write-Output '{}'
            exit 0
        }
        $stepStart = [DateTimeOffset]::Parse($latestPlanner.created_at, $inv)
        $elapsedSeconds = ($nowUtc - $stepStart).TotalSeconds
        $timeStr = Format-Duration -Seconds $elapsedSeconds
        $readStr = Format-Tokens -Count $stepRead
        $writeStr = Format-Tokens -Count $stepWrite
        $stepModel = Format-ModelShort -Model ([string]$latestPlanner.model)
        $modelPart = if ($stepModel) { "\ud83e\udd16 $(Escape-JsonString $stepModel), " } else { '' }
        $body = "\u25b3 (${modelPart}\u23f1 $timeStr, \ud83d\udcd6 $readStr, \u270d\ufe0f $writeStr)"
    }
    else {
        $userStart = [DateTimeOffset]::Parse($entries[$lastUserIdx].created_at, $inv)
        $elapsedSeconds = ($nowUtc - $userStart).TotalSeconds
        $timeStr = Format-Duration -Seconds $elapsedSeconds
        $readStr = Format-Tokens -Count $cumRead
        $writeStr = Format-Tokens -Count $cumWrite
        $turnModelStr = ($turnModels | ForEach-Object { Escape-JsonString $_ }) -join ' \u2192 '
        $modelPart = if ($turnModelStr) { "\ud83e\udd16 $turnModelStr, " } else { '' }
        $body = "\u03a3 (${modelPart}\u23f1 $timeStr, \ud83d\udcd6 $readStr, \u270d\ufe0f $writeStr)"
    }

    # Pure ASCII JSON output with unicode escapes (immune to Windows codepage issues)
    $summary = "<div align=\`"right\`">\n\n[_${body}_](customization://turn-stats)\n\n</div>"
    Write-Output "{`"injectSteps`":[{`"systemMessage`":{`"systemMessage`":`"`",`"metadata`":{`"user_markdown`":`"$summary`"}}}],`"terminationBehavior`":`"`"}"
}
catch {
    Write-Output '{}'
    exit 0
}
