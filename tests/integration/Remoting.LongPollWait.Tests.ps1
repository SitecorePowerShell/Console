# Integration tests for the long-poll wait endpoint (#1474).
# Covers:
#   - Wait-RemoteScriptSession end-to-end against -AsJob
#   - Session ownership enforcement (identity A creates, identity B rejected with 403)

$serviceUrl = "$protocolHost/-/script/script/"
$waitUrl    = "$protocolHost/-/script/wait/"

# ============================================================================
#  Test Group 1: Wait-RemoteScriptSession uses long-poll for -AsJob
# ============================================================================
Write-Host "`n  [Test Group 1: Wait-RemoteScriptSession Long-Poll]" -ForegroundColor White

$session = New-ScriptSession -Username "sitecore\admin" -SharedSecret $sharedSecret -ConnectionUri $protocolHost

# Launch a short-running job.
$jobId = Invoke-RemoteScript -Session $session -ScriptBlock {
    Start-Sleep -Seconds 2
    "JOB_OK"
} -AsJob -Raw

Assert-NotNull $jobId "AsJob returned a job id"

# Wait with verbose so we can confirm the long-poll path was used.
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$waitVerbose = @()
$waitResult = Wait-RemoteScriptSession -Session $session -Id $jobId -WaitTimeoutSeconds 30 -Verbose 4>&1 |
    Tee-Object -Variable waitCaptured | Out-Null
$sw.Stop()
Stop-ScriptSession -Session $session -ErrorAction SilentlyContinue

$verboseText = ($waitCaptured | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] } |
    ForEach-Object { $_.Message }) -join " | "

# Long-poll should complete in roughly the job's own runtime (~2s) + 1 short-poll overhead.
Assert-True ($sw.Elapsed.TotalSeconds -lt 15) "Wait-RemoteScriptSession completes well under long-poll timeout"
Assert-True ($sw.Elapsed.TotalSeconds -ge 1) "Wait-RemoteScriptSession took at least the job's own duration"

# The long-poll path logs an "Elapsed : Ns" line; the legacy path doesn't.
$usedLongPoll = $verboseText -like "*Elapsed :*"
Assert-True $usedLongPoll "Long-poll endpoint was used (verbose stream contains 'Elapsed :')"

# ============================================================================
#  Test Group 2: Session ownership rejects second identity
# ============================================================================
Write-Host "`n  [Test Group 2: Session Ownership Enforcement]" -ForegroundColor White

$handler = New-Object System.Net.Http.HttpClientHandler
if ($PSVersionTable.PSVersion.Major -ge 6) {
    $handler.ServerCertificateCustomValidationCallback = [System.Net.Http.HttpClientHandler]::DangerousAcceptAnyServerCertificateValidator
}
$hc = New-Object System.Net.Http.HttpClient($handler)

$ownershipSid = [guid]::NewGuid().ToString()

# First caller: config-based shared secret + Name=admin. Claims the session.
$jwtA = New-Jwt -Algorithm HS256 -Issuer 'SPE Remoting' -Audience $protocolHost -Name 'sitecore\admin' -SecretKey $sharedSecret
$hc.DefaultRequestHeaders.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", $jwtA)
$urlA = "${serviceUrl}?sessionId=$ownershipSid&rawOutput=true&outputFormat=Raw&persistentSession=true"
$contentA = New-Object System.Net.Http.StringContent('"OWNER_A"', [System.Text.Encoding]::UTF8, "text/plain")
$respA = $hc.PostAsync($urlA, $contentA).Result
Assert-Equal ([int]$respA.StatusCode) 200 "Identity A: first call claims the session"

# Same identity can still access the session.
$contentA2 = New-Object System.Net.Http.StringContent('"OWNER_A_2"', [System.Text.Encoding]::UTF8, "text/plain")
$respA2 = $hc.PostAsync($urlA, $contentA2).Result
Assert-Equal ([int]$respA2.StatusCode) 200 "Identity A: subsequent call with same identity succeeds"

# Second caller: use the Test-ReadOnly Shared Secret Client (different identity). Expect 403.
$readOnlySecret = "Test-ReadOnly-Secret-K3y!-LongEnough-For-Validation"
$readOnlyKeyId  = "spe_test_readonly_key_001"
$jwtB = New-Jwt -Algorithm HS256 -Issuer 'SPE Remoting' -Audience $protocolHost -KeyId $readOnlyKeyId -SecretKey $readOnlySecret
$hc.DefaultRequestHeaders.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", $jwtB)
$contentB = New-Object System.Net.Http.StringContent('Get-Item master:/', [System.Text.Encoding]::UTF8, "text/plain")
$respB = $hc.PostAsync($urlA, $contentB).Result

Assert-Equal ([int]$respB.StatusCode) 403 "Identity B cannot attach to identity A's session (403)"
$restrictionB = $null
if ($respB.Headers.Contains("X-Spe-Restriction")) {
    $restrictionB = $respB.Headers.GetValues("X-Spe-Restriction") | Select-Object -First 1
}
Assert-Equal $restrictionB "session-not-owned" "Response includes X-Spe-Restriction: session-not-owned"

$hc.Dispose()

# ============================================================================
#  Test Group 3: Long-poll wait against a Remoting-Client-bound session
#
#  Regression for the ownership false-positive after async continuation.
#  Pre-fix: the wait endpoint resumes after `await Task.Delay(...).ConfigureAwait(false)`
#  on a thread-pool continuation where HttpContext.Current is null.
#  GetRequestOwnershipIdentity used to read the RemotingHttpContextKeys.RemotingClient
#  entry off HttpContext.Current (not the parameter), so the computed identity reverted
#  to "user:sitecore\admin" while the recorded owner was
#  "remotingClient:Test-StandardAuditKey" - 403, X-Spe-Restriction:session-not-owned.
#
#  Group 1 missed this: it uses config-based shared secret, so claim and
#  check both fall into the "user:" branch. Group 2 missed this: it tests
#  ownership via the synchronous /-/script/script/ path, no await happens.
#  This test is the diagonal: Remoting-Client + long-poll wait.
# ============================================================================
Write-Host "`n  [Test Group 3: Long-Poll Wait Against Remoting-Client-Bound Session]" -ForegroundColor White

$standardAuditSecret = "Test-StandardAudit-Secret-K3y!-LongEnough-For-Validation"
$standardAuditKeyId  = "spe_test_stdaudit_key_001"

$sessionRC = New-ScriptSession -AccessKeyId $standardAuditKeyId -SharedSecret $standardAuditSecret -ConnectionUri $protocolHost

$jobIdRC = Invoke-RemoteScript -Session $sessionRC -ScriptBlock {
    Start-Sleep -Seconds 2
    "RC_JOB_OK"
} -AsJob -Raw

Assert-NotNull $jobIdRC "Remoting-Client session: AsJob returned a job id"

$swRC = [System.Diagnostics.Stopwatch]::StartNew()
$capturedRC = $null
Wait-RemoteScriptSession -Session $sessionRC -Id $jobIdRC -WaitTimeoutSeconds 30 -Verbose 4>&1 |
    Tee-Object -Variable capturedRC | Out-Null
$swRC.Stop()
Stop-ScriptSession -Session $sessionRC -ErrorAction SilentlyContinue

$warningTextRC = ($capturedRC | Where-Object { $_ -is [System.Management.Automation.WarningRecord] } |
    ForEach-Object { $_.Message }) -join " | "
Assert-True (-not ($warningTextRC -like "*HttpError_403*")) "No 403 warning from long-poll wait against Remoting-Client session"
Assert-True (-not ($warningTextRC -like "*session-not-owned*")) "No session-ownership warning surfaced to client"

# Receive-ScriptSession writes JobResultsStore (List<object>) as a single
# object; CliXml round-trips it as a deserialized ArrayList rather than a
# raw string. Stringify each captured item so the assertion does not depend
# on the wrapping type.
$outputTextRC = ($capturedRC | ForEach-Object { [string]$_ }) -join " | "
Assert-True ($outputTextRC -like "*RC_JOB_OK*") "Wait returned the job output via Receive-ScriptSession"
Assert-True ($swRC.Elapsed.TotalSeconds -lt 15) "Wait completed within long-poll window"

# ============================================================================
#  Test Group 4: Unknown job id surfaces a non-terminating ObjectNotFound error
# ============================================================================
Write-Host "`n  [Test Group 4: Wait-RemoteScriptSession With Unknown Job Id]" -ForegroundColor White

$sessionNF = New-ScriptSession -Username "sitecore\admin" -SharedSecret $sharedSecret -ConnectionUri $protocolHost
$unknownId = [guid]::NewGuid().ToString()
$nfErrors = $null
$nfOutput = Wait-RemoteScriptSession -Session $sessionNF -Id $unknownId `
    -ErrorAction SilentlyContinue -ErrorVariable nfErrors
Stop-ScriptSession -Session $sessionNF -ErrorAction SilentlyContinue

Assert-True ($null -eq $nfOutput) "Unknown job id returns no output"
Assert-Equal @($nfErrors).Count 1 "Unknown job id writes exactly one error"
Assert-Equal ([string]$nfErrors[0].CategoryInfo.Category) "ObjectNotFound" "Error category is ObjectNotFound"
Assert-True ([string]$nfErrors[0] -like "*$unknownId*") "Error message names the job id"
Assert-True ($nfErrors[0].FullyQualifiedErrorId -like "JobNotFound,*") "Error id is JobNotFound"

# ============================================================================
#  Test Group 4b: Wait-RemoteSitecoreJob with an unknown id next to a real one
# ============================================================================
Write-Host "`n  [Test Group 4b: Wait-RemoteSitecoreJob With Unknown Job Id]" -ForegroundColor White

$sessionSJ = New-ScriptSession -Username "sitecore\admin" -SharedSecret $sharedSecret -ConnectionUri $protocolHost
$realHandle = Invoke-RemoteScript -Session $sessionSJ -ScriptBlock {
    (Publish-Item -Path "master:\content\home" -PublishMode SingleItem -AsJob).Handle.ToString()
}
# Well-formed handle text for a job that does not exist (a typo'd or expired id).
$unknownHandle = $realHandle -replace '^[0-9a-fA-F-]{36}', [guid]::NewGuid().ToString()
$sjErrors = $null
Wait-RemoteSitecoreJob -Session $sessionSJ -Ids $unknownHandle, $realHandle -WaitTimeoutSeconds 5 `
    -ErrorAction SilentlyContinue -ErrorVariable sjErrors
Stop-ScriptSession -Session $sessionSJ -ErrorAction SilentlyContinue

Assert-Equal @($sjErrors).Count 1 "Unknown sitecore job id writes exactly one error"
Assert-Equal ([string]$sjErrors[0].TargetObject) $unknownHandle "The error targets the unknown id, not the real one"

# ============================================================================
#  Test Group 5: Every Wait-RemoteScriptSession parameter has help text
# ============================================================================
Write-Host "`n  [Test Group 5: Wait-RemoteScriptSession Parameter Help]" -ForegroundColor White

$help = Get-Help Wait-RemoteScriptSession -Full
$undocumented = @($help.parameters.parameter | Where-Object { -not ($_.description | Out-String).Trim() } |
    ForEach-Object { $_.name })
Assert-Equal $undocumented.Count 0 "All parameters have help (missing: $($undocumented -join ', '))"
