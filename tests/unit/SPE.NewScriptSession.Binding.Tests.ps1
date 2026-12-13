# New-ScriptSession parameter binding (#1529): transport credentials only combine with Username plus Password or SharedSecret.

$uri = 'https://spe.unit.local'
$cred = New-Object System.Management.Automation.PSCredential('DOMAIN\svc', (New-Object System.Security.SecureString))
$unresolved = "Parameter set cannot be resolved"

function Test-Binds {
    param([scriptblock]$Call, [string]$Message, [scriptblock]$Check)
    try {
        $session = & $Call
    } catch {
        Write-TestResult -Pass $false -Message $Message
        Write-Host "         Unexpected error: $($_.Exception.Message)" -ForegroundColor Yellow
        return
    }
    if ($Check) {
        Assert-True (& $Check $session) $Message
    } else {
        Assert-NotNull $session $Message
    }
}

# ============================================================================
Write-Host "`n  [New-ScriptSession: existing combinations still bind]" -ForegroundColor White
# ============================================================================
Test-Binds { New-ScriptSession -Username 'admin' -Password 'b' -ConnectionUri $uri } "Username + Password binds"
Test-Binds { New-ScriptSession -Username 'admin' -SharedSecret 's' -ConnectionUri $uri } "Username + SharedSecret binds"
Test-Binds { New-ScriptSession -Username 'admin' -Password 'b' -ConnectionUri $uri -Credential $cred } "Username + Password + Credential binds" `
    { param($s) $s.Credential.UserName -eq 'DOMAIN\svc' }
Test-Binds { New-ScriptSession -Username 'admin' -SharedSecret 's' -ConnectionUri $uri -UseDefaultCredentials } "Username + SharedSecret + UseDefaultCredentials binds" `
    { param($s) $s.UseDefaultCredentials }
Test-Binds { New-ScriptSession -AccessKeyId 'spe_unit' -SharedSecret 's' -ConnectionUri $uri } "AccessKeyId + SharedSecret binds" `
    { param($s) -not $s.UseDefaultCredentials -and $null -eq $s.Credential }
Test-Binds { New-ScriptSession -AccessToken 'token' -ConnectionUri $uri } "AccessToken binds" `
    { param($s) -not $s.UseDefaultCredentials -and $null -eq $s.Credential }
Test-Binds { New-ScriptSession -Credential $cred -ConnectionUri $uri } "Credential alone binds"
Test-Binds { New-ScriptSession -UseDefaultCredentials -ConnectionUri $uri } "UseDefaultCredentials alone binds"

# ============================================================================
Write-Host "`n  [New-ScriptSession: access key / access token reject transport credentials]" -ForegroundColor White
# ============================================================================
# Both put the SPE token in the Authorization header, which Windows authentication would replace.
Assert-Throw { New-ScriptSession -AccessKeyId 'spe_unit' -SharedSecret 's' -ConnectionUri $uri -Credential $cred } `
    -ExpectedMessage $unresolved -Message "AccessKeyId + SharedSecret + Credential is rejected"
Assert-Throw { New-ScriptSession -AccessKeyId 'spe_unit' -SharedSecret 's' -ConnectionUri $uri -UseDefaultCredentials } `
    -ExpectedMessage $unresolved -Message "AccessKeyId + SharedSecret + UseDefaultCredentials is rejected"
Assert-Throw { New-ScriptSession -AccessToken 'token' -ConnectionUri $uri -Credential $cred } `
    -ExpectedMessage $unresolved -Message "AccessToken + Credential is rejected"
Assert-Throw { New-ScriptSession -AccessToken 'token' -ConnectionUri $uri -UseDefaultCredentials } `
    -ExpectedMessage $unresolved -Message "AccessToken + UseDefaultCredentials is rejected"

# ============================================================================
Write-Host "`n  [New-ScriptSession: Username without a password or secret stays rejected]" -ForegroundColor White
# ============================================================================
Assert-Throw { New-ScriptSession -Username 'admin' -Credential $cred -ConnectionUri $uri } `
    -ExpectedMessage $unresolved -Message "Username + Credential (no password/secret) is rejected"
Assert-Throw { New-ScriptSession -Username 'admin' -UseDefaultCredentials -ConnectionUri $uri } `
    -ExpectedMessage $unresolved -Message "Username + UseDefaultCredentials (no password/secret) is rejected"
Assert-Throw { New-ScriptSession -AccessToken 'token' -SharedSecret 's' -ConnectionUri $uri } `
    -ExpectedMessage $unresolved -Message "AccessToken + SharedSecret is rejected"
Assert-Throw { New-ScriptSession -AccessKeyId 'spe_unit' -AccessToken 'token' -SharedSecret 's' -ConnectionUri $uri } `
    -ExpectedMessage $unresolved -Message "AccessKeyId + AccessToken is rejected"
