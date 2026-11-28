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

function Confirm-Sha256([string]$Path, [string]$Expected) {
    if ($Expected -notmatch '\A[0-9a-fA-F]{64}\z' -or
        (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ine $Expected) {
        throw "SHA-256 mismatch for $Path"
    }
}

$source = Join-Path $PSScriptRoot 'Workload.cs'
Confirm-Sha256 $PSCommandPath $ExpectedScriptSha256
Confirm-Sha256 $source $ExpectedWorkloadSha256
Add-Type -TypeDefinition ([IO.File]::ReadAllText($source)) -Language CSharp
if ($CompileOnly) {
    [Console]::WriteLine('{"passed":true,"hardware_access":false,"workload_protocol":"softreg-readback/v1"}')
    exit 0
}

if (-not $RunIdentity -or -not $DevicePath -or -not $InputPath -or -not $TracePath) {
    throw 'Managed run identity, device, stimulus and trace paths are required'
}
Confirm-Sha256 $InputPath $ExpectedInputSha256
$payload = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($InputPath))
if ($payload.schema -ne 1 -or $payload.workload_protocol -cne 'softreg-readback/v1' -or $payload.runs.Count -ne 3) {
    throw 'Wrong staged experiment protocol or repetition count'
}

$kinds = @{
    integer_control_8 = 0; integer_control_128 = 0; multiply_divide_128 = 1; ddr_stream_copy_32 = 2
    pointer_gather_32 = 3; atomic_lock_8 = 4; multiply_divide_generated = 1
    rv64_lrsc_w_local = 5; rv64_amo_w_local = 6; rv64_clint_mret = 7; rv64_privilege_traps = 8
    rv64_halted_imem_fence_i = 9; rv64_local_dirty_conflicts = 10; rv64_ddr_sort_512 = 11
    rv64_ddr_gemm_16 = 12; rv64_ddr_pointer_chase_512 = 13; rv64_signed_divrem = 14
    rv64_unsigned_divrem = 15; rv64_predictor_thrash = 16
}

function Confirm-Fields($Object, [string[]]$Names) {
    $actual = @($Object.PSObject.Properties.Name)
    if ($actual.Count -ne $Names.Count) { throw 'Unexpected staged input fields' }
    foreach ($name in $Names) {
        if ($actual -cnotcontains $name) { throw "Missing staged input field: $name" }
    }
}

function Read-Stimulus($Inputs, [int]$Kind) {
    $fields = @('workload_id', 'size', 'program')
    [int[]]$dataOffsets = @()
    [string[]]$dataHex = @()
    [int[]]$readOffsets = @()
    [int[]]$readSizes = @()
    [int[]]$irqWindows = @()
    $patchOffset = -1
    $patchWord = $null
    if ($Kind -ge 5) { $fields += @('segments', 'readback') }
    if ($Kind -eq 7) { $fields += 'irq_pc_windows' }
    if ($Kind -eq 9) { $fields += 'patch' }
    Confirm-Fields $Inputs $fields
    if ($Inputs.workload_id -ne $Kind) { throw 'Staged program ID does not match vector' }
    if ($Kind -ge 5) {
        foreach ($segment in $Inputs.segments) {
            Confirm-Fields $segment @('offset', 'hex')
            $dataOffsets += [int]$segment.offset
            $dataHex += [string]$segment.hex
        }
        foreach ($range in $Inputs.readback) {
            Confirm-Fields $range @('offset', 'bytes')
            $readOffsets += [int]$range.offset
            $readSizes += [int]$range.bytes
        }
    }
    if ($Kind -eq 7) { $irqWindows = [int[]]$Inputs.irq_pc_windows }
    if ($Kind -eq 9) {
        if ($Inputs.patch.Count -ne 2) { throw 'Invalid patch description' }
        $patchOffset = [int]$Inputs.patch[0]
        $patchWord = [string]$Inputs.patch[1]
    }
    [HammerWorkload]::Prepare($Kind, [int]$Inputs.size, [string[]]$Inputs.program,
        $dataOffsets, $dataHex, $readOffsets, $readSizes, $patchOffset, $patchWord, $irqWindows)
}

Confirm-Fields $payload @('schema', 'workload_protocol', 'runs')
$prepared = @()
foreach ($run in $payload.runs) {
    Confirm-Fields $run @('vectors')
    if ($run.vectors.Count -ne $kinds.Count) { throw 'Incomplete managed vector set' }
    $rows = @()
    $ids = @{}
    foreach ($vector in $run.vectors) {
        Confirm-Fields $vector @('id', 'inputs')
        $id = [string]$vector.id
        if ($id -cnotin $kinds.Keys -or $ids.ContainsKey($id)) { throw "Unexpected or duplicate vector ID: $id" }
        $ids[$id] = $true
        $rows += @{ id = $id; kind = $kinds[$id]; stimulus = (Read-Stimulus $vector.inputs $kinds[$id]) }
    }
    $prepared += @{ vectors = $rows }
}

$runs = @()
$observations = @()
$comparisons = 0
$board = [HammerWorkload]::new($DevicePath, $ExpectedMagic)
try {
    foreach ($run in $prepared) {
        $rows = @()
        foreach ($vector in $run.vectors) {
            $warmup = $null
            if ($runs.Count -eq 0 -and $vector.kind -le 4) {
                $warmup = $board.Run($vector.stimulus)
            }
            $result = $board.Run($vector.stimulus)
            if ($null -ne $warmup -and $warmup.OutputHex -cne $result.OutputHex) {
                throw "Warm-up readback changed for $($vector.id)"
            }
            $transactions = @(
                foreach ($entry in $result.Transactions) {
                    [ordered]@{ Utc = $entry.Utc; Operation = $entry.Kind; Register = $entry.Register; ValueHex = $entry.ValueHex }
                }
            )
            $observations += $transactions[0]
            $row = [ordered]@{
                id = $vector.id; cycles = $result.Cycles; transactions = $transactions; output_hex = $result.OutputHex
                role_start_to_halt_cycles = $result.RoleCycleWindow
                start_to_halt_ns = $result.StartToHaltNs; mmio_call_ns = $result.MmioCallNs
                setup_ns = $result.SetupNs; readback_ns = $result.ReadbackNs; end_to_end_ns = $result.EndToEndNs
                mmio_reads = $result.Reads; mmio_writes = $result.Writes
                ddr_reads = $result.DdrReadCount; ddr_writes = $result.DdrWriteCount
                last_trap_hex = $result.LastTrap
            }
            if ($vector.kind -eq 7) {
                $raw = $result.InterruptObservations
                $row['interrupt'] = [ordered]@{
                    mtime_start_hex = $raw[0]; mtimecmp_hex = $raw[1]; timer_observed_mtime_hex = $raw[2]
                    timer_epc_hex = $raw[3]; software_epc_hex = $raw[4]; software_observed_mtime_hex = $raw[5]
                    restored_epc_hex = $raw[6]
                }
            }
            $rows += $row
            $comparisons++
        }
        $runs += [ordered]@{ vectors = $rows }
    }
    if ($comparisons -ne 57) { throw 'Incomplete physical readback campaign' }
    $report = [ordered]@{
        workload_protocol = 'softreg-readback/v1'; passed = $true; hardware_access = $true
        run_identity = $RunIdentity; device_path = $DevicePath; input_sha256 = $ExpectedInputSha256.ToLowerInvariant()
        expected_magic = $ExpectedMagic.ToLowerInvariant(); observed_magic = $board.ObservedMagic
        comparisons = $comparisons; mismatches = 0; observations = $observations; runs = $runs
        warmup_repetitions_per_legacy_vector = 1
        comparison_scope = 'Managed runtime compares all 57 physical readbacks to their bound independent expected bytes'
    }
} finally {
    $board.Dispose()
}
$json = ConvertTo-Json -InputObject $report -Depth 12 -Compress
$bytes = [Text.UTF8Encoding]::new($false).GetBytes($json)
$file = [IO.File]::Open($TracePath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
try { $file.Write($bytes, 0, $bytes.Length) } finally { $file.Dispose() }
[Console]::Write($json)
