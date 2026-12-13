<#
.SYNOPSIS
    Onboard a new employee in Microsoft 365 / Entra ID: create the account,
    assign a license, add group memberships, and print a ticket-ready summary.

.EXAMPLE
    $password = Read-Host "Initial password" -AsSecureString
    .\New-EmployeeOnboarding.ps1 -DisplayName "Jane Doe" -UserPrincipalName jdoe@example.com `
        -InitialPassword $password `
        -Department "Accounting" -JobTitle "Staff Accountant" -Groups "Accounting","All-Staff" -WhatIf

.NOTES
    Requires the Microsoft.Graph module and a User Administrator role.
    Sanitized example — set $LicenseSku to your tenant's SKU (Get-MgSubscribedSku).
    If InitialPassword is omitted, PowerShell prompts with hidden input.
    Give the initial password to the user directly and keep it out of the ticket.
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string]$DisplayName,
    [Parameter(Mandatory)] [string]$UserPrincipalName,
    [Parameter(Mandatory)] [securestring]$InitialPassword,
    [string]$Department,
    [string]$JobTitle,
    [string[]]$Groups = @(),
    [string]$LicenseSku = "ENTERPRISEPACK",          # e.g. Microsoft 365 E3; change to yours
    [string]$UsageLocation = "US"
)

Connect-MgGraph -Scopes "User.ReadWrite.All","Group.ReadWrite.All","Organization.Read.All" -NoWelcome

$mailNickname = ($UserPrincipalName -split "@")[0]

if ($PSCmdlet.ShouldProcess($UserPrincipalName, "Create M365 user")) {
    try {
        $user = & {
            $ProgressPreference = 'SilentlyContinue'
            New-MgUser -DisplayName $DisplayName -UserPrincipalName $UserPrincipalName `
                -MailNickname $mailNickname -AccountEnabled `
                -Department $Department -JobTitle $JobTitle -UsageLocation $UsageLocation `
                -PasswordProfile @{
                    Password = [System.Net.NetworkCredential]::new('', $InitialPassword).Password
                    ForceChangePasswordNextSignIn = $true
                } -ErrorAction Stop -Verbose:$false -Debug:$false 3>$null 4>$null 5>$null 6>$null
        }
    } catch {
        try {
            Disconnect-MgGraph -ErrorAction Stop *> $null
        } catch {
            # Keep the account creation message if disconnect also fails.
        }
        throw "Could not create the user. Check that the user name is not already taken, that you have the Graph permissions, and that the password meets the tenant policy. Then retry."
    }

    # Assign license
    $sku = Get-MgSubscribedSku -All | Where-Object SkuPartNumber -eq $LicenseSku
    if ($sku) { Set-MgUserLicense -UserId $user.Id -AddLicenses @{ SkuId = $sku.SkuId } -RemoveLicenses @() | Out-Null }

    # Add to groups
    foreach ($g in $Groups) {
        $grp = Get-MgGroup -Filter "displayName eq '$g'" -Top 1
        if ($grp) { New-MgGroupMember -GroupId $grp.Id -DirectoryObjectId $user.Id }
        else { Write-Warning "Group not found: $g" }
    }

    Write-Host "`n--- Onboarding summary (paste into the ticket) ---" -ForegroundColor Cyan
    [pscustomobject]@{
        Name        = $DisplayName
        UPN         = $UserPrincipalName
        Department  = $Department
        Title       = $JobTitle
        License     = $LicenseSku
        Groups      = ($Groups -join ", ")
        MustReset   = $true
    } | Format-List
    Write-Host "Give the initial password to the user directly and keep it out of the ticket."
}

Disconnect-MgGraph | Out-Null
