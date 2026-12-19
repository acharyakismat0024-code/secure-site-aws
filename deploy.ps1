<#
.SYNOPSIS
    Plan, deploy or destroy one environment from your own machine.
    (Normally GitHub Actions deploys; this is for local work.)

.EXAMPLE
    .\deploy.ps1 dev              # plan, ask, apply
    .\deploy.ps1 dev -PlanOnly    # plan only
    .\deploy.ps1 dev -Destroy     # plan a destroy, ask, apply
#>
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('dev', 'prod')]
    [string] $Environment,
    [switch] $PlanOnly,
    [switch] $Destroy,
    [switch] $AutoApprove
)

$ErrorActionPreference = 'Stop'
$envDir = Join-Path $PSScriptRoot "envs\$Environment"
$backendConfig = Join-Path $PSScriptRoot 'envs\backend.hcl'
$script:applied = $false

function Find-Tool([string] $Name, [string[]] $Fallbacks) {
    $cmd = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    $path = $Fallbacks | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if (-not $path) { throw "$Name not found. Install it first (see README)." }
    return $path
}

function Invoke-Checked([string] $Exe, [string[]] $Arguments) {
    $ErrorActionPreference = 'Continue'
    & $Exe @Arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$(Split-Path $Exe -Leaf) $($Arguments[0]) failed (exit code $LASTEXITCODE)" }
}

# init, plan, then apply the saved plan once confirmed.
function Invoke-TerraformRun([string] $Dir, [string[]] $InitArgs, [switch] $Destroy) {
    Push-Location $Dir
    try {
        Invoke-Checked $terraform (@('init', '-input=false') + $InitArgs)

        $planArgs = @('plan', '-input=false', '-out=tfplan', '-detailed-exitcode')
        if ($Destroy) { $planArgs += '-destroy' }
        $ErrorActionPreference = 'Continue'
        & $terraform @planArgs | Out-Host
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        if ($code -eq 1) { throw 'terraform plan failed' }
        if ($code -eq 0 -or $PlanOnly) { return }   # 0 = nothing to change

        if (-not $AutoApprove) {
            $answer = Read-Host "Apply this plan to $(Split-Path $Dir -Leaf)? Type yes"
            if ($answer -ne 'yes') { throw 'Cancelled, nothing was changed.' }
        }
        Invoke-Checked $terraform @('apply', '-input=false', 'tfplan')
        $script:applied = $true
    }
    finally {
        Remove-Item tfplan -ErrorAction SilentlyContinue
        Pop-Location
    }
}

$terraform = Find-Tool 'terraform' @(
    "$env:LOCALAPPDATA\Microsoft\WinGet\Links\terraform.exe"
    (Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Hashicorp.Terraform_*\terraform.exe" -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
)
$aws = Find-Tool 'aws' @(
    "$env:LOCALAPPDATA\Programs\Amazon\AWSCLIV2\aws.exe"
    "$env:ProgramFiles\Amazon\AWSCLIV2\aws.exe"
)

# Sign in through the browser if there's no AWS session.
& { $ErrorActionPreference = 'Continue'; & $aws sts get-caller-identity *> $null }
if ($LASTEXITCODE -ne 0) {
    Start-Process -FilePath $aws -ArgumentList 'login', '--region', 'us-east-1' -NoNewWindow -Wait
    & { $ErrorActionPreference = 'Continue'; & $aws sts get-caller-identity *> $null }
    if ($LASTEXITCODE -ne 0) { throw 'AWS sign-in did not finish.' }
}

# First run on a fresh account: create the state bucket.
if (-not (Test-Path $backendConfig)) {
    if ($PlanOnly -or $Destroy) { throw 'No state bucket yet. Run .\deploy.ps1 dev once first.' }
    Write-Host 'No state bucket yet, running bootstrap first.'
    Invoke-TerraformRun (Join-Path $PSScriptRoot 'bootstrap') @()
}

Invoke-TerraformRun $envDir @('-reconfigure', "-backend-config=$backendConfig") -Destroy:$Destroy

if ($script:applied -and -not $Destroy) {
    Push-Location $envDir
    try {
        $distributionId = & $terraform output -raw cloudfront_distribution_id
        Invoke-Checked $aws @('cloudfront', 'create-invalidation', '--distribution-id', $distributionId, '--paths', '/*', '--query', 'Invalidation.Id', '--output', 'text')
        Write-Host "`n$Environment is live: $(& $terraform output -raw website_url)"
    }
    finally { Pop-Location }
}
