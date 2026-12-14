# Unit tests for UploadCallbackScript.Build (#1518).
# The callback is a Sheer command ("double-quoted" args) inside a JS string literal inside <script>,
# so each layer must survive: one parsed argument, no JS literal breakout, no </script> breakout.

Write-Host "`n  [Upload dialog callback script]" -ForegroundColor White

$spePath = "$PSScriptRoot\..\..\src\Spe\bin\Debug\Spe.dll"

if (-not (Test-Path $spePath)) {
    Skip-Test "All upload callback tests" "Build artifacts not found - run 'task build' first"
    return
}

try { Add-Type -Path $spePath -ErrorAction SilentlyContinue } catch { }

$asm = [Spe.Core.Diagnostics.PowerShellLog].Assembly
$scriptType = $asm.GetType("Spe.Client.Applications.UploadFile.UploadCallbackScript")
$build = if ($scriptType) {
    $scriptType.GetMethod("Build",
        [System.Reflection.BindingFlags]::NonPublic -bor [System.Reflection.BindingFlags]::Static)
}

if (-not $build) {
    Skip-Test "All upload callback tests" "UploadCallbackScript.Build not found"
    return
}

function Build-Callback {
    param([string]$Method, $Argument)
    return $build.Invoke($null, @($Method, $Argument))
}

# Returns the JS literal passed as the 4th postRequest argument, raw and decoded.
function Get-CallbackLiteral {
    param([string]$Html)
    $m = [regex]::Match($Html, 'postRequest\("", "", "", "((?:[^"\\]|\\.)*)"\)</script>')
    if (-not $m.Success) { return $null }
    $raw = $m.Groups[1].Value
    return [pscustomobject]@{ Raw = $raw; Command = [regex]::Unescape($raw) }
}

# Mirrors Sitecore StringUtil.ParseArguments.
function Get-SheerArguments {
    param([string]$Command)
    return @([regex]::Matches($Command, '"([^"]|"")*"') | ForEach-Object { $_.Value.Substring(1, $_.Value.Length - 2) })
}

$path = Build-Callback "EndUploading" "C%3a%5cinetpub%5cwwwroot%5cupload%5cfile.png"
$literal = Get-CallbackLiteral $path
Assert-NotNull $literal "EndUploading: response contains a double-quoted postRequest literal"
Assert-Equal $literal.Command 'EndUploading("C%3a%5cinetpub%5cwwwroot%5cupload%5cfile.png")' "EndUploading: path argument quoted once"
$parsedArgs = @(Get-SheerArguments $literal.Command)
Assert-Equal $parsedArgs.Count 1 "EndUploading: Sheer parses exactly one argument"
Assert-Equal $parsedArgs[0] "C%3a%5cinetpub%5cwwwroot%5cupload%5cfile.png" "EndUploading: argument round-trips"

$guid = "{11111111-2222-3333-4444-555555555555}"
$literal = Get-CallbackLiteral (Build-Callback "EndUploading" $guid)
Assert-Equal $literal.Command "EndUploading(""$guid"")" "EndUploading: item ID argument quoted once"

$literal = Get-CallbackLiteral (Build-Callback "ShowFileTooBig" $null)
Assert-Equal $literal.Command "ShowFileTooBig()" "null argument produces a no-arg call"

$hostile = "a'</script><img src=x onerror=alert(1)>"".png"
$html = Build-Callback "ShowFileTooBig" $hostile
$literal = Get-CallbackLiteral $html
Assert-NotNull $literal "hostile name: literal still parses as one JS string"
Assert-True (-not $literal.Raw.Contains("'")) "hostile name: no raw single quote in literal"
Assert-True (-not $literal.Raw.Contains("<")) "hostile name: no raw < in literal"
Assert-Equal ([regex]::Matches($html, '</script>').Count) 1 "hostile name: only the closing </script> tag"
$parsedArgs = @(Get-SheerArguments $literal.Command)
Assert-Equal $parsedArgs.Count 1 "hostile name: Sheer parses exactly one argument"
Assert-Equal $parsedArgs[0] "a'</script><img src=x onerror=alert(1)>.png" "hostile name: double quote removed, rest preserved"
