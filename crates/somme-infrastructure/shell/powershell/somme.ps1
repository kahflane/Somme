# Somme shell hooks for PowerShell. Like the zsh and bash ones, they print
# marks (OSC 6973) so Somme can show each command as a block:
#   A;<exit code>;<folder>   a prompt is about to show
#   B                        the user accepted a line
#   C;<command>              the command starts running
#   H;<folder>               the home folder
# Text is percent-encoded so it cannot end a mark early. Each mark starts with
# a secret Somme picked for this shell, so program output cannot fake one.
#
# Somme runs this after the user's profile, so it wraps their prompt. It
# works in Windows PowerShell 5.1 too, which knows no `e.

if ($Global:__SommeLoaded) { return }
$Global:__SommeLoaded = $true
$Global:__SommeToken = $env:SOMME_MARK_TOKEN
Remove-Item Env:\SOMME_MARK_TOKEN -ErrorAction SilentlyContinue

function Global:__SommeEncode([string]$Text) {
    if (-not $Text) { return '' }
    $Text.Replace('%', '%25').Replace("`n", '%0A').Replace("`r", '%0D').Replace([string][char]7, '%07').Replace([string][char]27, '%1B').Replace([string][char]0x18, '%18').Replace([string][char]0x1a, '%1A')
}

function Global:__SommeMark([string]$Body) {
    "$([char]27)]6973;$($Global:__SommeToken);$Body$([char]7)"
}

# The user's prompt, from their profile, or PowerShell's own.
$Global:__SommePrompt = $function:prompt

function Global:prompt {
    # Read first: whatever runs here changes them.
    $ok = $global:?
    $native = $Global:LASTEXITCODE
    $code = if ($ok) { 0 } elseif ($native) { $native } else { 1 }
    $marks = ''
    if ($HOME -ne $Global:__SommeHome) {
        $Global:__SommeHome = $HOME
        $marks += __SommeMark "H;$(__SommeEncode $HOME)"
    }
    $here = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath
    $marks += __SommeMark "A;$code;$(__SommeEncode $here)"
    $shown = if ($Global:__SommePrompt) { & $Global:__SommePrompt } else { "PS $here> " }
    # The user's own prompt may read it.
    $Global:LASTEXITCODE = $native
    $marks + $shown
}

# Somme clears the line with Ctrl+U before it types a command from its box.
try { Set-PSReadLineKeyHandler -Chord Ctrl+u -Function BackwardDeleteLine } catch { }

# PSReadLine reads each line. Once the user accepts one, it is marked
# before it runs.
if (Test-Path Function:\PSConsoleHostReadLine) {
    $Global:__SommeReadLine = $function:PSConsoleHostReadLine
    function Global:PSConsoleHostReadLine {
        $line = & $Global:__SommeReadLine
        [Console]::Write((__SommeMark 'B') + (__SommeMark "C;$(__SommeEncode $line)"))
        $line
    }
}
