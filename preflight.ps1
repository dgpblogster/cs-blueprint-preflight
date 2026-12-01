<#
.SYNOPSIS
    Check whether the Copilot Studio agent identity blueprint application is in a
    state that lets environment copy, environment restore, and agent identity
    provisioning succeed.

.DESCRIPTION
    Copilot Studio adds an enterprise application named "Microsoft Copilot Studio
    agent identity blueprint" to your tenant the first time it provisions an agent
    identity. If that application is switched off, environment copy, environment
    restore, and agent identity provisioning fail with:

        AADSTS7000112: Application is disabled

    Microsoft Entra reports "Deactivated" for three different conditions, and the
    recovery path is different for each one. This script reads the two that are
    visible from your own tenant and says which one you have.

    Exit codes are designed for an ALM pipeline gate:

        0  OK                     safe to copy, restore, or provision
        2  SIGNIN_DISABLED        accountEnabled = false. You can fix this.
        3  DISABLED_BY_MICROSOFT  you cannot fix this from your tenant.
        4  NOT_PROVISIONED        no blueprint in this tenant yet.
        1  ERROR                  auth, network, or an unexpected response.

.PARAMETER AppId
    The blueprint application ID. Defaults to the documented value.

.PARAMETER AccessToken
    A Microsoft Graph access token with Application.Read.All (or
    Directory.Read.All). Falls back to $env:GRAPH_TOKEN.

.PARAMETER GraphBaseUri
    Graph root. Point this at a local mock to exercise the script offline.

.PARAMETER Json
    Emit a single JSON object instead of human-readable text.

.EXAMPLE
    ./preflight.ps1 -AccessToken $tok

.EXAMPLE
    ./preflight.ps1 -GraphBaseUri http://127.0.0.1:8777/v1.0 -Json
#>
[CmdletBinding()]
param(
    [string]$AppId        = '25664c89-cea5-4ab6-b924-a54fd8a19ae0',
    [string]$AccessToken  = $env:GRAPH_TOKEN,
    [string]$GraphBaseUri = 'https://graph.microsoft.com/v1.0',
    [switch]$Json
)

Set-StrictMode -Version Latest

$EXIT_OK          = 0
$EXIT_ERROR       = 1
$EXIT_SIGNIN_OFF  = 2
$EXIT_MSFT_OFF    = 3
$EXIT_ABSENT      = 4

function Write-Result {
    param([hashtable]$Result, [int]$Code)
    if ($Json) {
        $Result | ConvertTo-Json -Depth 5
    } else {
        Write-Output "Blueprint application : $($Result.appId)"
        Write-Output "Display name          : $($Result.displayName)"
        Write-Output "State                 : $($Result.state)"
        Write-Output "Copy / restore        : $($Result.verdict)"
        if ($Result.conditions.Count -gt 0) {
            Write-Output "Conditions detected   :"
            foreach ($c in $Result.conditions) { Write-Output "  - $c" }
        }
        Write-Output "Recovery              : $($Result.recovery)"
    }
    exit $Code
}

$isMock = $GraphBaseUri -notlike 'https://graph.microsoft.com*'
if (-not $AccessToken -and -not $isMock) {
    Write-Error "No access token. Pass -AccessToken or set GRAPH_TOKEN. See README.md."
    exit $EXIT_ERROR
}

# Graph addresses a service principal by appId with the (appId='...') key segment,
# so no $filter and no paging are involved: it is one object or a 404.
$select = 'id,appId,displayName,accountEnabled,disabledByMicrosoftStatus,appOwnerOrganizationId'
$uri    = "$GraphBaseUri/servicePrincipals(appId='$AppId')?`$select=$select"

$headers = @{ 'Accept' = 'application/json' }
if ($AccessToken) { $headers['Authorization'] = "Bearer $AccessToken" }

try {
    $sp = Invoke-RestMethod -Uri $uri -Headers $headers -Method Get -ErrorAction Stop
}
catch {
    $status = $null
    if ($_.Exception.PSObject.Properties.Name -contains 'Response' -and $_.Exception.Response) {
        $status = [int]$_.Exception.Response.StatusCode
    }
    if ($status -eq 404) {
        Write-Result @{
            appId       = $AppId
            displayName = '(not present)'
            state       = 'NOT_PROVISIONED'
            verdict     = 'Nothing to block yet.'
            conditions  = @()
            recovery    = 'No blueprint in this tenant. It is created the first time Copilot Studio provisions an agent identity. Nothing to do.'
        } $EXIT_ABSENT
    }
    if ($status -eq 401 -or $status -eq 403) {
        Write-Error "Graph returned $status. The token needs Application.Read.All or Directory.Read.All."
        exit $EXIT_ERROR
    }
    Write-Error "Graph call failed: $($_.Exception.Message)"
    exit $EXIT_ERROR
}

# More than one disablement condition can apply at once, so collect them all and
# then exit on the most severe.
$conditions = [System.Collections.Generic.List[string]]::new()

$msftStatus = $null
if ($sp.PSObject.Properties.Name -contains 'disabledByMicrosoftStatus') {
    $msftStatus = $sp.disabledByMicrosoftStatus
}
if ($msftStatus) {
    $conditions.Add("Microsoft disablement: disabledByMicrosoftStatus = $msftStatus")
}

$enabled = $true
if ($sp.PSObject.Properties.Name -contains 'accountEnabled') {
    $enabled = [bool]$sp.accountEnabled
}
if (-not $enabled) {
    $conditions.Add('Tenant sign-in disablement: accountEnabled = false')
}

$base = @{
    appId       = $sp.appId
    displayName = $sp.displayName
    conditions  = $conditions.ToArray()
}

if ($msftStatus) {
    Write-Result ($base + @{
        state    = 'DISABLED_BY_MICROSOFT'
        verdict  = 'WILL FAIL with AADSTS7000112.'
        recovery = 'You cannot reverse this from your tenant by switching sign-in back on. Open a support case.'
    }) $EXIT_MSFT_OFF
}

if (-not $enabled) {
    Write-Result ($base + @{
        state    = 'SIGNIN_DISABLED'
        verdict  = 'WILL FAIL with AADSTS7000112.'
        recovery = "Entra admin center > Entra ID > Enterprise apps > All applications > Microsoft Copilot Studio agent identity blueprint > Properties. Set 'Enabled for users to sign-in?' to Yes, Save, then retry."
    }) $EXIT_SIGNIN_OFF
}

Write-Result ($base + @{
    state    = 'OK'
    verdict  = 'Safe to copy, restore, or provision.'
    recovery = 'None needed.'
}) $EXIT_OK
