# Paste a key here, and it is typed straight into the focused field on a phone.
#
# WHY: the app's key fields live on the device, and `adb shell input text` can
# fill them WITHOUT the key ever going through a chat transcript, a repo file,
# or a shell history line. Console prompts were useless for pasting (they hide
# input and ignore Ctrl+V), so this is a real WinForms box where paste works and
# the value is visible enough to confirm it landed.
#
# Usage:  powershell -File phone_key_dialog.ps1 <adb-serial> "<what key is this>"

param(
    [Parameter(Mandatory = $true)][string]$Serial,
    [string]$Label = "API key"
)

# NOTE: do NOT name a control `$label` here - the script already takes a
# -Label PARAMETER, and PowerShell variable names are case-insensitive, so the
# control assignment silently lands on the parameter string and the whole
# dialog dies before it can be shown.
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"

$form = New-Object System.Windows.Forms.Form
$form.Text = "Paste the $Label"
$form.Size = New-Object System.Drawing.Size(640, 250)
$form.StartPosition = "CenterScreen"
$form.TopMost = $true
$form.FormBorderStyle = "FixedDialog"
$form.MaximizeBox = $false

$lbl = New-Object System.Windows.Forms.Label
$lbl.Location = New-Object System.Drawing.Point(20, 18)
$lbl.Size = New-Object System.Drawing.Size(590, 62)
$lbl.Text = "Paste the $Label below (Ctrl+V), then click Send.`r`n`r`nMake sure the phone already has the key field TAPPED, with`r`nthe cursor blinking in it - the text is typed wherever the cursor is."
$form.Controls.Add($lbl)

$box = New-Object System.Windows.Forms.TextBox
$box.Location = New-Object System.Drawing.Point(20, 92)
$box.Size = New-Object System.Drawing.Size(580, 30)
$box.Font = New-Object System.Drawing.Font("Consolas", 10)
$form.Controls.Add($box)

$ok = New-Object System.Windows.Forms.Button
$ok.Location = New-Object System.Drawing.Point(380, 145)
$ok.Size = New-Object System.Drawing.Size(100, 35)
$ok.Text = "Send"
$ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
$form.Controls.Add($ok)
$form.AcceptButton = $ok

$cancel = New-Object System.Windows.Forms.Button
$cancel.Location = New-Object System.Drawing.Point(490, 145)
$cancel.Size = New-Object System.Drawing.Size(100, 35)
$cancel.Text = "Cancel"
$cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$form.Controls.Add($cancel)
$form.CancelButton = $cancel

$form.Add_Shown({ $form.Activate(); $box.Focus() })
if ($form.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
    Write-Output "CANCELLED"; exit 2
}
$key = $box.Text.Trim()
$form.Dispose()

if ([string]::IsNullOrWhiteSpace($key)) { Write-Output "EMPTY"; exit 1 }

# `input text` is a shell ARGUMENT: characters outside this set can be eaten or
# break the command, and a silently-truncated key is worse than a refusal.
if ($key -notmatch '^[A-Za-z0-9_.\-]+$') {
    Write-Output "UNSAFE CHARACTERS - this key has characters adb cannot type. Paste it on the phone instead."
    exit 1
}

& $adb -s $Serial shell input text $key
if ($?) { Write-Output "SENT $($key.Length) characters to $Serial" }
else     { Write-Output "REJECTED - the phone blocked input injection" }
$key = $null
