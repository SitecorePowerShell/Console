# Manual test for #1518: Receive-File upload dialog callback.
# Run each block in the ISE (interactive Sheer dialog, not automatable through remoting).
# Watch the CM log for 'Method "EndUploading" not found' - it must not appear.

# 1. File system upload: dialog closes and returns the saved file path.
$path = Receive-File -Path $SitecoreMediaFolder
Write-Host "Returned: $path"

# 2. Media item upload: dialog closes and returns the new media item.
$item = Receive-File -ParentItem (Get-Item "master:\media library")
$item | Format-Table Name, ID, ItemPath

# 3. Apostrophe in the file name (for example "it's.png"): uploads and returns the path.
$path = Receive-File -Path $SitecoreMediaFolder
Write-Host "Returned: $path"

# 4. Rejected type (for example a .txt with the default image/* allowlist): validation message shows, no script error.
Receive-File -Path $SitecoreMediaFolder

# 5. #1519: the rejected-type message from step 4 still reads normally after encoding,
#    with no visible entities such as &#39; or &amp;. File names in the text are covered by unit tests.
