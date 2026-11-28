param(
    [switch]$CompileOnly,
    [string]$ExpectedMagic,
    [string]$ExpectedWorkloadSha256,
    [string]$ExpectedScriptSha256,
    [string]$RunIdentity,
    [string]$DevicePath,
    [string]$InputPath,
    [string]$ExpectedInputSha256,
    [string]$TracePath
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$utf8 = [System.Text.UTF8Encoding]::new($false, $true)

function Read-BoundFile([string]$Path, [string]$Expected) {
    if ($Expected -cnotmatch '^[0-9a-f]{64}$') { throw "Invalid SHA-256 binding for $Path" }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $actual = ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant()
        if ($actual -cne $Expected) { throw "SHA-256 mismatch for $Path" }
    } finally { $sha.Dispose() }
    return ,$bytes
}

try {
    $null = Read-BoundFile $PSCommandPath $ExpectedScriptSha256
    $source = Read-BoundFile ([IO.Path]::Combine($PSScriptRoot, 'Workload.cs')) $ExpectedWorkloadSha256
    Add-Type -TypeDefinition ($utf8.GetString($source)) `
        -ReferencedAssemblies 'System.dll','System.Core.dll','System.Web.Extensions.dll'
    if ($CompileOnly) {
        [Console]::WriteLine('{"compile_only":true,"passed":true,"hardware_access":false}')
        exit 0
    }
    if (-not $RunIdentity -or -not $TracePath) { throw 'Missing run identity or trace path' }
    if ([IO.File]::Exists($TracePath)) { throw "Refusing to overwrite $TracePath" }
    $inputBytes = Read-BoundFile $InputPath $ExpectedInputSha256
    $json = [HammerV4Workload]::Run($DevicePath, $ExpectedMagic, $RunIdentity,
                                  $ExpectedInputSha256, $utf8.GetString($inputBytes))
    $stream = [IO.File]::Open($TracePath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $bytes = $utf8.GetBytes($json)
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
    $stdout = [Console]::OpenStandardOutput()
    $stdout.Write($bytes, 0, $bytes.Length)
    $stdout.Flush()
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.ToString())
    exit 1
}
