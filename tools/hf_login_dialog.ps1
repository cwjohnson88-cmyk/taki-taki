# A real Windows dialog for pasting the Hugging Face token.
#
# WHY THIS EXISTS: `hf auth login` prompts inside a console window, and those
# windows ignore Ctrl+V and hide what you type. Three login attempts died there.
# A WinForms textbox pastes normally and shows the text, so the user can SEE
# that the paste landed before committing to it.
#
# The token goes straight from the box into huggingface_hub's login() over
# stdin — never onto a command line (where it would show in the process list),
# never into a file, never printed.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$form = New-Object System.Windows.Forms.Form
$form.Text = "Paste your Hugging Face token"
$form.Size = New-Object System.Drawing.Size(620, 250)
$form.StartPosition = "CenterScreen"
$form.TopMost = $true
$form.FormBorderStyle = "FixedDialog"
$form.MaximizeBox = $false
$form.MinimizeBox = $false

$label = New-Object System.Windows.Forms.Label
$label.Location = New-Object System.Drawing.Point(20, 20)
$label.Size = New-Object System.Drawing.Size(570, 60)
$label.Text = "Click in the box below and paste your token (Ctrl+V).`r`n`r`nIt starts with  hf_  and is a long string of letters and numbers.`r`nYou will SEE it - that is fine, this is your own computer."
$form.Controls.Add($label)

$box = New-Object System.Windows.Forms.TextBox
$box.Location = New-Object System.Drawing.Point(20, 95)
$box.Size = New-Object System.Drawing.Size(560, 30)
$box.Font = New-Object System.Drawing.Font("Consolas", 11)
$form.Controls.Add($box)

$ok = New-Object System.Windows.Forms.Button
$ok.Location = New-Object System.Drawing.Point(360, 145)
$ok.Size = New-Object System.Drawing.Size(100, 35)
$ok.Text = "Log in"
$ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
$form.Controls.Add($ok)
$form.AcceptButton = $ok

$cancel = New-Object System.Windows.Forms.Button
$cancel.Location = New-Object System.Drawing.Point(470, 145)
$cancel.Size = New-Object System.Drawing.Size(100, 35)
$cancel.Text = "Cancel"
$cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$form.Controls.Add($cancel)
$form.CancelButton = $cancel

$form.Add_Shown({ $form.Activate(); $box.Focus() })
$result = $form.ShowDialog()

if ($result -ne [System.Windows.Forms.DialogResult]::OK) {
    Write-Output "CANCELLED"
    exit 2
}

$token = $box.Text.Trim()
$form.Dispose()

if ([string]::IsNullOrWhiteSpace($token)) {
    Write-Output "EMPTY - nothing was pasted into the box."
    exit 1
}
if (-not $token.StartsWith("hf_")) {
    Write-Output "BAD FORMAT - what was pasted does not start with 'hf_'. Length: $($token.Length)"
    exit 1
}

# Hand the token to huggingface_hub over stdin so it never appears as a command
# argument (arguments are visible to any process listing on the machine).
$py = @'
import sys
from huggingface_hub import login, whoami
tok = sys.stdin.read().strip()
try:
    login(token=tok, add_to_git_credential=False)
    me = whoami()
    print("OK " + me.get("name", "?"))
except Exception as e:
    print("FAIL " + str(e))
    sys.exit(1)
'@

$token | & python -c $py
$token = $null
[System.GC]::Collect()
