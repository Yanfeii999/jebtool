[CmdletBinding()]
param([ValidateSet('win-x64')][string]$Runtime='win-x64')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if (!(Get-Command rc.exe -ErrorAction SilentlyContinue)){
    $rc=Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin\*\x64\rc.exe' | Sort-Object FullName -Descending | Select-Object -First 1
    if (!$rc){throw 'Windows SDK rc.exe is required to build.'}
    $env:Path=$rc.DirectoryName+';'+$env:Path
}
cargo build --release --locked --manifest-path (Join-Path $root 'native\Cargo.toml')
if ($LASTEXITCODE -ne 0){throw "Rust build failed ($LASTEXITCODE)"}
$project=Join-Path $root 'src\RemoteApp.Client\RemoteApp.Client.csproj'
$out=Join-Path $root 'artifacts\Jebtool'
dotnet publish $project -c Release -r $Runtime --self-contained true -p:BundleManager=true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o $out
if ($LASTEXITCODE -ne 0){throw "dotnet publish failed ($LASTEXITCODE)"}
$exe=Join-Path $out 'Jebtool.exe'
if (!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Missing Jebtool.exe'}
if (@(Get-ChildItem -LiteralPath $out -File).Count -ne 1){throw 'Unexpected extra files in artifacts\RemoteApp. Use an empty output folder.'}
Get-Item -LiteralPath $exe | Select-Object FullName,Length
Write-Host ('SHA256  '+(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash)
