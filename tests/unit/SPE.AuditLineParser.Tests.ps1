# Unit tests for the integration-test audit helpers: the same assertions must
# hold whether Spe.LogFormat is keyvalue or json (#1528).

. "$PSScriptRoot\..\integration\_helpers\Audit.ps1"

$kvLines = @(
    '13524 17:27:32 INFO  AUDIT (sitecore\admin) [Remoting] action=scriptStarting user=sitecore\admin ip=10.0.0.27 sessionId=abc-1 sessionMode=persistent rid=e252f37c'
    '13524 17:27:33 INFO  AUDIT (sitecore\admin) [Remoting] action=mediaUploaded file=slug%20report.png destination="/sitecore/media%20library/Images/slug%20report" ip=10.0.0.27 rid=aa'
    '13524 17:27:34 INFO  [Script] action=scriptStarting sessionId=abc-1'
    '13524 17:27:35 INFO  Some unrelated line'
    '13524 17:27:36 WARN  [Remoting] action=deprecatedAuth service=remoting ip=10.0.0.27 user=slug%20action%3Dx reason=queryStringCredentials'
)
$jsonLines = @(
    '13524 17:27:32 INFO  {"type":"Remoting","action":"scriptStarting","user":"sitecore\\admin","ip":"10.0.0.27","sessionId":"abc-1","sessionMode":"persistent","rid":"e252f37c","level":"audit"}'
    '13524 17:27:33 INFO  {"type":"Remoting","action":"mediaUploaded","file":"slug%20report.png","destination":"/sitecore/media%20library/Images/slug%20report","ip":"10.0.0.27","rid":"aa","level":"audit","user":"sitecore\\admin"}'
    '13524 17:27:34 INFO  {"type":"Script","message":"action=scriptStarting sessionId=abc-1","level":"info"}'
    '13524 17:27:35 INFO  {"message":"Some unrelated line","level":"info"}'
    '13524 17:27:36 WARN  {"type":"Remoting","action":"deprecatedAuth","service":"remoting","ip":"10.0.0.27","user":"slug%20action%3Dx","reason":"queryStringCredentials","level":"warn"}'
)

foreach ($format in @(@{ Name = 'keyvalue'; Lines = $kvLines }, @{ Name = 'json'; Lines = $jsonLines })) {
    $lines = $format.Lines
    $fmtName = $format.Name

    # ========================================================================
    Write-Host "`n  [ConvertFrom-AuditLine: $fmtName]" -ForegroundColor White
    # ========================================================================
    $rec = ConvertFrom-AuditLine $lines[0]
    Assert-NotNull $rec "${fmtName}: audit line parses"
    Assert-Equal $rec.action 'scriptStarting' "${fmtName}: action field"
    Assert-Equal $rec.sessionId 'abc-1' "${fmtName}: sessionId field"
    Assert-Equal $rec.user 'sitecore\admin' "${fmtName}: user field"

    $media = ConvertFrom-AuditLine $lines[1]
    Assert-Equal $media.file 'slug%20report.png' "${fmtName}: unquoted value"
    Assert-Equal $media.destination '/sitecore/media%20library/Images/slug%20report' "${fmtName}: quoted value without quotes"

    Assert-Null (ConvertFrom-AuditLine $lines[2]) "${fmtName}: script-authored line is not an audit record"
    Assert-Null (ConvertFrom-AuditLine $lines[3]) "${fmtName}: plain line is not an audit record"

    $warn = ConvertFrom-AuditLine $lines[4]
    Assert-Equal $warn.action 'deprecatedAuth' "${fmtName}: warn-level structured line parses"
    Assert-Equal $warn.user 'slug%20action%3Dx' "${fmtName}: user field of a warn line"

    # ========================================================================
    Write-Host "`n  [Find-AuditLine / Get-AuditRecord: $fmtName]" -ForegroundColor White
    # ========================================================================
    $found = Find-AuditLine -Lines $lines -Action 'scriptStarting' -Where @{ sessionId = 'abc-1' }
    Assert-NotNull $found "${fmtName}: Find-AuditLine by action and field"
    Assert-Equal $found._raw $lines[0] "${fmtName}: Find-AuditLine keeps the raw line and skips the script-authored look-alike"

    Assert-Null (Find-AuditLine -Lines $lines -Action 'scriptStarting' -Where @{ sessionId = 'other' }) "${fmtName}: field filter excludes other sessions"
    $any = Find-AuditLine -Lines $lines -Action 'deprecatedAuth', 'credentialRejected' -Correlator 'slug%20action'
    Assert-Equal $any.action 'deprecatedAuth' "${fmtName}: any of several actions, substring correlator"
    Assert-Null (Find-AuditLine -Lines $lines -Action 'scriptStart') "${fmtName}: action matches whole name only"
    Assert-Equal @(Get-AuditRecord -Lines (@('') + $lines + @(''))).Count 3 "${fmtName}: Get-AuditRecord returns every structured record, skipping blank lines"
}
