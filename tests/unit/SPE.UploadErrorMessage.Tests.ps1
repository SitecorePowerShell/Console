# Unit tests for UploadErrorMessage.Build (#1519).
# The upload dialog's Message is a Literal that renders raw HTML, and the error text
# can carry the client-supplied file name, so the text must be HTML-encoded.

Write-Host "`n  [Upload dialog error message]" -ForegroundColor White

$spePath = "$PSScriptRoot\..\..\src\Spe\bin\Debug\Spe.dll"

if (-not (Test-Path $spePath)) {
    Skip-Test "All upload error message tests" "Build artifacts not found - run 'task build' first"
    return
}

try { Add-Type -Path $spePath -ErrorAction SilentlyContinue } catch { }

$asm = [Spe.Core.Diagnostics.PowerShellLog].Assembly
$messageType = $asm.GetType("Spe.Client.Applications.UploadFile.UploadErrorMessage")
$build = if ($messageType) {
    $messageType.GetMethod("Build",
        [System.Reflection.BindingFlags]::NonPublic -bor [System.Reflection.BindingFlags]::Static)
}

Assert-NotNull $build "UploadErrorMessage.Build exists"
if (-not $build) { return }

$template = "An error occured while uploading a file:`n`n{0}"

$hostile = "The file '<img src=x onerror=alert(1)>.png' is too big & cannot be uploaded."
$text = $build.Invoke($null, @($template, $hostile))
Assert-True (-not $text.Contains("<img")) "hostile file name: no raw markup in the message"
Assert-Like $text "*&lt;img src=x onerror=alert(1)&gt;.png*" "hostile file name: markup shown as text"
Assert-Like $text "*too big &amp; cannot*" "ampersand is encoded"
Assert-Like $text "An error occured while uploading a file:*" "template text is kept"

$plain = $build.Invoke($null, @($template, "The file does not exist."))
Assert-Equal $plain "An error occured while uploading a file:`n`nThe file does not exist." "plain text is unchanged"
