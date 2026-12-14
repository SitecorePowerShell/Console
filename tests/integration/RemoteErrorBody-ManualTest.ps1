# RemoteErrorBody-ManualTest.ps1
#
# Manual verification for #1526: Invoke-RemoteScript shows the server's error
# for a non-2xx response instead of EnsureSuccessStatusCode / ObjectDisposedException noise.
#
# Run in Windows PowerShell 5.1 (the bug only reproduces on .NET Framework):
#   powershell.exe -NoProfile -File tests\integration\RemoteErrorBody-ManualTest.ps1
#
# Expected:
#   Json   -> exactly one error, the server's message ("fatal" with DetailedErrors=true,
#             "Script execution failed. correlationId=..." otherwise)
#   CliXml -> exactly one error, "Server response: Failed Dependency (rid=...)"
#   Neither shows "EnsureSuccessStatusCode" or "disposed".
#
# Prerequisites: container up (task up), .env at the repo root (task init).

param(
    [string]$ConnectionUri = "https://spe.dev.local"
)

$repoRoot = Resolve-Path "$PSScriptRoot\..\.."
Import-Module "$repoRoot\modules\SPE\SPE.psd1" -Force

$secretLine = Get-Content "$repoRoot\.env" | Where-Object { $_ -like "SPE_SHARED_SECRET=*" }
$sharedSecret = ($secretLine -split "=", 2)[1]

$session = New-ScriptSession -Username "sitecore\admin" -SharedSecret $sharedSecret -ConnectionUri $ConnectionUri

foreach ($format in "Json", "CliXml") {
    Write-Host "`n--- -OutputFormat $format, script: throw `"fatal`"" -ForegroundColor Cyan
    $ev = $null
    Invoke-RemoteScript -Session $session -OutputFormat $format -ScriptBlock { throw "fatal" } `
        -ErrorVariable ev -ErrorAction SilentlyContinue
    $lines = @($ev | ForEach-Object { $_.ToString() })
    Write-Host "Errors recorded: $($lines.Count)"
    $lines | ForEach-Object { Write-Host "  $_" }
    $noise = @($lines | Where-Object { $_ -like "*EnsureSuccessStatusCode*" -or $_ -like "*disposed*" })
    if ($lines.Count -eq 1 -and $noise.Count -eq 0) {
        Write-Host "PASS" -ForegroundColor Green
    } else {
        Write-Host "FAIL" -ForegroundColor Red
    }
}

Stop-ScriptSession -Session $session
