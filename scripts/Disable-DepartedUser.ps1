<#
.SYNOPSIS
    Offboard a departing user in Microsoft 365 / Entra ID — securely and in the
    right order: block sign-in, kill active sessions, reset the password,
    convert the mailbox to shared, and strip licenses.

.DESCRIPTION
    The order matters for security: block sign-in and revoke sessions FIRST so the
    account can't be used while you finish, THEN handle mail/licenses. Converting to
    a shared mailbox preserves email access for the team without consuming a license.

.EXAMPLE
    .\Disable-DepartedUser.ps1 -UserPrincipalName jdoe@example.com -WhatIf

.NOTES
    Requires Microsoft.Graph (+ ExchangeOnlineManagement for the shared-mailbox step)
    and User Administrator / Exchange Administrator roles. Sanitized example.
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string]$UserPrincipalName,
    [switch]$ConvertToShared
)

Connect-MgGraph -Scopes "User.ReadWrite.All","Directory.AccessAsUser.All" -NoWelcome
try {
    $user = Get-MgUser -UserId $UserPrincipalName -ErrorAction Stop
    $completed = @()

    # 1) Block sign-in immediately.
    if ($PSCmdlet.ShouldProcess($UserPrincipalName, "Block sign-in")) {
        Update-MgUser -UserId $user.Id -AccountEnabled:$false -Confirm:$false -ErrorAction Stop
        $completed += "sign-in blocked"
    }

    # 2) Revoke all active sessions/refresh tokens (forces re-auth everywhere = locked out).
    if ($PSCmdlet.ShouldProcess($UserPrincipalName, "Revoke sessions")) {
        if (Revoke-MgUserSignInSession -UserId $user.Id -Confirm:$false -ErrorAction Stop) {
            $completed += "sessions revoked"
        }
    }

    # 3) Reset to a random password the departing user won't know.
    if ($PSCmdlet.ShouldProcess($UserPrincipalName, "Reset password")) {
        $rand = -join ((33..126) | Get-Random -Count 20 | ForEach-Object {[char]$_})
        Update-MgUser -UserId $user.Id -PasswordProfile @{ Password = $rand; ForceChangePasswordNextSignIn = $true } `
            -Confirm:$false -ErrorAction Stop
        $completed += "password reset"
    }

    # 4) (Optional) convert the mailbox to shared so the team keeps the email, no license needed.
    if ($ConvertToShared -and $PSCmdlet.ShouldProcess($UserPrincipalName, "Convert mailbox to shared")) {
        Import-Module ExchangeOnlineManagement -ErrorAction Stop
        Connect-ExchangeOnline -ShowBanner:$false
        try {
            Set-Mailbox -Identity $UserPrincipalName -Type Shared -Confirm:$false -ErrorAction Stop
            $completed += "mailbox converted to shared"
        } finally {
            Disconnect-ExchangeOnline -Confirm:$false
        }
    }

    # 5) Remove all assigned licenses.
    if ($PSCmdlet.ShouldProcess($UserPrincipalName, "Remove licenses")) {
        $skus = (Get-MgUserLicenseDetail -UserId $user.Id -ErrorAction Stop).SkuId
        if ($skus) {
            Set-MgUserLicense -UserId $user.Id -AddLicenses @() -RemoveLicenses $skus -Confirm:$false -ErrorAction Stop | Out-Null
            $completed += "licenses removed"
        }
    }

    if ($WhatIfPreference) {
        Write-Host "Preview for $UserPrincipalName. No changes were made."
    } elseif ($completed) {
        Write-Host "Offboarding steps completed for ${UserPrincipalName}: $($completed -join ', ')." -ForegroundColor Green
    } else {
        Write-Host "No offboarding changes were made for $UserPrincipalName."
    }
} finally {
    Disconnect-MgGraph | Out-Null
}
