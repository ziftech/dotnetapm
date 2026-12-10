# Pack Contoso.Observability* to ./artifacts and prove clean samples weave with zero tracing source.
# Run from repo root on a machine with MSBuild + nuget.exe (lab VM or CI windows-latest).
param(
  [string]$Configuration = 'Release',
  [string]$ArtifactsDir = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path "$root\Contoso.Shipments.sln")) { throw "Run from repo with Contoso.Shipments.sln (root=$root)" }
if (-not $ArtifactsDir) { $ArtifactsDir = Join-Path $root 'artifacts' }

$nuget = Join-Path $root 'nuget.exe'
# Lab image ships an old nuget.exe that rejects modern nuspec schema — prefer a cached modern binary.
$bootstrapCandidates = @(
  'C:\lab\nuget-latest.exe',
  (Join-Path $env:TEMP 'nuget-latest-6.11.1.exe')
)
$bootstrap = $bootstrapCandidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $bootstrap) {
  $bootstrap = Join-Path $env:TEMP 'nuget-latest-6.11.1.exe'
  New-Item -ItemType Directory -Force -Path (Split-Path $bootstrap) | Out-Null
  Invoke-WebRequest 'https://dist.nuget.org/win-x86-commandline/v6.11.1/nuget.exe' -OutFile $bootstrap -UseBasicParsing
}
Copy-Item $bootstrap $nuget -Force


$msbuild = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\MSBuild.exe' 2>$null | Select-Object -First 1
if (-not $msbuild) {
  $msbuild = @(
    "${env:ProgramFiles}\Microsoft Visual Studio\2022\BuildTools\MSBuild\Current\Bin\MSBuild.exe",
    "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\BuildTools\MSBuild\Current\Bin\MSBuild.exe"
  ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $msbuild) { throw 'MSBuild not found' }

Write-Output "Root=$root"
Write-Output "MSBuild=$msbuild"
Write-Output "NuGet=$nuget"

# Ensure packages restored for observability projects
& $nuget restore "$root\Contoso.Shipments.sln" -NonInteractive | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'nuget restore failed' }

$obsProjects = @(
  "$root\src\Contoso.Observability\Contoso.Observability.csproj",
  "$root\src\Contoso.Observability.Web\Contoso.Observability.Web.csproj",
  "$root\src\Contoso.Observability.Log4Net\Contoso.Observability.Log4Net.csproj",
  "$root\src\Contoso.Observability.NLog\Contoso.Observability.NLog.csproj"
)
foreach ($proj in $obsProjects) {
  Write-Output "Build $proj"
  & $msbuild $proj /p:Configuration=$Configuration /p:Platform=AnyCPU /v:m
  if ($LASTEXITCODE -ne 0) { throw "msbuild failed for $proj" }
}

$net8Proj = "$root\src\Contoso.Observability.Net8\Contoso.Observability.Net8.csproj"
Write-Output "Build $net8Proj"
& dotnet build $net8Proj -c $Configuration
if ($LASTEXITCODE -ne 0) { throw "dotnet build failed for $net8Proj" }

New-Item -ItemType Directory -Force -Path $ArtifactsDir | Out-Null
Get-ChildItem $ArtifactsDir -Filter '*.nupkg' -ErrorAction SilentlyContinue | Remove-Item -Force

$nuspecs = @(
  "$root\packaging\Contoso.Observability\Contoso.Observability.nuspec",
  "$root\packaging\Contoso.Observability.Web\Contoso.Observability.Web.nuspec",
  "$root\packaging\Contoso.Observability.Log4Net\Contoso.Observability.Log4Net.nuspec",
  "$root\packaging\Contoso.Observability.NLog\Contoso.Observability.NLog.nuspec"
)
foreach ($spec in $nuspecs) {
  Write-Output "Pack $spec"
  Push-Location (Split-Path $spec)
  try {
    & $nuget pack (Split-Path $spec -Leaf) -OutputDirectory $ArtifactsDir -NonInteractive
  } finally {
    Pop-Location
  }
  if ($LASTEXITCODE -ne 0) { throw "nuget pack failed for $spec" }
}

$pkgs = Get-ChildItem $ArtifactsDir -Filter '*.nupkg'
if ($pkgs.Count -lt 4) { throw "Expected >=4 nupkgs in $ArtifactsDir, found $($pkgs.Count)" }
Write-Output "Packed:`n$($pkgs.Name -join "`n")"

Add-Type -AssemblyName System.IO.Compression.FileSystem
$obsPkg = Join-Path $ArtifactsDir 'Contoso.Observability.1.1.0.nupkg'
$zip = [IO.Compression.ZipFile]::OpenRead($obsPkg)
try {
  $entries = @($zip.Entries | ForEach-Object { $_.FullName })
  foreach ($e in @('lib/net462/Contoso.Observability.dll', 'lib/net8.0/Contoso.Observability.dll')) {
    if ($entries -notcontains $e) { throw "PACK_FAIL $e missing from $obsPkg" }
  }
} finally { $zip.Dispose() }
Write-Output 'PACK_LAYOUT_OK lib/net462 + lib/net8.0'

# Contoso.Observability package version (keep in sync with packaging/.../Contoso.Observability.nuspec).
$ContosoObsVer = '1.1.0'
# Drop cached copies so consumers get the new DLL/targets on every pack.
$globalPkgs = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $env:USERPROFILE '.nuget\packages' }
Get-ChildItem $globalPkgs -Directory -Filter 'contoso.observability*' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force

function Assert-Woven([string]$Dll, [string]$TypeName, [string[]]$MustHaveMethods, [string[]]$MustNotHaveMethods) {
  if (-not (Test-Path $Dll)) { throw "missing $Dll" }
  $bytes = [IO.File]::ReadAllBytes($Dll)
  $text = [Text.Encoding]::Unicode.GetString($bytes) + [Text.Encoding]::ASCII.GetString($bytes)
  $hasMba = $text.Contains('MethodBoundaryAspect') -or $text.Contains('MethodExecutionArgs')
  $hasOnEntry = $text.Contains('OnEntry')
  if (-not ($hasMba -and $hasOnEntry)) {
    throw "WEAVE_FAIL markers missing in $Dll (MBA=$hasMba OnEntry=$hasOnEntry)"
  }
  if (-not $text.Contains('Contoso.Observability.TraceAttribute') -and -not $text.Contains('TraceAttribute')) {
    # assembly attribute name is often present as UTF-16 metadata string
    Write-Output "  warn: TraceAttribute string not obvious in raw bytes (continuing with IL checks)"
  }

  # Resolve deps beside the DLL (bin) and avoid Add-Type lock conflicts across samples.
  $dir = Split-Path $Dll
  $prev = [AppDomain]::CurrentDomain.GetAssemblies() | ForEach-Object { try { $_.Location } catch { $null } }
  if ($prev -contains $Dll) {
    Write-Output "  (assembly already loaded; using reflection-only heuristics via markers)"
  } else {
    # .NET calls only, and removed in finally: a leftover scriptblock handler can be re-entered by
    # later assembly loads in this process (dotnet/msbuild steps below) and overflow the stack.
    $resolver = [ResolveEventHandler]{
      param($s, $e)
      $candidate = [IO.Path]::Combine($dir, $e.Name.Split(',')[0] + '.dll')
      if ([IO.File]::Exists($candidate)) { return [Reflection.Assembly]::LoadFrom($candidate) }
      return $null
    }.GetNewClosure()
    [AppDomain]::CurrentDomain.add_AssemblyResolve($resolver)
    try {
    $asm = [Reflection.Assembly]::LoadFrom($Dll)
    $type = $asm.GetType($TypeName)
    if (-not $type) { throw "type $TypeName not found in $Dll" }

    function script:Get-IlLen([Reflection.MethodBase]$mi) {
      if (-not $mi) { return -1 }
      $body = $mi.GetMethodBody()
      if (-not $body) { return -1 }
      return $body.GetILAsByteArray().Length
    }

    foreach ($name in $MustHaveMethods) {
      $mi = $type.GetMethod($name)
      $len = Get-IlLen $mi
      if ($len -lt 40) { throw "WEAVE_FAIL expected woven $TypeName.$name IL=$len (need >40) in $Dll" }
      Write-Output "  OK woven $TypeName.$name IL=$len"
    }

    foreach ($name in $MustNotHaveMethods) {
      $mi = $null
      if ($name -eq 'get_Value') {
        $prop = $type.GetProperty('Value')
        if ($prop) { $mi = $prop.GetGetMethod() }
      } elseif ($name -eq '.ctor') {
        $mi = $type.GetConstructor([Type]::EmptyTypes)
      } else {
        $mi = $type.GetMethod($name)
      }
      $len = Get-IlLen $mi
      if ($len -gt 80) { throw "WEAVE_FAIL expected NOT woven $TypeName.$name IL=$len in $Dll" }
      Write-Output "  OK not-woven $TypeName.$name IL=$len"
    }

    $attrs = @($asm.GetCustomAttributes($false) | ForEach-Object { $_.GetType().FullName })
    if (-not ($attrs | Where-Object { $_ -like '*TraceAttribute*' })) {
      throw "WEAVE_FAIL missing TraceAttribute assembly attribute on $Dll"
    }
    } finally {
      [AppDomain]::CurrentDomain.remove_AssemblyResolve($resolver)
    }
  }
  Write-Output "WEAVE_OK $Dll"
}

function Ensure-PackagesConfigRef([string]$ProjectDir, [string]$PackageId, [string]$Version, [string]$TargetFramework = 'net48') {
  $pc = Join-Path $ProjectDir 'packages.config'
  $xml = [xml](Get-Content $pc -Raw)
  $existing = $xml.packages.package | Where-Object { $_.id -eq $PackageId }
  if (-not $existing) {
    $node = $xml.CreateElement('package')
    $node.SetAttribute('id', $PackageId)
    $node.SetAttribute('version', $Version)
    $node.SetAttribute('targetFramework', $TargetFramework)
    $xml.packages.AppendChild($node) | Out-Null
    $xml.Save($pc)
  }
}

function Ensure-OldStyleImports([string]$CsprojPath, [string]$PackagesRoot) {
  # No mscorlib injection here: the package targets must handle VB projects that lack it (VS template default).
  $text = Get-Content $CsprojPath -Raw
  if ($text -match 'Contoso\.Observability\.props') { return }

  $importContosoProps = "  <Import Project=`"$PackagesRoot\Contoso.Observability.$ContosoObsVer\build\Contoso.Observability.props`" Condition=`"Exists('$PackagesRoot\Contoso.Observability.$ContosoObsVer\build\Contoso.Observability.props')`" />"
  $importMbaProps = "  <Import Project=`"$PackagesRoot\MethodBoundaryAspect.Fody.3.6.0\build\MethodBoundaryAspect.Fody.props`" Condition=`"Exists('$PackagesRoot\MethodBoundaryAspect.Fody.3.6.0\build\MethodBoundaryAspect.Fody.props')`" />"
  $importContosoTargets = "  <Import Project=`"$PackagesRoot\Contoso.Observability.$ContosoObsVer\build\Contoso.Observability.targets`" Condition=`"Exists('$PackagesRoot\Contoso.Observability.$ContosoObsVer\build\Contoso.Observability.targets')`" />"
  $importFody = "  <Import Project=`"$PackagesRoot\Fody.6.8.2\build\Fody.targets`" Condition=`"Exists('$PackagesRoot\Fody.6.8.2\build\Fody.targets')`" />"
  $projDir = Split-Path $CsprojPath
  $weavers = Join-Path $projDir 'FodyWeavers.xml'
  if (-not (Test-Path $weavers)) {
    @(
      '<?xml version="1.0" encoding="utf-8"?>',
      '<Weavers xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:noNamespaceSchemaLocation="FodyWeavers.xsd">',
      '  <MethodBoundaryAspect />',
      '</Weavers>'
    ) | Set-Content -Path $weavers -Encoding UTF8
  }
  $refs = @"
  <ItemGroup>
    <Reference Include="Contoso.Observability">
      <HintPath>$PackagesRoot\Contoso.Observability.$ContosoObsVer\lib\net462\Contoso.Observability.dll</HintPath>
      <Private>True</Private>
    </Reference>
    <Reference Include="MethodBoundaryAspect">
      <HintPath>$PackagesRoot\MethodBoundaryAspect.Fody.3.6.0\lib\net462\MethodBoundaryAspect.dll</HintPath>
      <Private>True</Private>
    </Reference>
    <Reference Include="Elastic.Apm">
      <HintPath>$PackagesRoot\Elastic.Apm.1.34.7\lib\net462\Elastic.Apm.dll</HintPath>
      <Private>True</Private>
    </Reference>
    <Reference Include="System.Diagnostics.DiagnosticSource">
      <HintPath>$PackagesRoot\System.Diagnostics.DiagnosticSource.8.0.1\lib\net462\System.Diagnostics.DiagnosticSource.dll</HintPath>
      <Private>True</Private>
    </Reference>
  </ItemGroup>
"@

  $earlyImports = "$importMbaProps`r`n$importContosoProps"
  if ($text -match 'Microsoft\.Common\.props') {
    $text = $text -replace '(<Import Project="\$\(MSBuildExtensionsPath\)\\\$\(MSBuildToolsVersion\)\\Microsoft\.Common\.props"[^/]*/>)', "`$1`r`n$earlyImports"
  } else {
    $text = $text -replace '(<Project[^>]*>)', "`$1`r`n$earlyImports"
  }

  if ($text -notmatch '</Project>') { throw "no </Project> in $CsprojPath" }
  $text = $text -replace '</Project>', "$refs`r`n$importFody`r`n$importContosoTargets`r`n</Project>"
  Set-Content -Path $CsprojPath -Value $text -Encoding UTF8
}

$feed = "$ArtifactsDir;https://api.nuget.org/v3/index.json"

# lib/net462 must hold assemblies built for <= 4.6.2, or 4.6.2 consumers drop the reference (MSB3274 → BC30002).
foreach ($proj in $obsProjects) {
  $name = [IO.Path]::GetFileNameWithoutExtension($proj)
  $dll = Join-Path (Split-Path $proj) "bin\$Configuration\$name.dll"
  $tfa = [Reflection.CustomAttributeData]::GetCustomAttributes([Reflection.Assembly]::ReflectionOnlyLoadFrom($dll)) |
    Where-Object { $_.AttributeType.Name -eq 'TargetFrameworkAttribute' } | ForEach-Object { $_.ConstructorArguments[0].Value }
  if ($tfa -ne '.NETFramework,Version=v4.6.2') { throw "TFM_FAIL $name.dll targets '$tfa' but ships in lib/net462" }
  Write-Output "TFM_OK $name.dll $tfa"
}

# Hosted runners and the lab VM may lack the 4.6.2 targeting pack; fall back to the restored reference-assemblies package.
$net462Args = @()
if (-not (Test-Path "${env:ProgramFiles(x86)}\Reference Assemblies\Microsoft\Framework\.NETFramework\v4.6.2\mscorlib.dll")) {
  $refPack = Join-Path $root 'packages\Microsoft.NETFramework.ReferenceAssemblies.net462.1.0.3\build\'
  if (-not (Test-Path "$refPack.NETFramework\v4.6.2\mscorlib.dll")) { throw "4.6.2 reference assemblies missing (expected restore of $refPack)" }
  $net462Args = @("/p:TargetFrameworkRootPath=$refPack")
}

# --- CleanCsLib (packages.config) ---
$csDir = Join-Path $root 'samples\CleanCsLib'
$csPkg = Join-Path $csDir 'packages'
if (Test-Path $csPkg) { Remove-Item $csPkg -Recurse -Force }
Remove-Item (Join-Path $csDir 'FodyWeavers.xml') -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $csPkg | Out-Null
Ensure-PackagesConfigRef $csDir 'Contoso.Observability' $ContosoObsVer
& $nuget install Contoso.Observability -Version $ContosoObsVer -OutputDirectory $csPkg -Source $feed -NonInteractive
if ($LASTEXITCODE -ne 0) { throw 'nuget install Contoso.Observability (CleanCsLib) failed' }
Ensure-OldStyleImports (Join-Path $csDir 'CleanCsLib.csproj') 'packages'
& $msbuild (Join-Path $csDir 'CleanCsLib.csproj') /p:Configuration=$Configuration /v:m
if ($LASTEXITCODE -ne 0) { throw 'CleanCsLib build failed' }
Assert-Woven (Join-Path $csDir "bin\$Configuration\CleanCsLib.dll") 'CleanCsLib.CleanService' @('Ping','PingAsync','Boom') @('get_Value','.ctor')

# --- CleanVbLib (packages.config) ---
$vbDir = Join-Path $root 'samples\CleanVbLib'
$vbPkg = Join-Path $vbDir 'packages'
if (Test-Path $vbPkg) { Remove-Item $vbPkg -Recurse -Force }
Remove-Item (Join-Path $vbDir 'FodyWeavers.xml') -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $vbPkg | Out-Null
Ensure-PackagesConfigRef $vbDir 'Contoso.Observability' $ContosoObsVer
& $nuget install Contoso.Observability -Version $ContosoObsVer -OutputDirectory $vbPkg -Source $feed -NonInteractive
if ($LASTEXITCODE -ne 0) { throw 'nuget install Contoso.Observability (CleanVbLib) failed' }
Ensure-OldStyleImports (Join-Path $vbDir 'CleanVbLib.vbproj') 'packages'
& $msbuild (Join-Path $vbDir 'CleanVbLib.vbproj') /p:Configuration=$Configuration /v:m
if ($LASTEXITCODE -ne 0) { throw 'CleanVbLib build failed' }
$genVb = Get-ChildItem $vbDir -Recurse -Filter 'ContosoTrace.g.vb' | Select-Object -First 1
if (-not $genVb) { throw 'ContosoTrace.g.vb not generated for CleanVbLib' }
$genVbText = Get-Content $genVb.FullName -Raw
if ($genVbText -notmatch 'Global\.Contoso\.Observability\.TraceAttribute') {
  throw "CleanVbLib ContosoTrace.g.vb must emit Global.Contoso.Observability.TraceAttribute to avoid System.Diagnostics.Trace (got:`n$genVbText)"
}
if ($genVbText -match '<Assembly:\s*Trace\(') {
  throw 'CleanVbLib ContosoTrace.g.vb still uses bare Trace (collides with System.Diagnostics.Trace under Imports System.Diagnostics)'
}
Assert-Woven (Join-Path $vbDir "bin\$Configuration\CleanVbLib.dll") 'CleanVbLib.CleanService' @('Ping','PingAsync','Boom') @('get_Value','.ctor')

# --- CleanVbLib462 (old-style VB, packages.config, .NET 4.6.2, VS-template references without mscorlib) ---
$vb462Dir = Join-Path $root 'samples\CleanVbLib462'
$vb462Pkg = Join-Path $vb462Dir 'packages'
if (Test-Path $vb462Pkg) { Remove-Item $vb462Pkg -Recurse -Force }
Remove-Item (Join-Path $vb462Dir 'FodyWeavers.xml') -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $vb462Pkg | Out-Null
Ensure-PackagesConfigRef $vb462Dir 'Contoso.Observability' $ContosoObsVer 'net462'
& $nuget install Contoso.Observability -Version $ContosoObsVer -OutputDirectory $vb462Pkg -Source $feed -Framework net462 -NonInteractive
if ($LASTEXITCODE -ne 0) { throw 'nuget install Contoso.Observability (CleanVbLib462) failed' }
$vb462Proj = Join-Path $vb462Dir 'CleanVbLib462.vbproj'
Ensure-OldStyleImports $vb462Proj 'packages'
if ((Get-Content $vb462Proj -Raw) -match 'Include="mscorlib"') { throw 'CleanVbLib462 must not reference mscorlib explicitly (proves the package adds it)' }
$vb462Log = & $msbuild $vb462Proj /p:Configuration=$Configuration /v:m @net462Args 2>&1
$vb462Log | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'CleanVbLib462 build failed' }
if ($vb462Log -match 'MSB3274') { throw 'CleanVbLib462: MSB3274 — a lib/net462 reference was built for a newer framework' }
Assert-Woven (Join-Path $vb462Dir "bin\$Configuration\CleanVbLib462.dll") 'CleanVbLib462.CleanService' @('Ping','PingAsync','Boom') @('get_Value','.ctor')

# --- CleanSdkLib (PackageReference) ---
$sdkDir = Join-Path $root 'samples\CleanSdkLib'
$sdkProj = Join-Path $sdkDir 'CleanSdkLib.csproj'
$nugetConfig = @"
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSources>
    <clear />
    <add key="artifacts" value="$ArtifactsDir" />
    <add key="nuget.org" value="https://api.nuget.org/v3/index.json" />
  </packageSources>
</configuration>
"@
Set-Content -Path (Join-Path $sdkDir 'nuget.config') -Value $nugetConfig -Encoding UTF8
Push-Location $sdkDir
try {
  & dotnet add package Contoso.Observability --version $ContosoObsVer --source $ArtifactsDir
  if ($LASTEXITCODE -ne 0) { throw 'dotnet add Contoso.Observability failed' }
  & dotnet build $sdkProj -c $Configuration
  if ($LASTEXITCODE -ne 0) { throw 'CleanSdkLib build failed' }
}
finally { Pop-Location }
$sdkDll = Get-ChildItem "$sdkDir\bin\$Configuration" -Recurse -Filter 'CleanSdkLib.dll' | Select-Object -First 1
if (-not $sdkDll) { throw 'CleanSdkLib.dll not found after build' }
Assert-Woven $sdkDll.FullName 'CleanSdkLib.CleanService' @('Ping','PingAsync','Boom') @('get_Value')

# --- CleanNet8App (net8.0 console, PackageReference): run it and check the spans it emits ---
$n8Dir = Join-Path $root 'samples\CleanNet8App'
Set-Content -Path (Join-Path $n8Dir 'nuget.config') -Value $nugetConfig -Encoding UTF8
Push-Location $n8Dir
try {
  & dotnet add package Contoso.Observability --version $ContosoObsVer --source $ArtifactsDir
  if ($LASTEXITCODE -ne 0) { throw 'dotnet add Contoso.Observability (CleanNet8App) failed' }
  & dotnet build -c $Configuration
  if ($LASTEXITCODE -ne 0) { throw 'CleanNet8App build failed' }
  $n8Out = & dotnet run -c $Configuration --no-build -- activity
  $n8Out | Out-Host
  if ($LASTEXITCODE -ne 0 -or -not ($n8Out -match 'NET8_OK')) { throw 'CleanNet8App: expected woven spans (NET8_OK)' }
  $env:Contoso__Trace__Enabled = 'false'
  try {
    $n8Off = & dotnet run -c $Configuration --no-build -- activity-disabled
  } finally { Remove-Item Env:\Contoso__Trace__Enabled -ErrorAction SilentlyContinue }
  $n8Off | Out-Host
  if ($LASTEXITCODE -ne 0 -or -not ($n8Off -match 'NET8_DISABLED_OK')) { throw 'CleanNet8App: Contoso__Trace__Enabled=false must suppress spans' }
}
finally { Pop-Location }

# --- Unsupported target: the package must stop with CONTOSO001, not BC30002 / CS0246 ---
$unsDir = Join-Path $env:TEMP 'contoso-unsupported-net6'
if (Test-Path $unsDir) { Remove-Item $unsDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $unsDir | Out-Null
@'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><TargetFramework>net6.0</TargetFramework><CheckEolTargetFramework>false</CheckEolTargetFramework></PropertyGroup>
</Project>
'@ | Set-Content -Path (Join-Path $unsDir 'Unsupported.csproj') -Encoding UTF8
'public class OrderService { public int Ping() => 1; }' | Set-Content -Path (Join-Path $unsDir 'OrderService.cs') -Encoding UTF8
Set-Content -Path (Join-Path $unsDir 'nuget.config') -Value $nugetConfig -Encoding UTF8
Push-Location $unsDir
try {
  & dotnet add package Contoso.Observability --version $ContosoObsVer --source $ArtifactsDir | Out-Null
  $unsOut = & dotnet build -c $Configuration 2>&1
  if ($LASTEXITCODE -eq 0) { throw 'net6.0 consumer built; expected CONTOSO001' }
  if (-not ($unsOut -match 'CONTOSO001')) { $unsOut | Out-Host; throw 'net6.0 consumer failed without CONTOSO001' }
  if ($unsOut -match 'CS0246') { throw 'net6.0 consumer still reached CS0246' }
  Write-Output 'UNSUPPORTED_TFM_OK net6.0 -> CONTOSO001'
}
finally { Pop-Location }

Write-Output 'PACK_AND_VERIFY_OK'
