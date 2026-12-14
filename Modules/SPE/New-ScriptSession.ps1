function New-ScriptSession {
    <#
        .SYNOPSIS
            Creates a new script session in Sitecore PowerShell Extensions via web service calls.

        .EXAMPLE
            The following remotely connects to an instance of Sitecore using the legacy shared secret.

            New-ScriptSession -Username admin -SharedSecret $secret -ConnectionUri https://remotesitecore

        .EXAMPLE
            The following remotely connects using a Shared Secret Client (Access Key Id).

            New-ScriptSession -AccessKeyId "spe_a3f7b2c891d4e6f0a1b2c3d4" -SharedSecret $secret -ConnectionUri https://remotesitecore

        .EXAMPLE
            The following remotely connects using an externally-issued OAuth bearer token
            (RS256/ES256 JWT from Sitecore Identity Server, Auth0, Entra ID, etc.). The
            server must have the OAuth bearer authentication provider enabled.

            New-ScriptSession -AccessToken $token -ConnectionUri https://remotesitecore

        .PARAMETER Username
            Specifies the Sitecore identity used for connecting to a remote instance.
            Required for Password and SharedSecret parameter sets. Not used with AccessKey
            or AccessToken (identity comes from the client item or token claims).

        .PARAMETER Password
            Specifies the Sitecore password associated with the identity.

        .PARAMETER SharedSecret
            Specifies the shared secret used for HMAC authentication.

        .PARAMETER AccessKeyId
            Specifies the Access Key Id of a Shared Secret Client item. When provided, the
            JWT includes a kid header for direct key lookup. Username is not required
            because identity is determined by the Impersonate User field on the client item.

        .PARAMETER AccessToken
            Specifies an externally-issued OAuth bearer token (RS256/ES256 JWT). Use when
            the server has the OAuth bearer authentication provider enabled and tokens are
            minted by an identity provider (Sitecore Identity Server, Auth0, Entra ID,
            Keycloak). The token is sent verbatim; no client-side JWT minting occurs.

        .PARAMETER Timeout
            Specifies the duration of the wait, in seconds.

        .PARAMETER ConnectionUri
            Specifies the remote instance url. HTTPS is highly recommended.

        .PARAMETER Credential
            Specifies an account used to answer an HTTP authentication challenge from the
            server. This is a transport credential, not the Sitecore identity: it is only
            accepted with Username plus SharedSecret or Password. Alternative to
            UseDefaultCredentials.

        .PARAMETER UseDefaultCredentials
            Answers an HTTP authentication challenge from the server as the current Windows
            user. Like Credential, this is a transport credential and does not replace an
            SPE authentication method. Alternative to Credential.

        .PARAMETER Algorithm
            Specifies the HMAC algorithm used to sign the JWT for SharedSecret and AccessKey
            sessions. Defaults to HS256.

        .LINK
            Invoke-RemoteScript

        .LINK
            Wait-RemoteScriptSession

        .LINK
            Stop-ScriptSession

    #>
    [CmdletBinding(DefaultParameterSetName="All")]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = "All")]
        [Parameter(Mandatory = $true, ParameterSetName = "Password")]
        [Parameter(Mandatory = $true, ParameterSetName = "SharedSecret")]
        [ValidateNotNullOrEmpty()]
        [string]$Username = $null,

        [Parameter(Mandatory = $true, ParameterSetName = "Password")]
        [ValidateNotNullOrEmpty()]
        [string]$Password = $null,

        [Parameter(Mandatory = $true, ParameterSetName = "SharedSecret")]
        [Parameter(Mandatory = $true, ParameterSetName = "AccessKey")]
        [ValidateNotNullOrEmpty()]
        [string]$SharedSecret = $null,

        [Parameter(Mandatory = $true, ParameterSetName = "AccessKey")]
        [ValidateNotNullOrEmpty()]
        [string]$AccessKeyId = $null,

        [Parameter(Mandatory = $true, ParameterSetName = "AccessToken")]
        [ValidateNotNullOrEmpty()]
        [string]$AccessToken = $null,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [Uri[]]$ConnectionUri = $null,

        [Parameter(Mandatory = $false, HelpMessage = "The timeout in seconds.")]
        [int]$Timeout,

        [Parameter(Mandatory = $false, ParameterSetName = "Password")]
        [Parameter(Mandatory = $false, ParameterSetName = "SharedSecret")]
        [Parameter(Mandatory = $false, ParameterSetName = "Credential")]
        [System.Management.Automation.PSCredential]
        $Credential,

        [Parameter(Mandatory = $false, ParameterSetName = "Password")]
        [Parameter(Mandatory = $false, ParameterSetName = "SharedSecret")]
        [Parameter(Mandatory = $false, ParameterSetName = "DefaultCredentials")]
        [switch]$UseDefaultCredentials,

        [Parameter(Mandatory = $false, ParameterSetName = "SharedSecret")]
        [Parameter(Mandatory = $false, ParameterSetName = "AccessKey")]
        [ValidateSet("HS256", "HS384", "HS512")]
        [string]$Algorithm = "HS256"
    )

    begin {
        $sessionId = [guid]::NewGuid()
        $session = @{
            "Username" = [string]$Username
            "Password" = [string]$Password
            "SharedSecret" = [string]$SharedSecret
            "AccessKeyId" = [string]$AccessKeyId
            "AccessToken" = [string]$AccessToken
            "SessionId" = [string]$sessionId
            "Credential" = [System.Management.Automation.PSCredential]$Credential
            "UseDefaultCredentials" = [bool]$UseDefaultCredentials
            "Algorithm" = [string]$Algorithm
            "Connection" = @()
            "PersistentSession" = $false
        }
    }

    process {

        foreach($uri in $ConnectionUri) {
            $connection = [PSCustomObject]@{
                Uri = [Uri]$uri
                BaseUri = [Uri]$uri
            }

            $session["Connection"] += @($connection)
        }
    }

    end {
        [PSCustomObject]$session
    }
}