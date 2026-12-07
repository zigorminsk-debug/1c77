[CmdletBinding()]
param(
    [Parameter(Mandatory=$true, Position=0)]
    [string]$Source,
    [Parameter(Mandatory=$true, Position=1)]
    [string]$Destination
)

$ErrorActionPreference = 'Stop'

# This is a preservation/capture helper, NOT a decryptor. It never terminates 1C,
# modifies the source, or attempts to repair the database.
$sourcePath = (Resolve-Path -LiteralPath $Source).Path
$destPath = [IO.Path]::GetFullPath($Destination)
if ($destPath.StartsWith($sourcePath, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Destination must be outside the source database directory.'
}
if (-not (Test-Path -LiteralPath $destPath)) {
    New-Item -ItemType Directory -Path $destPath -Force | Out-Null
}
$destPath = (Resolve-Path -LiteralPath $destPath).Path
if ($destPath.StartsWith($sourcePath, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Destination must be outside the source database directory.'
}

$reportPath = Join-Path $destPath 'capture-report.txt'
$started = Get-Date
$processes = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '1cv|1c|v7' } | Select-Object ProcessName, Id, StartTime)
@("1C live capture report", "Started: $($started.ToString('o'))", "Source: $sourcePath", "Destination: $destPath", "Matching running processes (informational only):", ($processes | Format-Table -AutoSize | Out-String), "") | Set-Content -LiteralPath $reportPath -Encoding UTF8

Write-Host 'Keeping the source untouched; the 1C process will NOT be stopped.' -ForegroundColor Cyan
Write-Host 'Copying files now. This is a best-effort, potentially non-transactional copy.' -ForegroundColor Yellow
$log = Join-Path $destPath 'robocopy.log'
# /E includes all subdirectories; /R:0 avoids repeatedly stressing a live/locked source.
# Exit codes 0-7 are successful/partial robocopy results; >=8 indicates failure.
& robocopy $sourcePath $destPath /E /COPY:DAT /DCOPY:DAT /R:0 /W:0 /XJ /TEE /LOG:$log
$copyCode = $LASTEXITCODE
Add-Content -LiteralPath $reportPath -Value "Robocopy exit code: $copyCode (8 or greater indicates a copy failure)."

# Inventory the destination for later forensic comparison; do not hash the live source twice.
Get-ChildItem -LiteralPath $destPath -File -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -ne $reportPath -and $_.FullName -ne $log } |
    ForEach-Object {
        try { Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256 } catch { }
    } | Select-Object Path, Hash | Export-Csv -LiteralPath (Join-Path $destPath 'sha256.csv') -NoTypeInformation -Encoding UTF8

Add-Content -LiteralPath $reportPath -Value "Finished: $((Get-Date).ToString('o'))"
if ($copyCode -ge 8) {
    Write-Error "Robocopy reported an error (code $copyCode). Review $log and the report; source was not changed."
}
Write-Host "Capture completed. Review $destPath and its capture-report.txt / robocopy.log." -ForegroundColor Green
Write-Host 'Do not treat this as a consistent database backup: keep the original machine powered on and contact a 1C/database recovery specialist.' -ForegroundColor Yellow
