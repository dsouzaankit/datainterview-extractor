<#
  login.ps1 - saved sign-in for datainterview.com (email and password accounts only).
  Dot-sourced by run.ps1 (uses its browser connection: Invoke-Cdp, Invoke-Js; and $Here, $Site).

  .\login.ps1  (or run.ps1 -SetLogin)          asks for the email and password and saves them in config.json
                                                 under "Login".
  .\login.ps1 -Clear  (or run.ps1 -ClearLogin)  removes them.

  The password is encrypted with Windows DPAPI (ConvertFrom-SecureString): only your Windows account on
  this PC can decrypt it, so a copy of config.json elsewhere (a synced drive, a backup) does not reveal it.
  config.json is in .gitignore. The password is typed into the login form through DevTools
  (Input.insertText), never put into page scripts, and never printed.
  Accounts that sign in with Google or GitHub cannot be signed in automatically; nor can a sign-in that
  asks for a CAPTCHA or a code: then run.ps1 waits for you to sign in in the window, as before.
#>
param([switch]$Clear)

if (-not $Here) { $Here = $PSScriptRoot }      # run on its own rather than loaded by run.ps1
$LoginConfigPath = Join-Path $Here 'config.json'
$script:AutoLoginFails = 0
# Signed out = the page shows "Sign In" / "Log in" links. Signed in = back on the site, off the login and
# signup pages, and no such links.
$SignedOutJs = "!!document.querySelector('a[href^=""/signup""], a[href^=""/login""]')"
$SignedInJs  = "location.hostname.endsWith('datainterview.com') && !/^\/(login|signup)/.test(location.pathname) && document.readyState === 'complete' && !($SignedOutJs)"

function Read-ConfigJson {
    if (Test-Path $LoginConfigPath) {
        try { return (Get-Content $LoginConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json) } catch {}
    }
    [pscustomobject]@{}
}
function Write-ConfigJson($Obj) { $Obj | ConvertTo-Json -Depth 5 | Set-Content -Path $LoginConfigPath -Encoding UTF8 }

# Asks for the email and password and saves them (password encrypted) in config.json.
function Set-SavedLogin {
    if (-not $IsWindows) { throw '-SetLogin needs Windows (the password is encrypted with Windows DPAPI).' }
    Write-Host 'Saved sign-in for datainterview.com (email and password accounts; not Google or GitHub sign-in).' -ForegroundColor Cyan
    $email = (Read-Host 'Email').Trim()
    if (-not $email) { Write-Host 'Nothing saved.' -ForegroundColor Yellow; return }
    $pw = Read-Host 'Password' -AsSecureString
    if ($pw.Length -eq 0) { Write-Host 'Nothing saved.' -ForegroundColor Yellow; return }
    $cfg = Read-ConfigJson
    $login = [pscustomobject]@{ Email = $email; Password = (ConvertFrom-SecureString $pw) }
    $cfg | Add-Member -NotePropertyName Login -NotePropertyValue $login -Force
    Write-ConfigJson $cfg
    Write-Host "Saved in $LoginConfigPath (the password is encrypted for this Windows account on this PC)." -ForegroundColor Green
}
function Clear-SavedLogin {
    $cfg = Read-ConfigJson
    if ($cfg.PSObject.Properties['Login']) { $cfg.PSObject.Properties.Remove('Login'); Write-ConfigJson $cfg; Write-Host 'Saved sign-in removed.' -ForegroundColor Green }
    else { Write-Host 'No saved sign-in.' }
}
# @{ Email; Password } in plain text (memory only), or $null when none is saved or it cannot be decrypted here
function Get-SavedLogin {
    $l = (Read-ConfigJson).Login
    if (-not $l -or -not $l.Email -or -not $l.Password) { return $null }
    try {
        $sec = ConvertTo-SecureString $l.Password
        return @{ Email = $l.Email; Password = [Net.NetworkCredential]::new('', $sec).Password }
    } catch {
        Write-Host '  The saved password cannot be decrypted here (saved by another Windows account or PC); run with -SetLogin again.' -ForegroundColor Yellow
        return $null
    }
}

# Types text into the field matched by a CSS selector: focus it, select what is there, insert (replaces it).
function Set-LoginField([string]$Selector, [string]$Text) {
    $ok = Invoke-Js "(() => { const e = document.querySelector('$Selector'); if (!e) return false; e.focus(); e.select(); return document.activeElement === e; })()"
    if (-not $ok) { return $false }
    Invoke-Cdp 'Input.insertText' @{ text = $Text } | Out-Null
    $true
}

# Signs in with the saved login on the page already opened at /login. $true when signed in.
function Invoke-AutoLogin {
    $login = Get-SavedLogin
    if (-not $login) { return $false }
    if ($script:AutoLoginFails -ge 2) { return $false }        # don't keep retrying a password that fails
    Write-Host '  Signing in with the saved login...' -ForegroundColor DarkGray
    $emailSel = 'form input[type=email]'; $pwSel = 'form input[type=password]'
    $t0 = Get-Date; $ready = $false
    while (((Get-Date) - $t0).TotalSeconds -lt 20) {
        try { $ready = Invoke-Js "!!(document.querySelector('$emailSel') && document.querySelector('$pwSel'))" } catch {}
        if ($ready) { break }
        Start-Sleep -Milliseconds 500
    }
    $signedIn = $false
    try {
        if ($ready -and (Set-LoginField $emailSel $login.Email) -and (Set-LoginField $pwSel $login.Password)) {
            Start-Sleep -Milliseconds 300
            Invoke-Js "(() => { const b = document.querySelector('form button[type=submit]'); if (b) b.click(); return !!b; })()" | Out-Null
            $t0 = Get-Date
            while (((Get-Date) - $t0).TotalSeconds -lt 30) {
                Start-Sleep -Seconds 1
                try { $signedIn = Invoke-Js $SignedInJs } catch { try { Connect-Page } catch {} }
                if ($signedIn) { Start-Sleep -Seconds 2; $signedIn = -not (Invoke-Js $SignedOutJs); if ($signedIn) { break } }
            }
        }
    } finally { $login.Password = $null }
    if ($signedIn) { $script:AutoLoginFails = 0; return $true }
    $script:AutoLoginFails++
    Write-Host '  Automatic sign-in did not work (wrong email or password, a CAPTCHA or code check, or a Google/GitHub account).' -ForegroundColor Yellow
    $false
}

# run on its own (not dot-sourced by run.ps1): save or remove the sign-in
if ($MyInvocation.InvocationName -ne '.') { if ($Clear) { Clear-SavedLogin } else { Set-SavedLogin } }
