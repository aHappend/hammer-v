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
$encoding = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $encoding
$sha = [Security.Cryptography.SHA256]::Create()
try {
    $scriptBytes = [IO.File]::ReadAllBytes($PSCommandPath)
    if ([BitConverter]::ToString($sha.ComputeHash($scriptBytes)).Replace('-', '').ToLowerInvariant() -cne $ExpectedScriptSha256) {
        throw 'Business script SHA-256 mismatch'
    }
    $workloadBytes = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'Workload.cs'))
    if ([BitConverter]::ToString($sha.ComputeHash($workloadBytes)).Replace('-', '').ToLowerInvariant() -cne $ExpectedWorkloadSha256) {
        throw 'Workload companion SHA-256 mismatch'
    }
} finally {
    $sha.Dispose()
}

Add-Type -TypeDefinition ($encoding.GetString($workloadBytes)) -ReferencedAssemblies 'System.dll','System.Core.dll','System.Web.Extensions.dll'
if ($CompileOnly) {
    [Console]::Write('{"compile_only":true,"passed":true,"hardware_access":false}')
    exit 0
}

$trace = [HammerBoard.Workload]::Execute($ExpectedMagic, $RunIdentity, $DevicePath, $InputPath, $ExpectedInputSha256)
$bytes = $encoding.GetBytes($trace)
$file = [IO.File]::Open($TracePath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
try {
    $file.Write($bytes, 0, $bytes.Length)
    $file.Flush($true)
} finally {
    $file.Dispose()
}
[Console]::Write($trace)
