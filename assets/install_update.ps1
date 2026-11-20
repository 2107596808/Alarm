param(
    [Parameter(Mandatory = $true)][string]$Archive,
    [Parameter(Mandatory = $true)][string]$Executable,
    [Parameter(Mandatory = $true)][int]$AppProcessId
)

$ErrorActionPreference = 'Stop'
$installDir = [IO.Path]::GetDirectoryName($Executable)
$downloadDir = [IO.Path]::GetDirectoryName($Archive)
$appName = [IO.Path]::GetFileName($Executable)
$workDir = Join-Path $installDir ('.study-alarm-update-' + [Guid]::NewGuid().ToString('N'))
$stage = Join-Path $workDir 'new'
$backup = Join-Path $workDir 'old'
$removed = [Collections.Generic.List[string]]::new()
$installed = [Collections.Generic.List[string]]::new()
$lock = $null
$appExited = $false
$keepBackup = $false

try {
    $parent = Get-Process -Id $AppProcessId -ErrorAction SilentlyContinue
    if ($parent -and !$parent.WaitForExit(60000)) {
        throw '学习台未能及时退出。'
    }
    $appExited = $true
    $lock = [IO.FileStream]::new((Join-Path $installDir '.study-alarm-update.lock'),
        [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None,
        4096, [IO.FileOptions]::DeleteOnClose)
    $running = Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($Executable)) -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $Executable }
    if ($running) {
        $appExited = $false
        throw '请先关闭其他正在运行的学习台窗口。'
    }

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
    foreach ($entry in $entries) {
        $target = Join-Path $installDir $entry.Name
        if (Test-Path -LiteralPath $target) {
            Move-Item -LiteralPath $target -Destination $backup
            $removed.Add($entry.Name)
        }
        Move-Item -LiteralPath $entry.FullName -Destination $target
        $installed.Add($entry.Name)
    }
    Start-Process -FilePath $Executable -WorkingDirectory $installDir
} catch {
    $failure = $_.Exception.Message
    try {
        for ($i = $installed.Count - 1; $i -ge 0; $i--) {
            Move-Item -LiteralPath (Join-Path $installDir $installed[$i]) -Destination $stage
        }
        for ($i = $removed.Count - 1; $i -ge 0; $i--) {
            Move-Item -LiteralPath (Join-Path $backup $removed[$i]) -Destination $installDir
        }
        if ($appExited -and $lock -and (Test-Path -LiteralPath $Executable)) {
            Start-Process -FilePath $Executable -WorkingDirectory $installDir
        }
    } catch {
        $keepBackup = $true
        $failure += [Environment]::NewLine + "恢复旧文件失败。备份目录：$backup"
    }
    $popup = New-Object -ComObject WScript.Shell
    [void]$popup.Popup($failure, 0, '学习台更新失败', 16)
    exit 1
} finally {
    if ($lock) { $lock.Dispose() }
    if (!$keepBackup -and (Test-Path -LiteralPath $workDir)) {
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $downloadDir -Recurse -Force -ErrorAction SilentlyContinue
}
