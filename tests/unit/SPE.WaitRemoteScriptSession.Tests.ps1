# Unit tests for the Wait-RemoteScriptSession / Wait-RemoteConnection client loops.
# Module-private helpers are swapped for stubs inside the SPE module scope, so no
# running Sitecore container is needed.

$speModule = Get-Module SPE
$fakeSession = [PSCustomObject]@{ SessionId = 'unit-test' }

function Set-SpeModuleFunction {
    param([string]$Name, [scriptblock]$Body)
    & $speModule { param($n, $b) Set-Item "function:script:$n" $b } $Name $Body
}

$originals = @{}
foreach ($name in 'Invoke-RemoteWait', 'Invoke-RemoteScript', 'Test-RemoteConnection', 'Wait-RemoteScriptSession') {
    $originals[$name] = & $speModule { param($n) (Get-Item "function:script:$n").ScriptBlock } $name
}

try {
    # ========================================================================
    Write-Host "`n  [Wait-RemoteScriptSession: cursor advances without callbacks]" -ForegroundColor White
    # ========================================================================
    $global:__waitCalls = New-Object System.Collections.Generic.List[object]
    $global:__finishCalls = 0
    Set-SpeModuleFunction 'Invoke-RemoteWait' {
        param($Session, $JobId, $JobType, $TimeoutSeconds, $MaxRetries, $Cursor)
        $global:__waitCalls.Add([PSCustomObject]@{ Cursor = $Cursor; HasCursor = $PSBoundParameters.ContainsKey('Cursor') })
        $n = $global:__waitCalls.Count
        $rec = [PSCustomObject]@{ stream = 'verbose'; sequence = $n - 1; timeUtc = ''; message = "v$n" }
        [PSCustomObject]@{
            IsDone = ($n -ge 3); Status = $(if ($n -ge 3) { 'Idle' } else { 'Busy' }); Name = $JobId
            ElapsedSeconds = 0; NotSupported = $false; Streams = @($rec); Cursor = "c$n"
            DroppedCount = 0; DroppedRate = 0; DroppedSize = 0; TruncatedCount = 0
        }
    }
    Set-SpeModuleFunction 'Invoke-RemoteScript' { $global:__finishCalls++; 'DONE' }

    $out = Wait-RemoteScriptSession -Session $fakeSession -Id 'job-1'
    Assert-Equal $out 'DONE' "Job output is returned"
    Assert-Equal $global:__waitCalls.Count 3 "One wait request per server reply"
    Assert-Equal $global:__waitCalls[1].Cursor 'c1' "Second wait resumes from the first reply's cursor"
    Assert-Equal $global:__waitCalls[2].Cursor 'c2' "Third wait resumes from the second reply's cursor"

    # ========================================================================
    Write-Host "`n  [Wait-RemoteScriptSession: malformed response stops the wait]" -ForegroundColor White
    # ========================================================================
    $global:__finishCalls = 0
    Set-SpeModuleFunction 'Invoke-RemoteWait' {
        [PSCustomObject]@{ IsDone = $false; Status = 'MalformedResponse'; Name = 'job-2'; ElapsedSeconds = 0; NotSupported = $false }
    }
    $warnings = $null
    $out = Wait-RemoteScriptSession -Session $fakeSession -Id 'job-2' -WarningAction SilentlyContinue -WarningVariable warnings
    Assert-Null $out "No output for a malformed response"
    Assert-Equal $global:__finishCalls 0 "Results are not received (a still-running job is not removed)"
    Assert-True (@($warnings).Count -eq 1 -and [string]$warnings[0] -like '*MalformedResponse*') "A warning names the malformed response"

    # ========================================================================
    Write-Host "`n  [Wait-RemoteConnection: wait timeout stays within 1..60]" -ForegroundColor White
    # ========================================================================
    $global:__waitTimeouts = New-Object System.Collections.Generic.List[int]
    Set-SpeModuleFunction 'Test-RemoteConnection' { $true }
    Set-SpeModuleFunction 'Invoke-RemoteScript' { 'warmup-job' }
    Set-SpeModuleFunction 'Wait-RemoteScriptSession' {
        param($Session, $Id, $WaitTimeoutSeconds)
        $global:__waitTimeouts.Add($WaitTimeoutSeconds)
        'warmup-ok'
    }
    Wait-RemoteConnection -Session $fakeSession -TimeoutSeconds 120 | Out-Null
    Assert-Equal $global:__waitTimeouts.Count 1 "Warmup waited once"
    Assert-True ($global:__waitTimeouts[0] -ge 1 -and $global:__waitTimeouts[0] -le 60) "WaitTimeoutSeconds is within 1..60 (got $($global:__waitTimeouts[0]))"

    # ========================================================================
    Write-Host "`n  [Wait-RemoteSitecoreJob: unknown id is an error, known id still completes]" -ForegroundColor White
    # ========================================================================
    $global:__waitCalls = New-Object System.Collections.Generic.List[object]
    Set-SpeModuleFunction 'Invoke-RemoteWait' {
        param($Session, $JobId, $JobType, $TimeoutSeconds, $MaxRetries)
        $global:__waitCalls.Add($JobId)
        $status = $(if ($JobId -eq 'missing') { 'NotFound' } else { 'Finished' })
        [PSCustomObject]@{ IsDone = $true; Status = $status; Name = $JobId; ElapsedSeconds = 0; NotSupported = $false }
    }
    $errs = $null
    Wait-RemoteSitecoreJob -Session $fakeSession -Ids 'missing', 'real' -ErrorAction SilentlyContinue -ErrorVariable errs
    Assert-Equal @($errs).Count 1 "One error for the unknown id"
    Assert-Equal $errs[0].FullyQualifiedErrorId 'JobNotFound,Wait-RemoteSitecoreJob' "Error id is JobNotFound"
    Assert-Equal ([string]$errs[0].CategoryInfo.Category) 'ObjectNotFound' "Error category is ObjectNotFound"
    Assert-Equal ([string]$errs[0].TargetObject) 'missing' "Error targets the unknown id"
    Assert-Equal ($global:__waitCalls -join ',') 'missing,real' "Each id is waited on once"

    # ========================================================================
    Write-Host "`n  [Wait-RemoteSitecoreJob: malformed response stops the wait]" -ForegroundColor White
    # ========================================================================
    $global:__waitCalls = New-Object System.Collections.Generic.List[object]
    Set-SpeModuleFunction 'Invoke-RemoteWait' {
        param($Session, $JobId)
        $global:__waitCalls.Add($JobId)
        [PSCustomObject]@{ IsDone = $false; Status = 'MalformedResponse'; Name = $JobId; ElapsedSeconds = 0; NotSupported = $false }
    }
    $warnings = $null
    Wait-RemoteSitecoreJob -Session $fakeSession -Ids 'job-3' -WarningAction SilentlyContinue -WarningVariable warnings
    Assert-Equal $global:__waitCalls.Count 1 "The wait stops after one malformed reply"
    Assert-True (@($warnings).Count -eq 1 -and [string]$warnings[0] -like '*MalformedResponse*') "A warning names the malformed response"
}
finally {
    foreach ($name in $originals.Keys) { Set-SpeModuleFunction $name $originals[$name] }
    Remove-Variable -Scope Global -Name __waitCalls, __finishCalls, __waitTimeouts -ErrorAction SilentlyContinue
}
