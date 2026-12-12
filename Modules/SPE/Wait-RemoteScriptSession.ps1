# Routes one stream record from the long-poll wait endpoint to whichever -On*
# callback the caller supplied. No-op when the matching callback is $null.
function Send-WaitStreamRecord {
    param(
        $Record,
        [scriptblock]$OnVerbose,
        [scriptblock]$OnInformation,
        [scriptblock]$OnProgress,
        [scriptblock]$OnWarning,
        [scriptblock]$OnError
    )
    switch ([string]$Record.stream) {
        'verbose'     { if ($OnVerbose)     { & $OnVerbose     ([PSCustomObject]@{ Stream = 'verbose';     Sequence = $Record.sequence; TimeUtc = $Record.timeUtc; Message = $Record.message }) } }
        'information' { if ($OnInformation) { & $OnInformation ([PSCustomObject]@{ Stream = 'information'; Sequence = $Record.sequence; TimeUtc = $Record.timeUtc; Message = $Record.message }) } }
        'warning'     { if ($OnWarning)     { & $OnWarning     ([PSCustomObject]@{ Stream = 'warning';     Sequence = $Record.sequence; TimeUtc = $Record.timeUtc; Message = $Record.message }) } }
        'progress'    { if ($OnProgress)    { & $OnProgress    ([PSCustomObject]@{
                            Stream            = 'progress'
                            Sequence          = $Record.sequence
                            TimeUtc           = $Record.timeUtc
                            Activity          = $Record.activity
                            StatusDescription = $Record.statusDescription
                            PercentComplete   = $Record.percentComplete
                            CurrentOperation  = $Record.currentOperation
                            SecondsRemaining  = $Record.secondsRemaining
                            ParentActivityId  = $Record.parentActivityId
                            RecordType        = $Record.recordType
                        }) } }
        'error'       { if ($OnError)       { & $OnError       ([PSCustomObject]@{
                            Stream                = 'error'
                            Sequence              = $Record.sequence
                            TimeUtc               = $Record.timeUtc
                            Message               = $Record.message
                            FullyQualifiedErrorId = $Record.fullyQualifiedErrorId
                            CategoryInfo          = $Record.categoryInfo
                            PositionMessage       = $Record.positionMessage
                            ScriptStackTrace      = $Record.scriptStackTrace
                        }) } }
    }
}

# Runs one long-poll iteration against /-/script/wait/. Returns a result object
# the caller dispatches on:
#   Action='Fallback' -> server lacks the wait endpoint, switch to legacy.
#   Action='Stop'     -> unrecoverable, exit the loop.
#   Action='Retry'    -> transport blip, sleep already done, loop again.
#   Action='Result'   -> server replied; check IsDone for completion.
# Cursor and LastDropped are echoed back (possibly updated) so the caller can
# advance its stream-buffer state without [ref] params.
function Invoke-WaitLongPollIteration {
    param(
        [pscustomobject]$Session,
        [string]$Id,
        [int]$MaxRetries,
        [int]$WaitTimeoutSeconds,
        [int]$Delay,
        [bool]$WantsStreams,
        [string]$Cursor,
        [long]$LastDropped,
        [scriptblock]$OnVerbose,
        [scriptblock]$OnInformation,
        [scriptblock]$OnProgress,
        [scriptblock]$OnWarning,
        [scriptblock]$OnError
    )

    $waitArgs = @{
        Session        = $Session
        JobId          = $Id
        JobType        = 'scriptsession'
        TimeoutSeconds = $WaitTimeoutSeconds
        MaxRetries     = $MaxRetries
    }
    # Always resume from the last cursor: without one the server replays the buffer
    # from offset 0 and answers immediately, so the loop would spin.
    $waitArgs['Cursor'] = [string]$Cursor
    $wait = Invoke-RemoteWait @waitArgs

    if ($wait.NotSupported) {
        Write-Verbose "Server does not support /-/script/wait/ for job $($Id). Falling back to legacy polling."
        return [PSCustomObject]@{ Action = 'Fallback'; Cursor = $Cursor; LastDropped = $LastDropped }
    }
    # A non-JSON body (proxy or WAF page) says nothing about the job; receiving would remove a running one.
    if ($wait.Status -like 'HttpError_*' -or $wait.Status -eq 'MalformedResponse') {
        Write-Warning "Stopped polling job $($Id). Long-poll returned $($wait.Status)."
        return [PSCustomObject]@{ Action = 'Stop'; Cursor = $Cursor; LastDropped = $LastDropped }
    }
    if ($wait.Status -eq 'TransportError') {
        # Jittered sleep: when many concurrent -AsJob waiters hit the same CM blip,
        # flat $Delay locks them into lockstep reconnects. Effective spread is
        # [0.1s, 2*$Delay] (full-jitter with Attempt=1 and BaseSeconds=$Delay
        # caps at BaseSeconds * 2^1). Per-call retries are not tracked here, so
        # there is no escalation across iterations - each TransportError uses
        # the same 2x ceiling.
        $cap = [double]([Math]::Max($Delay, 1) * 2)
        $delaySeconds = Get-SpeBackoffDelay -Attempt 1 -BaseSeconds ([double]$Delay) -CapSeconds $cap -ServerHintSeconds 0
        Start-Sleep -Seconds $delaySeconds
        return [PSCustomObject]@{ Action = 'Retry'; Cursor = $Cursor; LastDropped = $LastDropped }
    }

    Write-Verbose "Polling job $($Id). Status : $($wait.Status). Elapsed : $($wait.ElapsedSeconds)s."

    $newCursor = $Cursor
    if ($wait.Cursor) { $newCursor = $wait.Cursor }
    $newDropped = $LastDropped
    if ($WantsStreams) {
        if ($wait.DroppedCount -gt $LastDropped) {
            $delta     = $wait.DroppedCount - $LastDropped
            # droppedRate / droppedSize are running totals from the server. Older
            # servers omit them and we fall back to the unsplit message.
            if ($wait.DroppedRate -gt 0 -or $wait.DroppedSize -gt 0) {
                Write-Warning "Stream buffer for job $($Id) dropped $delta record(s) ($($wait.DroppedRate) over rate cap, $($wait.DroppedSize) over size cap)."
            } else {
                Write-Warning "Stream buffer for job $($Id) dropped $delta record(s) due to rate or size cap."
            }
            $newDropped = $wait.DroppedCount
        }
        foreach ($record in $wait.Streams) {
            Send-WaitStreamRecord -Record $record `
                -OnVerbose $OnVerbose -OnInformation $OnInformation `
                -OnProgress $OnProgress -OnWarning $OnWarning -OnError $OnError
        }
    }

    return [PSCustomObject]@{
        Action      = 'Result'
        IsDone      = [bool]$wait.IsDone
        Status      = [string]$wait.Status
        Cursor      = $newCursor
        LastDropped = $newDropped
    }
}

# Runs one iteration of the legacy fallback path (Invoke-RemoteScript loop).
# Returns Action='Stop' for unrecoverable failures, Action='Result' otherwise.
function Invoke-WaitLegacyPollIteration {
    param(
        [pscustomobject]$Session,
        [string]$Id,
        [int]$MaxRetries
    )

    $doneScript = {
        $backgroundScriptSession = Get-ScriptSession -Id $using:Id -ErrorAction SilentlyContinue
        $isDone = $null -eq $backgroundScriptSession -or $backgroundScriptSession.State -ne "Busy"
        $status = "$($backgroundScriptSession.State)"
        if([string]::IsNullOrEmpty($status)) { $status = "Unknown" }
        [PSCustomObject]@{
            "Name"   = $using:Id
            "IsDone" = $isDone
            "Status" = $status
        }
    }

    $response = Invoke-RemoteScript -Session $Session -ScriptBlock $doneScript -Verbose -MaxRetries $MaxRetries
    if ($null -eq $response) {
        Write-Warning "Stopped polling job $($Id). Poll call returned no result (rate-limited or auth failure after $MaxRetries retries)."
        return [PSCustomObject]@{ Action = 'Stop' }
    }
    if ($response -eq "login failed") {
        Write-Verbose "Stopped polling job. Login with the specified account failed."
        return [PSCustomObject]@{ Action = 'Stop' }
    }
    Write-Verbose "Polling job $($response.Name). Status : $([string]$response.Status)."
    return [PSCustomObject]@{ Action = 'Result'; IsDone = [bool]$response.IsDone }
}

function Wait-RemoteScriptSession {
        <#
        .SYNOPSIS
            Waits for the specified job to complete and returns its output.

        .DESCRIPTION
            The Wait-RemoteScriptSession command waits for a ScriptSession to complete processing,
            then returns its output. Against SPE 9.0 and later it long-polls the /-/script/wait/
            endpoint and can stream the job's verbose, information, progress, warning and error
            records through the -On* callbacks while it runs. Against older servers it falls back
            to polling every -Delay seconds.

            Without any -On* script block or -Cursor, stream records the server returns are
            discarded. Pipeline output is always returned when the job finishes.

            Against SPE 9.0 and later, if the server does not know the job id (a typo, an expired
            session, or a job lost in an application pool recycle), the command writes a
            non-terminating ObjectNotFound error with the error id JobNotFound.

        .PARAMETER Session
            The ScriptSession object to poll.

        .PARAMETER Id
            The id of the asynchronous job returned when calling Invoke-RemoteScript with the -AsJob switch.

        .PARAMETER Delay
            Seconds between polls when the server does not support the 9.0 wait endpoint
            (/-/script/wait/ returns 404 and the command falls back to legacy polling).
            Also sets the jitter cap after a connection error (a random pause between
            0.1 and 2 x Delay seconds). Not used for normal long-poll waits, except to
            space out retries after a connection error. Default 1.

        .PARAMETER Raw
            Returns the job output as raw text instead of deserialized objects when
            receiving the final results.

        .PARAMETER MaxRetries
            Retries on HTTP 429, 502 or 503 for each wait and receive request, honoring
            Retry-After up to 10 seconds (0..10, default 2).

        .PARAMETER WaitTimeoutSeconds
            How long the server holds each wait request before answering (1..60, default 30).

        .PARAMETER OnVerbose
            Script block called once per Verbose record written by the job. Receives
            a PSCustomObject with Stream, Sequence, TimeUtc and Message.

        .PARAMETER OnInformation
            Script block called once per Information record (Write-Information,
            Write-Host). Receives Stream, Sequence, TimeUtc and Message.

        .PARAMETER OnProgress
            Script block called once per Progress record. Receives Stream, Sequence,
            TimeUtc, Activity, StatusDescription, PercentComplete, CurrentOperation,
            SecondsRemaining, ParentActivityId and RecordType.

        .PARAMETER OnWarning
            Script block called once per Warning record. Receives Stream, Sequence,
            TimeUtc and Message.

        .PARAMETER OnError
            Script block called once per non-terminating error (Write-Error, cmdlet
            WriteError). Receives Stream, Sequence, TimeUtc, Message,
            FullyQualifiedErrorId, CategoryInfo, PositionMessage and ScriptStackTrace.
            Terminating errors are not streamed; they surface when the results are
            received.

        .PARAMETER Cursor
            Resumes reading the job's stream records from a cursor previously emitted
            through -OnCursor, so records already seen are not replayed after a wait
            is interrupted. Passing -Cursor requests stream records even without an
            -On* callback. Cursors do not survive an application pool recycle: a stale
            cursor makes the command stop with a warning; run it again without -Cursor.

        .PARAMETER OnCursor
            Script block called with the new cursor string whenever it advances.
            Persist the latest value to resume later with -Cursor.

        .EXAMPLE
            The following example remotely rebuilds link databases as a job and waits for it to complete.
            Invoke-RemoteScript -AsJob returns the id of the background script session.

            $session = New-ScriptSession -Username admin -SharedSecret $secret -ConnectionUri https://remotesitecore
            $jobId = Invoke-RemoteScript -Session $session -ScriptBlock {
                    "master", "web" | Get-Database |
                        ForEach-Object {
                            [Sitecore.Globals]::LinkDatabase.Rebuild($_)
                        }
            } -AsJob
            Wait-RemoteScriptSession -Session $session -Id $jobId -Verbose
            Stop-ScriptSession -Session $session

        .EXAMPLE
            The following example shows the job's verbose and progress records while it runs.

            $jobId = Invoke-RemoteScript -Session $session -ScriptBlock {
                1..5 | ForEach-Object {
                    Write-Progress -Activity "Processing" -PercentComplete ($_ * 20)
                    Write-Verbose "Step $_" -Verbose
                    Start-Sleep -Seconds 1
                }
            } -AsJob
            Wait-RemoteScriptSession -Session $session -Id $jobId `
                -OnVerbose  { param($r) Write-Host "VERBOSE: $($r.Message)" } `
                -OnProgress { param($r) Write-Progress -Activity $r.Activity -PercentComplete $r.PercentComplete }

        .LINK
            New-ScriptSession

        .LINK
            Invoke-RemoteScript

        .LINK
            Stop-ScriptSession

        .LINK
            Wait-RemoteSitecoreJob
    #>

    [CmdletBinding()]
    param(
        [Parameter(ParameterSetName='Session')]
        [ValidateNotNull()]
        [pscustomobject]$Session,

        [ValidateNotNullOrEmpty()]
        [string]$Id,

        [int]$Delay = 1,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [ValidateRange(0, 10)]
        [int]$MaxRetries = 2,

        [Parameter()]
        [ValidateRange(1, 60)]
        [int]$WaitTimeoutSeconds = 30,

        [Parameter()]
        [scriptblock]$OnVerbose,

        [Parameter()]
        [scriptblock]$OnInformation,

        [Parameter()]
        [scriptblock]$OnProgress,

        [Parameter()]
        [scriptblock]$OnWarning,

        [Parameter()]
        [scriptblock]$OnError,

        # Cursors are HMAC-signed with a per-app-domain key; a recycled-key cursor returns HTTP 400.
        [Parameter()]
        [string]$Cursor,

        [Parameter()]
        [scriptblock]$OnCursor
    )

    $finishScript = {
        $backgroundScriptSession = Get-ScriptSession -Id $using:id -ErrorAction SilentlyContinue
        $backgroundScriptSession | Receive-ScriptSession
    }

    $useLongPoll = $true
    # Seed cursor from -Cursor (resume) if provided; otherwise start at the
    # head of the buffer. Passing -Cursor implies the caller wants streams,
    # even if they didn't supply an -On* callback for this run.
    $cursor = if ([string]::IsNullOrEmpty($Cursor)) { $null } else { $Cursor }
    $lastDropped = 0
    $wantsStreams = $OnVerbose -or $OnInformation -or $OnProgress -or $OnWarning -or $OnError -or $cursor

    $pollCount = 0
    $totalSw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $pollCount++
        if ($useLongPoll) {
            $iter = Invoke-WaitLongPollIteration -Session $session -Id $id `
                -MaxRetries $MaxRetries -WaitTimeoutSeconds $WaitTimeoutSeconds -Delay $Delay `
                -WantsStreams $wantsStreams -Cursor $cursor -LastDropped $lastDropped `
                -OnVerbose $OnVerbose -OnInformation $OnInformation `
                -OnProgress $OnProgress -OnWarning $OnWarning -OnError $OnError
            $oldCursor   = $cursor
            $cursor      = $iter.Cursor
            $lastDropped = $iter.LastDropped
            if ($OnCursor -and $cursor -and $cursor -ne $oldCursor) {
                & $OnCursor $cursor
            }

            if ($iter.Action -eq 'Fallback') { $useLongPoll = $false; continue }
            if ($iter.Action -eq 'Stop')     { break }
            if ($iter.Action -eq 'Retry')    { continue }
        } else {
            $iter = Invoke-WaitLegacyPollIteration -Session $session -Id $id -MaxRetries $MaxRetries
            if ($iter.Action -eq 'Stop') { break }
        }

        # Unknown ids get a uniform NotFound reply (no 404) to resist enumeration.
        if ($iter.IsDone -and $iter.Status -eq 'NotFound') {
            Write-Error -Message "Job $($id) was not found. It may never have existed, may have expired, or may have been lost in an application pool recycle." `
                -Category ObjectNotFound -ErrorId 'JobNotFound' -TargetObject $id
            break
        }

        if ($iter.IsDone) {
            $totalSw.Stop()
            Write-Verbose ("Finished polling job {0} after {1} poll{2} ({3:N1}s total)." -f $id, $pollCount, $(if ($pollCount -eq 1) { "" } else { "s" }), $totalSw.Elapsed.TotalSeconds)
            Invoke-RemoteScript -Session $session -ScriptBlock $finishScript -Raw:$Raw.IsPresent -MaxRetries $MaxRetries
            break
        }

        # Long-poll already waited server-side; legacy must pace client-side.
        # Use server-hint jitter (+/-20% around $Delay) so concurrent legacy
        # pollers don't all hit the server on the same wall-clock tick.
        if (-not $useLongPoll) {
            $delaySeconds = Get-SpeBackoffDelay -Attempt 1 -BaseSeconds 1.0 -CapSeconds ([double]([Math]::Max($Delay, 1) * 2)) -ServerHintSeconds $Delay
            Start-Sleep -Seconds $delaySeconds
        }
    }
}