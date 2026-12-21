# Windows PowerShell 5.1 / PowerShell 7
[CmdletBinding()]
param(
    [string] $Cue,
    [string] $OutputDirectory
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$game = 'Theme Park (Mega-CD RU Plus 1.1)'
$sourceHash = 'EEC7DE279356B1080673B0E4912359BBF3E85B7070ED1AD9DD38BE576FF7F613'
$patchHash = '8925959AC192A28D07DE1A8443019EE4732D53CD9EDB9349FACB898F87E8F7D7'
$targetHash = 'E1C49613FA285F9A4C909B31B25C9A97CE4E8F5B0CC9C6FC0D2AEFFC0CB497A4'
$patchPath = Join-Path $PSScriptRoot 'ThemePark-RU-Plus-1.1.bps'

function Get-DataHash($Data) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($sha.ComputeHash($Data)).Replace('-', '')
    } finally {
        $sha.Dispose()
    }
}

function Get-TrackHash([string] $File) {
    $stream = [IO.File]::OpenRead($File)
    try {
        return Get-DataHash $stream
    } finally {
        $stream.Dispose()
    }
}

# The SHA-256 check binds the decoder to this exact patch. It uses only
# SourceRead (leave bytes in place) and TargetRead (copy literal bytes).
function Invoke-ThemeParkPatch([byte[]] $Track, [byte[]] $Patch) {
    if ((Get-DataHash $Patch) -ne $patchHash) {
        throw 'Файл патча изменён или повреждён. Распакуйте архив заново.'
    }
    if ((Get-DataHash $Track) -ne $sourceHash) {
        throw 'Не подходит Track 01. Нужен оригинальный Theme Park (Europe) (En,Fr,De,Es), MODE1/2352.'
    }

    $cursor = 4
    $offset = 0
    $end = $Patch.Length - 12
    $header = @($Track.Length, $Track.Length, 0)
    $field = 0
    while ($cursor -lt $end) {
        $value = 0
        $shift = 1
        while ($true) {
            $octet = $Patch[$cursor++]
            $value += ($octet -band 127) * $shift
            if ($octet -band 128) { break }
            $shift *= 128
            $value += $shift
        }
        if ($field -lt 3) {
            if ($value -ne $header[$field++]) { throw 'Ошибка заголовка BPS.' }
            continue
        }
        $count = ($value -shr 2) + 1
        $action = $value -band 3
        if ($action -eq 1) {
            [Buffer]::BlockCopy($Patch, $cursor, $Track, $offset, $count)
            $cursor += $count
        } elseif ($action -ne 0) {
            throw 'Неизвестная команда BPS.'
        }
        $offset += $count
    }
    if ($cursor -ne $end -or $offset -ne $Track.Length -or (Get-DataHash $Track) -ne $targetHash) {
        throw 'Результат не совпал с версией 1.1. Запись отменена.'
    }
}

try {
    if (-not $Cue) {
        Add-Type -AssemblyName System.Windows.Forms
        $picker = New-Object System.Windows.Forms.OpenFileDialog
        $picker.Title = 'Выберите CUE оригинального диска Theme Park (Europe)'
        $picker.Filter = 'CUE (*.cue)|*.cue'
        try {
            if ($picker.ShowDialog() -ne 'OK') { return }
            $Cue = $picker.FileName
        } finally {
            $picker.Dispose()
        }
    }

    $cueFile = Get-Item -LiteralPath $Cue
    if ($cueFile.PSIsContainer -or $cueFile.Extension -ne '.cue') {
        throw 'Выберите файл .cue из папки европейского диска.'
    }
    if (-not $OutputDirectory) { $OutputDirectory = Join-Path $PSScriptRoot $game }
    $output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
    if (Test-Path -LiteralPath $output) { throw "Папка уже существует. Выберите другое место или переместите прежнюю сборку. $output" }

    Write-Host 'Проверяю 25 дорожек диска...'
    $sheet = [IO.File]::ReadAllText($cueFile.FullName)
    $files = [regex]::Matches($sheet, '(?im)^[ \t]*FILE[ \t]+"([^"\r\n]+)"[ \t]+BINARY[ \t]*\r?$')
    $tracks = [regex]::Matches($sheet, '(?im)^[ \t]*TRACK[ \t]+(\d+)[ \t]+(\S+)[ \t]*\r?$')
    if ($files.Count -ne 25 -or $tracks.Count -ne 25) {
        throw 'Нужен образ с 25 отдельными файлами BIN и одним CUE.'
    }
    $lengths = @(23294208,5381376,4892160,1058400,12390336,2516640,4155984,13848576,6268080,
        1766352,4410000,12312720,5063856,3991344,7218288,4245360,5416656,14751744,
        6129312,4344144,3598560,6039936,1126608,4024272,4405296)
    $paths = @()
    $names = @()
    $cueLines = @('CATALOG 0000000000000')
    for ($i = 0; $i -lt 25; $i++) {
        $file = $files[$i].Groups[1].Value
        $number = '{0:D2}' -f ($i + 1)
        $mode = if ($i -eq 0) { 'MODE1/2352' } else { 'AUDIO' }
        if ($file -notmatch '^[^\\/:]+\.bin$' -or [int]$tracks[$i].Groups[1].Value -ne ($i + 1) -or $tracks[$i].Groups[2].Value -ne $mode) {
            throw "Неверная запись дорожки $number в CUE."
        }
        $path = Join-Path $cueFile.DirectoryName $file
        if (-not [IO.File]::Exists($path) -or ([IO.FileInfo]$path).Length -ne $lengths[$i]) {
            throw "Файл отсутствует или не подходит по размеру — $file"
        }
        $paths += $path
        $name = "$game (Track $number).bin"
        $names += $name
        $cueLines += 'FILE "' + $name + '" BINARY'
        $cueLines += "  TRACK $number $mode"
        if ($i -eq 1) {
            $cueLines += '    INDEX 00 00:00:00'
            $cueLines += '    INDEX 01 00:01:74'
        } else {
            $cueLines += '    INDEX 01 00:00:00'
        }
    }

    Write-Host 'Применяю перевод, игровые правки и готовый вступительный ролик...'
    $data = [IO.File]::ReadAllBytes($paths[0])
    Invoke-ThemeParkPatch $data ([IO.File]::ReadAllBytes($patchPath))

    # Only create a new destination. The source disc is opened for reading only.
    $null = New-Item -ItemType Directory -Path $output
    $first = Join-Path $output $names[0]
    [IO.File]::WriteAllBytes($first, $data)
    if ((Get-TrackHash $first) -ne $targetHash) {
        throw 'Ошибка проверки записанной дорожки 01.'
    }
    Write-Host 'Копирую и проверяю 24 звуковые дорожки...'
    for ($i = 1; $i -lt 25; $i++) {
        $dest = Join-Path $output $names[$i]
        [IO.File]::Copy($paths[$i], $dest, $false)
        if ((Get-TrackHash $dest) -ne (Get-TrackHash $paths[$i])) {
            throw "Ошибка копирования — $dest"
        }
    }
    $result = Join-Path $output "$game.cue"
    [IO.File]::WriteAllText($result, ($cueLines -join [Environment]::NewLine) + [Environment]::NewLine, [Text.Encoding]::ASCII)
    Write-Host 'Готово. Откройте в эмуляторе файл'
    Write-Host $result
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
