param(
    [Parameter(Mandatory = $true)][string]$Archive,
    [Parameter(Mandatory = $true)][string]$Executable,
    [Parameter(Mandatory = $true)][int]$AppProcessId,
    [string]$LogPath,
    [string]$ReadyPath
)

$ErrorActionPreference = 'Stop'
$Executable = [IO.Path]::GetFullPath($Executable)
$Archive = [IO.Path]::GetFullPath($Archive)
$installDir = [IO.Path]::GetDirectoryName($Executable)
$downloadDir = [IO.Path]::GetDirectoryName($Archive)
$appName = [IO.Path]::GetFileName($Executable)
$workDir = Join-Path $installDir ('.study-alarm-update-' + [Guid]::NewGuid().ToString('N'))
if (!$LogPath) { $LogPath = Join-Path $installDir 'windows-update.log' }
$stage = Join-Path $workDir 'new'
$backup = Join-Path $workDir 'old'
$removed = [Collections.Generic.List[string]]::new()
$installed = [Collections.Generic.List[string]]::new()
$lock = $null
$appExited = $false
$keepBackup = $false

function Write-UpdateLog([string]$Message) {
    try {
        [IO.File]::AppendAllText($LogPath, "$(Get-Date -Format o) $Message$([Environment]::NewLine)")
    } catch {
        [Console]::Error.WriteLine($_.Exception.Message)
    }
}

try {
    Write-UpdateLog "Preparing update for $Executable"
    $parent = Get-Process -Id $AppProcessId -ErrorAction SilentlyContinue
    if ($parent) { $null = $parent.Handle }
    $lock = [IO.FileStream]::new((Join-Path $installDir '.study-alarm-update.lock'),
        [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None,
        4096, [IO.FileOptions]::DeleteOnClose)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [void][IO.Directory]::CreateDirectory($backup)
    [IO.Compression.ZipFile]::ExtractToDirectory($Archive, $stage)
    if (!(Test-Path -LiteralPath (Join-Path $stage $appName) -PathType Leaf) -or
        !(Test-Path -LiteralPath (Join-Path $stage 'flutter_windows.dll') -PathType Leaf) -or
        !(Test-Path -LiteralPath (Join-Path $stage 'data') -PathType Container)) {
        throw 'ZIP 缺少学习台运行文件。'
    }
    # Switch the executable last, after the data and DLLs are in place.
    $entries = @(Get-ChildItem -LiteralPath $stage -Force | Sort-Object { $_.Name -eq $appName })
    foreach ($entry in $entries) {
        $allowed = if ($entry.PSIsContainer) { $entry.Name -eq 'data' } else {
            $entry.Name -eq $appName -or $entry.Extension -eq '.dll'
        }
        if (!$allowed) { throw 'ZIP 中有无法识别的程序文件。' }
    }

    Write-UpdateLog 'Package prepared. Waiting for the application to exit.'
    if ($ReadyPath) { [IO.File]::WriteAllText($ReadyPath, 'ready') }
    if ($parent -and !$parent.WaitForExit(60000)) {
        throw '学习台未能及时退出。'
    }
    $running = Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($Executable)) -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $Executable }
    if ($running) { throw '请先关闭其他正在运行的学习台窗口。' }
    $appExited = $true
    Write-UpdateLog 'Replacing application files.'
    foreach ($entry in $entries) {
        $target = Join-Path $installDir $entry.Name
        if (Test-Path -LiteralPath $target) {
            Move-Item -LiteralPath $target -Destination $backup
            $removed.Add($entry.Name)
        }
        Move-Item -LiteralPath $entry.FullName -Destination $target
        $installed.Add($entry.Name)
    }
    $replacement = Start-Process -FilePath $Executable -WorkingDirectory $installDir -PassThru
    if ($replacement.WaitForExit(2500) -and $replacement.ExitCode -ne 0) {
        throw "新版本启动失败（$($replacement.ExitCode)）。"
    }
    Write-UpdateLog 'Update installed.'
} catch {
    $failure = $_.Exception.Message
    Write-UpdateLog "Update failed: $failure"
    try {
        for ($i = $installed.Count - 1; $i -ge 0; $i--) {
            Move-Item -LiteralPath (Join-Path $installDir $installed[$i]) -Destination $stage
        }
        for ($i = $removed.Count - 1; $i -ge 0; $i--) {
            Move-Item -LiteralPath (Join-Path $backup $removed[$i]) -Destination $installDir
        }
        if ($appExited -and $lock -and (Test-Path -LiteralPath $Executable)) {
            Start-Process -FilePath $Executable -WorkingDirectory $installDir
            Write-UpdateLog 'Previous version restored.'
        }
    } catch {
        $keepBackup = $true
        $failure += [Environment]::NewLine + "恢复旧文件失败。备份目录：$backup"
        Write-UpdateLog $failure
    }
    if ($appExited -or !$ReadyPath -or (Test-Path -LiteralPath $ReadyPath)) {
        try {
            $popup = New-Object -ComObject WScript.Shell
            [void]$popup.Popup($failure + [Environment]::NewLine + $LogPath, 15, '学习台更新失败', 16)
        } catch {}
    }
    exit 1
} finally {
    if ($lock) { $lock.Dispose() }
    if (!$keepBackup -and (Test-Path -LiteralPath $workDir)) {
        $resolvedWorkDir = (Resolve-Path -LiteralPath $workDir).ProviderPath
        if ($resolvedWorkDir -eq $workDir -and [IO.Path]::GetDirectoryName($resolvedWorkDir) -eq $installDir) {
            Remove-Item -LiteralPath $resolvedWorkDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    if ($appExited) {
        $updatesDir = [IO.Path]::GetDirectoryName($downloadDir)
        if ([IO.Path]::GetFileName($updatesDir) -eq 'study-alarm-updates' -and
            [IO.Path]::GetFileName($downloadDir) -like 'update-*') {
            foreach ($tempFile in @($Archive, $ReadyPath, $PSCommandPath)) {
                if ($tempFile -and [IO.Path]::GetDirectoryName($tempFile) -eq $downloadDir) {
                    Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
                }
            }
            if (!(Get-ChildItem -LiteralPath $downloadDir -Force)) {
                [IO.Directory]::Delete($downloadDir)
            }
        }
    }
}
