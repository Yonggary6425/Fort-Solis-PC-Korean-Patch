# 포트 솔리스 (Fort Solis) 한글패치 적용기 - by Yonggary6425
# 원본 게임 파일에서 필요한 부분만 읽어, 차이 데이터(xdelta)로 패치 파일 3개를 만들어 Paks 폴더에 넣습니다.
# 게임의 원본 파일(pakchunk*, global.*)은 고치지 않습니다.
param([ValidateSet('apply','remove')][string]$Mode = 'apply', [string]$GameRoot = '')
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$data = Split-Path -Parent $MyInvocation.MyCommand.Path
$relPaks = 'Sycamore\Content\Paks'
$temp = $null

function Find-Root([string]$path) {
    $path = $path.Trim().Trim('"')
    if (-not $path) { return $null }
    if (Test-Path -LiteralPath $path -PathType Leaf) { $path = Split-Path -Parent $path }
    while ($path) {
        if (Test-Path -LiteralPath (Join-Path $path "$relPaks\pakchunk0-Windows.pak")) { return $path }
        $path = Split-Path -Parent $path
    }
    return $null
}

function Find-Steam {
    foreach ($key in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam') {
        $item = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        if (-not $item) { continue }
        foreach ($steam in @($item.SteamPath, $item.InstallPath)) {
            if (-not $steam) { continue }
            $libs = @($steam)
            $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
            if (Test-Path -LiteralPath $vdf) {
                $text = [IO.File]::ReadAllText($vdf)
                $libs += [regex]::Matches($text, '"path"\s+"([^"]+)"') | ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' }
            }
            foreach ($lib in $libs) {
                $root = Find-Root (Join-Path $lib 'steamapps\common\Fort Solis')
                if ($root) { return $root }
            }
        }
    }
    return $null
}

function Get-Sha([string]$path) {
    $stream = [IO.File]::OpenRead($path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') }
    finally { $sha.Dispose(); $stream.Dispose() }
}

function Write-Base($file, [string]$paks, [string]$target) {
    $buffer = New-Object byte[] 4194304
    $open = @{}
    $out = [IO.File]::Create($target)
    try {
        foreach ($range in $file.ranges) {
            $name, $offset, $left = $range.Split('|')
            $left = [long]$left
            if (-not $open.ContainsKey($name)) {
                $open[$name] = New-Object IO.FileStream((Join-Path $paks $name), [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            }
            $in = $open[$name]
            [void]$in.Seek([long]$offset, [IO.SeekOrigin]::Begin)
            while ($left -gt 0) {
                $n = $in.Read($buffer, 0, [int][Math]::Min($left, $buffer.Length))
                if ($n -le 0) { throw "게임 파일이 짧습니다: $name`n손대지 않은 원본이 아니거나 게임 버전이 다릅니다." }
                $out.Write($buffer, 0, $n)
                $left -= $n
            }
        }
    } finally {
        $out.Dispose()
        foreach ($s in $open.Values) { $s.Dispose() }
    }
}

try {
    $config = [IO.File]::ReadAllText((Join-Path $data 'config.json')) | ConvertFrom-Json
    Write-Host ''
    Write-Host "  포트 솔리스 (Fort Solis) 한글패치 v$($config.version)  - by Yonggary6425"
    Write-Host ''

    $root = $null
    if ($GameRoot) {
        $root = Find-Root $GameRoot
        if (-not $root) { throw "포트 솔리스 게임 폴더가 아닙니다: $GameRoot" }
    }
    if (-not $root) { $root = Find-Root $data }
    if (-not $root) { $root = Find-Steam }
    while (-not $root) {
        Write-Host 'Steam에서 게임을 찾지 못했습니다.'
        $answer = Read-Host '포트 솔리스 게임 폴더를 이 창에 끌어다 놓고 Enter를 누르세요 (그냥 Enter: 취소)'
        if (-not $answer) { throw '취소했습니다.' }
        $root = Find-Root $answer
    }
    $paks = Join-Path $root $relPaks
    Write-Host "게임 폴더: $root"

    if (Get-Process | Where-Object { $_.Name -match '^(fortsolis|sycamore)' }) { throw '게임이 켜져 있습니다. 완전히 종료한 뒤 다시 실행하세요.' }

    if ($Mode -eq 'remove') {
        $found = @($config.files | ForEach-Object { Join-Path $paks $_.name } | Where-Object { Test-Path -LiteralPath $_ })
        if (-not $found) { Write-Host '설치된 한글패치가 없습니다.'; exit 0 }
        foreach ($f in $found) { Remove-Item -LiteralPath $f -Force }
        Write-Host ''
        Write-Host '한글패치를 제거했습니다. 게임은 원본 상태입니다.' -ForegroundColor Green
        exit 0
    }

    $buildFile = Join-Path $root 'Sycamore\Config\build_data.txt'
    $build = if (Test-Path -LiteralPath $buildFile) { [IO.File]::ReadAllText($buildFile).Trim() } else { '(알 수 없음)' }
    if ($build -ne $config.build) { throw "이 패치가 지원하는 게임 버전이 아닙니다.`n  지원: $($config.build)`n  현재: $build" }

    $installed = $true
    foreach ($file in $config.files) {
        $p = Join-Path $paks $file.name
        if (-not (Test-Path -LiteralPath $p) -or (Get-Item -LiteralPath $p).Length -ne $file.size -or (Get-Sha $p) -ne $file.sha256) { $installed = $false; break }
    }
    if ($installed) { Write-Host '이미 최신 한글패치가 적용되어 있습니다.' -ForegroundColor Green; exit 0 }

    $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($root))
    if ($drive.AvailableFreeSpace -lt 1.5GB) { throw "디스크 여유 공간이 부족합니다. $($drive.Name) 드라이브에 1.5GB 이상이 필요합니다." }

    $temp = Join-Path $root '_hanpatch_temp'
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
    [void][IO.Directory]::CreateDirectory($temp)
    Copy-Item -LiteralPath (Join-Path $data 'xdelta3.exe') -Destination $temp

    $i = 0
    foreach ($file in $config.files) {
        $i++
        Write-Host "[$i/$($config.files.Count)] $($file.name) 만드는 중..."
        Copy-Item -LiteralPath (Join-Path $data "delta\$($file.delta)") -Destination $temp
        $arg = '-d -f'
        if ($file.ranges.Count) {
            $base = Join-Path $temp 'base.bin'
            Write-Base $file $paks $base
            if ((Get-Sha $base) -ne $file.baseSha256) { throw "게임 파일이 원본과 다릅니다.`nSteam에서 「게임 파일 무결성 검사」를 한 뒤 다시 실행하세요." }
            $arg += ' -B 536870912 -s base.bin'
        }
        $proc = New-Object Diagnostics.Process
        $proc.StartInfo.FileName = Join-Path $temp 'xdelta3.exe'
        $proc.StartInfo.Arguments = "$arg $($file.delta) out.$i"
        $proc.StartInfo.WorkingDirectory = $temp
        $proc.StartInfo.UseShellExecute = $false
        [void]$proc.Start(); $proc.WaitForExit()
        if ($proc.ExitCode -ne 0) { throw "패치 데이터를 만들지 못했습니다. (xdelta3 오류 $($proc.ExitCode))" }
        if ((Get-Sha (Join-Path $temp "out.$i")) -ne $file.sha256) { throw '만든 패치 파일의 검사값이 다릅니다. ZIP을 다시 받아 주세요.' }
        Remove-Item -LiteralPath (Join-Path $temp $file.delta)
    }
    Write-Host '검사를 마쳤습니다. 게임 폴더에 넣는 중...'
    $i = 0
    foreach ($file in $config.files) {
        $i++
        Move-Item -LiteralPath (Join-Path $temp "out.$i") -Destination (Join-Path $paks $file.name) -Force
    }
    Write-Host ''
    Write-Host '한글패치 적용 완료!' -ForegroundColor Green
    Write-Host '게임 설정에서 언어를 English (UK)로, 자막을 켬으로 맞춰 주세요.'
    $code = 0
} catch {
    Write-Host ''
    Write-Host "[오류] $($_.Exception.Message)" -ForegroundColor Red
    $code = 1
} finally {
    if ($temp -and (Test-Path -LiteralPath $temp)) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
}
exit $code
