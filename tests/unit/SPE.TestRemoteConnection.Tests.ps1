# Test-RemoteConnection builds its HTTP client from the session's auth material.
# New-SpeHttpClient and Invoke-SpeHttpRequest are stubbed in the SPE module scope.

$speModule = Get-Module SPE

function Set-SpeModuleFunction {
    param([string]$Name, [scriptblock]$Body)
    & $speModule { param($n, $b) Set-Item "function:script:$n" $b } $Name $Body
}

$originals = @{}
foreach ($name in 'New-SpeHttpClient', 'Invoke-SpeHttpRequest') {
    $originals[$name] = & $speModule { param($n) (Get-Item "function:script:$n").ScriptBlock } $name
}

try {
    # ========================================================================
    Write-Host "`n  [Test-RemoteConnection: access token sessions]" -ForegroundColor White
    # ========================================================================
    $global:__clientToken = $null
    Set-SpeModuleFunction 'New-SpeHttpClient' {
        param($Username, $Password, $SharedSecret, $AccessKeyId, $AccessToken, $Credential, $UseDefaultCredentials, $Uri, $Algorithm)
        $global:__clientToken = $AccessToken
        [PSCustomObject]@{}
    }
    Set-SpeModuleFunction 'Invoke-SpeHttpRequest' { throw 'stubbed transport' }

    $session = New-ScriptSession -AccessToken 'unit-token' -ConnectionUri 'https://spe.unit.local'
    $ok = Test-RemoteConnection -Session $session -Quiet
    Assert-Equal $ok $false "Failed transport reports no connectivity"
    Assert-Equal $global:__clientToken 'unit-token' "The access token is passed to the HTTP client"
} finally {
    foreach ($name in $originals.Keys) { Set-SpeModuleFunction $name $originals[$name] }
    Remove-Variable -Name __clientToken -Scope Global -ErrorAction SilentlyContinue
}
