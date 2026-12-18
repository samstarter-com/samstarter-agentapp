[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$BaseAddress,

    [string]$OutputPath = '',

    [string]$WixTargetsPath = '',

    [string]$WixCATargetsPath = '',

    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$baseUri = $null
if (-not [Uri]::TryCreate($BaseAddress, [UriKind]::Absolute, [ref]$baseUri)) {
    throw 'BaseAddress must be an absolute http or https URL ending in /agent/api.'
}
if ($baseUri.Scheme -notin @('http', 'https') -or $baseUri.Query -or $baseUri.Fragment) {
    throw 'BaseAddress must be an http or https URL without a query or fragment.'
}
$apiPath = $baseUri.AbsolutePath.TrimEnd('/')
if ($apiPath -notmatch '(?i)/agent/api$') {
    throw 'BaseAddress must end in /agent/api.'
}
$apiBaseAddress = $baseUri.GetLeftPart([UriPartial]::Authority) + $apiPath
$installerCheckAddress = "$apiBaseAddress/companies/check"

$repoRoot = $PSScriptRoot
$solutionPath = Join-Path $repoRoot 'samstarter-agentapp.sln'
$serviceProjectPath = Join-Path $repoRoot 'src\SWI.SoftStock.Client.WindowsService\SWI.SoftStock.Client.WindowsService.csproj'
$customActionsProjectPath = Join-Path $repoRoot 'src\SWI.SoftStock.Client.CustomActions\SWI.SoftStock.Client.CustomActions.csproj'
$setupProjectPath = Join-Path $repoRoot 'src\SWI.SoftStock.Client.WindowsServiceSetup\SWI.SoftStock.Client.WindowsServiceSetup.wixproj'
$serviceOutputConfig = Join-Path $repoRoot 'src\SWI.SoftStock.Client.WindowsService\bin\Debug\samstarterservice.exe.config'
$setupOutputMsi = Join-Path $repoRoot 'src\SWI.SoftStock.Client.WindowsServiceSetup\bin\Debug\setup.msi'

$msbuildCommand = Get-Command MSBuild.exe -ErrorAction SilentlyContinue
if (-not $msbuildCommand) {
    throw 'Visual Studio MSBuild was not found. Install Visual Studio Build Tools with the .NET desktop build tools.'
}
$msbuildPath = $msbuildCommand.Source

$programFilesX86 = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFilesX86)
$frameworkReferenceRoot = Join-Path $programFilesX86 'Reference Assemblies\Microsoft\Framework\.NETFramework'
foreach ($framework in @('v4.0', 'v4.5')) {
    if (-not (Test-Path (Join-Path (Join-Path $frameworkReferenceRoot $framework) 'mscorlib.dll'))) {
        throw "Missing .NET Framework $framework targeting pack. Install the matching Developer/Targeting Pack using Visual Studio Installer, then rerun this script."
    }
}

if ([string]::IsNullOrWhiteSpace($WixTargetsPath)) {
    $WixTargetsPath = Join-Path $programFilesX86 'MSBuild\Microsoft\WiX\v3.x\Wix.targets'
}
if ([string]::IsNullOrWhiteSpace($WixCATargetsPath)) {
    $WixCATargetsPath = Join-Path $programFilesX86 'MSBuild\Microsoft\WiX\v3.x\Wix.CA.targets'
}
if (-not (Test-Path $WixTargetsPath) -or -not (Test-Path $WixCATargetsPath)) {
    throw 'WiX v3 MSBuild targets were not found. Install WiX Toolset v3.14 and provide -WixTargetsPath/-WixCATargetsPath if installed in a custom location.'
}

if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $repoRoot 'artifacts\SamStarterAgent.msi'
}
$OutputPath = [IO.Path]::GetFullPath($OutputPath)
if ((Test-Path $OutputPath) -and -not $Force) {
    throw "Output already exists: $OutputPath. Pass -Force to replace it or choose another -OutputPath."
}

$assemblyInfoProjects = @(
    'src\SWI.SoftStock.Common.ServiceModel',
    'src\SWI.SoftStock.Common.Attributes',
    'src\SWI.SoftStock.Client.WindowsService',
    'src\SWI.SoftStock.Client.Common',
    'src\SWI.SoftStock.Client.Readers',
    'src\SWI.SoftStock.Client.Writers',
    'src\SWI.SoftStock.Client.ProcessWatchers',
    'src\SWI.SoftStock.Client.Repositories',
    'src\SWI.SoftStock.Client.CustomActions',
    'src\SWI.SoftStock.Common.Dto',
    'src\SWI.SoftStock.ServerApps.ServiceContracts'
)
$generatedAssemblyInfoFiles = [System.Collections.Generic.List[string]]::new()
$generatedDirectories = [System.Collections.Generic.List[string]]::new()
$previousCheckAddress = $env:SAMSTARTER_AGENT_INSTALLER_CHECK_URL

function Invoke-MSBuild {
    param([string[]]$Arguments)

    & $msbuildPath @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "MSBuild failed with exit code $LASTEXITCODE."
    }
}

try {
    foreach ($projectDirectory in $assemblyInfoProjects) {
        $propertiesDirectory = Join-Path (Join-Path $repoRoot $projectDirectory) 'Properties'
        $assemblyInfoPath = Join-Path $propertiesDirectory 'AssemblyInfo.cs'
        if (-not (Test-Path $assemblyInfoPath)) {
            if (-not (Test-Path $propertiesDirectory)) {
                [void][IO.Directory]::CreateDirectory($propertiesDirectory)
                $generatedDirectories.Add($propertiesDirectory)
            }

            $assemblyTitle = Split-Path (Join-Path $repoRoot $projectDirectory) -Leaf
            $assemblyInfo = @"
using System.Reflection;
using System.Runtime.InteropServices;

[assembly: AssemblyTitle("$assemblyTitle")]
[assembly: AssemblyCompany("SWI")]
[assembly: AssemblyProduct("SamStarter")]
[assembly: ComVisible(false)]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]
"@
            [IO.File]::WriteAllText($assemblyInfoPath, $assemblyInfo, [Text.UTF8Encoding]::new($false))
            $generatedAssemblyInfoFiles.Add($assemblyInfoPath)
        }
    }

    $env:SAMSTARTER_AGENT_INSTALLER_CHECK_URL = $installerCheckAddress

    Invoke-MSBuild @(
        $solutionPath,
        '/t:Restore',
        '/p:RestorePackagesConfig=true',
        '/p:RestoreIgnoreFailedSources=true',
        '/v:minimal'
    )

    foreach ($target in @(
        'SWI.SoftStock.Client.WindowsService:Build',
        'SWI.SoftStock.Client.CustomActions:Build'
    )) {
        Invoke-MSBuild @(
            $solutionPath,
            "/t:$target",
            '/p:Configuration=Debug',
            '/p:Platform=Mixed Platforms',
            "/p:WixTargetsPath=$WixTargetsPath",
            "/p:WixCATargetsPath=$WixCATargetsPath",
            '/v:minimal'
        )
    }

    if (-not (Test-Path $serviceOutputConfig)) {
        throw "Built service config not found: $serviceOutputConfig"
    }
    $serviceConfig = [Xml.XmlDocument]::new()
    $serviceConfig.PreserveWhitespace = $true
    $serviceConfig.Load($serviceOutputConfig)
    $baseAddressNode = $serviceConfig.SelectSingleNode('/configuration/appSettings/add[@key="BaseAddress"]')
    if (-not $baseAddressNode) {
        throw "BaseAddress app setting not found in $serviceOutputConfig"
    }
    $baseAddressNode.SetAttribute('value', $apiBaseAddress)
    $serviceConfig.Save($serviceOutputConfig)

    Invoke-MSBuild @(
        $setupProjectPath,
        '/t:Build',
        '/p:Configuration=Debug',
        '/p:Platform=x86',
        "/p:WixTargetsPath=$WixTargetsPath",
        "/p:WixCATargetsPath=$WixCATargetsPath",
        '/p:SignOutput=false',
        '/v:minimal'
    )

    if (-not (Test-Path $setupOutputMsi)) {
        throw "WiX did not produce the expected MSI: $setupOutputMsi"
    }

    [void][IO.Directory]::CreateDirectory((Split-Path $OutputPath -Parent))
    Copy-Item -LiteralPath $setupOutputMsi -Destination $OutputPath -Force:$Force
    Write-Output "MSI created: $OutputPath"
    Write-Output "Service API base: $apiBaseAddress"
    Write-Output "Installer company-check endpoint: $installerCheckAddress"
}
finally {
    if ($null -eq $previousCheckAddress) {
        Remove-Item Env:SAMSTARTER_AGENT_INSTALLER_CHECK_URL -ErrorAction SilentlyContinue
    }
    else {
        $env:SAMSTARTER_AGENT_INSTALLER_CHECK_URL = $previousCheckAddress
    }

    foreach ($assemblyInfoPath in $generatedAssemblyInfoFiles) {
        Remove-Item -LiteralPath $assemblyInfoPath -Force -ErrorAction SilentlyContinue
    }
    foreach ($directory in $generatedDirectories) {
        Remove-Item -LiteralPath $directory -Force -ErrorAction SilentlyContinue
    }
}