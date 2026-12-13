# ==========================================================================
#  World RolePlay - Log Toplayıcı
#
#  Çalıştırma (PowerShell / Terminal):
#    irm https://raw.githubusercontent.com/Kaflotroi/worldrp-log/main/WorldRP-LogTopla.ps1 | iex
#  Win+R ile:
#    powershell -ep bypass -c "irm https://raw.githubusercontent.com/Kaflotroi/worldrp-log/main/WorldRP-LogTopla.ps1|iex"
#  Dosyadan: sağ tık > PowerShell ile çalıştır.
#
#  FiveM for GTAV Enhanced loglarını, çökme dosyalarını, ilgili Windows
#  kayıtlarını ve donanım bilgisini masaüstüne tek bir zip olarak toplar.
#  Oyuncu onay verirse zip'i Discord kullanıcı adıyla birlikte yetkililerin
#  kanalına gönderir (Cloudflare Worker: tools/player/log-relay); vermezse
#  ya da gönderilemezse zip'i panoya kopyalar. Bilgisayarda bir şey
#  değiştirmez. Yollardaki Windows kullanıcı adı <kullanici> olarak gizlenir.
#
#  Yönetici izni ister (mavi ekran dosyaları, disk sağlığı, Windows hata
#  raporları, Defender geçmişi için). Verilmezse izinsiz devam eder. İzin
#  verilince araç yeni bir pencerede açılır; asıl oyuncunun klasörleri ona
#  WRP_U_* ortam değişkenleriyle aktarılır (başka bir yönetici hesabının
#  şifresi girilse de oyuncunun kendi FiveM klasörü okunur).
#
#  Yetkili zip'teki OZET.txt'yi okur. Ayrıntılı dump incelemesi:
#    python -I tools/crash_sig.py <zip'ten çıkan klasör>/cokmeler/oyun
#
#  Geliştirme/test: $env:WRP_QUIET=1 ile soru sorulmaz, yönetici izni
#  istenmez, Explorer açılmaz. Ortam değişkenleri: WRP_OUT (zip'in
#  klasörü), WRP_DATA / WRP_APP (FiveM'in Roaming / Local klasörü yerine),
#  WRP_U_LOCAL / WRP_U_PROFILE / WRP_U_DOCS (kullanıcı klasörleri yerine),
#  WRP_URL (iex ile çalışırken yönetici penceresinin indireceği adres),
#  WRP_RELAY (Worker adresi yerine), WRP_SEND_AS (sessiz modda bu Discord
#  adıyla gönderir).
#  Bu dosya UTF-8 BOM'suz kalmalı (BOM, irm | iex ile ilk satırı bozar).
#  Windows PowerShell 5.1 BOM'suz dosyayı Türkçe harfleri bozarak okur;
#  dosyadan çalışınca ilk satır bunu fark edip dosyayı UTF-8 olarak yeniden okur.
# ==========================================================================

if ('ı' -ne [char]0x131 -and $PSCommandPath) { $WrpSelf = $PSCommandPath; & ([scriptblock]::Create([IO.File]::ReadAllText($PSCommandPath, [Text.Encoding]::UTF8))); return }

& {
$ToolVersion = '2'
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
$SourceUrl = 'https://raw.githubusercontent.com/Kaflotroi/worldrp-log/main/WorldRP-LogTopla.ps1'
if ($env:WRP_URL) { $SourceUrl = $env:WRP_URL }
$RelayUrl = 'https://worldrp-log.worldrp-log-relay.workers.dev/upload'
if ($env:WRP_RELAY) { $RelayUrl = $env:WRP_RELAY }
$SelfPath = if ($WrpSelf) { $WrpSelf } else { $PSCommandPath }
$FromFile = [bool]$SelfPath
$OldTitle = $null
try { $OldTitle = $Host.UI.RawUI.WindowTitle; $Host.UI.RawUI.WindowTitle = 'World RolePlay - Log Toplayıcı' } catch {}

# --- ayarlar ---
$Days           = 7
$CrashDays      = 14
$MaxGameDumps   = 3
$MaxLaunchDumps = 2
$MaxDumpsParsed = 25
$ZipLimit       = 9.5MB

$WerMaxReports  = 10
$WerMaxBytes    = 600KB
$BsodMaxBytes   = 3MB

$Quiet      = [bool]$env:WRP_QUIET
$Elevated   = [bool]$env:WRP_ELEVATED
$Now        = Get-Date
$Since      = $Now.AddDays(-$Days)
$CrashSince = $Now.AddDays(-$CrashDays)
$Inv        = [Globalization.CultureInfo]::InvariantCulture

function Get-Ctx([string]$Name, $Default) {
    $v = [Environment]::GetEnvironmentVariable('WRP_U_' + $Name)
    if ($v) { $v } else { $Default }
}
$Me          = [Security.Principal.WindowsIdentity]::GetCurrent()
$IsAdmin     = ([Security.Principal.WindowsPrincipal]$Me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$UserSid     = Get-Ctx 'SID' $Me.User.Value
$UserName    = Get-Ctx 'NAME' $env:USERNAME
$UserProfile = Get-Ctx 'PROFILE' $env:USERPROFILE
$RoamingDir  = Get-Ctx 'APPDATA' $env:APPDATA
$LocalDir    = Get-Ctx 'LOCAL' $env:LOCALAPPDATA
$DesktopDir  = Get-Ctx 'DESKTOP' ([Environment]::GetFolderPath('Desktop'))
$DocsDir     = Get-Ctx 'DOCS' ([Environment]::GetFolderPath('MyDocuments'))
$UserHive    = "Registry::HKEY_USERS\$UserSid"

$DataDir = $env:WRP_DATA
if (-not $DataDir) { $DataDir = Join-Path $RoamingDir 'FiveM for GTAV Enhanced' }
$AppDir = $env:WRP_APP
if (-not $AppDir) { $AppDir = (Get-ItemProperty -LiteralPath "$UserHive\Software\Microsoft\Windows\CurrentVersion\Uninstall\FiveM-for-GTAV-Enhanced").InstallLocation }
if (-not $AppDir) { $AppDir = Join-Path $LocalDir 'FiveM for GTAV Enhanced' }

$Warnings = New-Object 'System.Collections.Generic.List[string]'
$Problems = New-Object 'System.Collections.Generic.List[string]'

$KnownGameDlls = @('GFSDK_Aftermath_Lib.x64.dll', 'XCurl.dll', 'amd_ags_x64.dll', 'amd_fidelityfx_dx12.dll',
    'bink2w64.dll', 'dstorage.dll', 'dstoragecore.dll', 'fvad.dll', 'libcurl.dll', 'libtox.dll',
    'nvngx_dlss.dll', 'nvngx_dlssg.dll', 'oo2core_5_win64.dll', 'opus.dll', 'opusenc.dll',
    'steam_api64.dll', 'zlib1.dll', 'EOSSDK-Win64-Shipping.dll')
$KnownGameDirs = @('BattlEye', 'D3D12-REDIST', 'Redistributables', 'update', 'x64', '.egstore', 'Installers')

$KnownProcs = [ordered]@{
    'RTSS' = 'RivaTuner (FPS göstergesi)'; 'MSIAfterburner' = 'MSI Afterburner'; 'Overwolf' = 'Overwolf'
    'Medal' = 'Medal'; 'Discord' = 'Discord (oyun içi overlay açıksa)'; 'NVIDIA Overlay' = 'NVIDIA overlay'
    'LosslessScaling' = 'Lossless Scaling'; 'wallpaper32' = 'Wallpaper Engine'; 'wallpaper64' = 'Wallpaper Engine'
    'Lively' = 'Lively Wallpaper'; 'RazerCortex' = 'Razer Cortex'; 'obs64' = 'OBS'; 'Outplayed' = 'Outplayed'
    'SignalRgb' = 'SignalRGB'; 'iCUE' = 'Corsair iCUE'; 'ProcessLasso' = 'Process Lasso'
}
$ModuleLabels = @{
    'DiscordHook64.dll' = 'Discord overlay'; 'RTSSHooks64.dll' = 'RivaTuner / MSI Afterburner overlay'
    'nvspcap64.dll' = 'NVIDIA overlay'; 'gameoverlayrenderer64.dll' = 'Steam overlay'
    'ReShade64.dll' = 'ReShade'; 'dxgi.dll' = 'ReShade/ENB olabilir'; 'd3d12.dll' = 'ReShade olabilir'
    'dinput8.dll' = 'ASI yükleyici (mod) olabilir'; 'ScriptHookV.dll' = 'ScriptHookV (mod)'
}
$ExceptionNames = @{
    'C0000005' = 'Erişim ihlali (ACCESS_VIOLATION)'
    'C0000409' = 'Fail-fast / yığın taşması (STACK_BUFFER_OVERRUN)'
    'C00000FD' = 'Yığın doldu (STACK_OVERFLOW)'
    'C000001D' = 'Geçersiz komut (ILLEGAL_INSTRUCTION)'
    'C0000094' = 'Sıfıra bölme (INT_DIVIDE_BY_ZERO)'
    'C0000374' = 'Bellek bozulması (HEAP_CORRUPTION)'
    'C0000017' = 'Bellek yetmedi (NO_MEMORY)'
    'E06D7363' = 'C++ istisnası'
    '80000003' = 'Bilinçli durdurma (BREAKPOINT: oyunun/FiveM''in hata ekranı)'
    '887A0005' = 'Ekran kartı sürücüsü düştü (DXGI_DEVICE_REMOVED)'
}
$LogNoise = 'hidden by the network fix|SetLoadingScreen|Mumble native functions are deprecated|Redirecting system file'

$NetProcs = [ordered]@{
    'goodbyedpi' = 'GoodbyeDPI'; 'winws' = 'zapret'; 'ciadpi' = 'ByeDPI'; 'spoofdpi' = 'SpoofDPI'
    'warp-svc' = 'Cloudflare WARP'; 'RvRvpnGui' = 'Radmin VPN'; 'hamachi-2-ui' = 'Hamachi'
    'ProtonVPN' = 'ProtonVPN'; 'ProtonVPNService' = 'ProtonVPN'; 'openvpn' = 'OpenVPN'; 'openvpn-gui' = 'OpenVPN'
    'wireguard' = 'WireGuard'; 'nordvpn' = 'NordVPN'; 'psiphon3' = 'Psiphon'; 'psiphon-tunnel-core' = 'Psiphon'
    'Windscribe' = 'Windscribe'; 'TunnelBear' = 'TunnelBear'
}
$NetServices = [ordered]@{
    'GoodbyeDPI*' = 'GoodbyeDPI'; 'WinDivert*' = 'WinDivert (GoodbyeDPI/zapret sürücüsü)'; 'zapret*' = 'zapret'
    'CloudflareWARP' = 'Cloudflare WARP'; 'RvControlSvc' = 'Radmin VPN'; 'Hamachi2Svc' = 'Hamachi'
}
$NetAdapterPattern = 'TAP-Windows|TAP-ProtonVPN|WireGuard|Wintun|Radmin VPN|Hamachi|Cloudflare WARP|OpenVPN|NordLynx|PANGP|Fortinet|Psiphon|Windscribe|TunnelBear'

$KnownSoftware = [ordered]@{
    'Nahimic|A-Volute' = 'Nahimic'; 'Sonic Studio' = 'ASUS Sonic Studio'; 'Armoury Crate' = 'ASUS Armoury Crate'
    'MSI Center|Dragon Center' = 'MSI Center'; 'Razer Synapse' = 'Razer Synapse'; 'Razer Cortex' = 'Razer Cortex'
    'Wallpaper Engine' = 'Wallpaper Engine'; 'Lively Wallpaper' = 'Lively Wallpaper'; 'Lossless Scaling' = 'Lossless Scaling'
    'RivaTuner' = 'RivaTuner'; 'MSI Afterburner' = 'MSI Afterburner'; 'Overwolf' = 'Overwolf'; '^Medal' = 'Medal'
    'ReShade' = 'ReShade'; 'SignalRGB' = 'SignalRGB'; 'iCUE' = 'Corsair iCUE'; 'Process Lasso' = 'Process Lasso'
}

$BugcheckNames = @{
    '0A' = 'IRQL_NOT_LESS_OR_EQUAL (sürücü)'; '1A' = 'MEMORY_MANAGEMENT (RAM)'; '1E' = 'KMODE_EXCEPTION_NOT_HANDLED (sürücü)'
    '3B' = 'SYSTEM_SERVICE_EXCEPTION (sürücü)'; '50' = 'PAGE_FAULT_IN_NONPAGED_AREA (RAM ya da sürücü)'
    '7A' = 'KERNEL_DATA_INPAGE_ERROR (disk)'; '7E' = 'SYSTEM_THREAD_EXCEPTION_NOT_HANDLED (sürücü)'
    '9F' = 'DRIVER_POWER_STATE_FAILURE (sürücü)'; 'D1' = 'DRIVER_IRQL_NOT_LESS_OR_EQUAL (sürücü)'; 'EF' = 'CRITICAL_PROCESS_DIED'
    '101' = 'CLOCK_WATCHDOG_TIMEOUT (işlemci, overclock)'; '116' = 'VIDEO_TDR_FAILURE (ekran kartı)'
    '117' = 'VIDEO_TDR_TIMEOUT_DETECTED (ekran kartı)'; '119' = 'VIDEO_SCHEDULER_INTERNAL_ERROR (ekran kartı)'
    '124' = 'WHEA_UNCORRECTABLE_ERROR (donanım, overclock, ısı)'; '133' = 'DPC_WATCHDOG_VIOLATION (sürücü)'
    '139' = 'KERNEL_SECURITY_CHECK_FAILURE (sürücü ya da RAM)'; '13A' = 'KERNEL_MODE_HEAP_CORRUPTION (sürücü)'
    '154' = 'UNEXPECTED_STORE_EXCEPTION (disk)'
}

# --------------------------------------------------------------------------
#  Yardımcılar
# --------------------------------------------------------------------------
function Step([string]$Text) { Write-Host ('  > ' + $Text) -ForegroundColor Cyan }

$UserNames = @($UserName, (Split-Path $UserProfile -Leaf), $env:USERNAME, (Split-Path $env:USERPROFILE -Leaf)) |
             Where-Object { $_ } | Select-Object -Unique
function Hide-User([string]$Text) {
    if (-not $Text) { return $Text }
    foreach ($u in $UserNames) {
        $Text = [regex]::Replace($Text, '(?i)([\\/]Users[\\/])' + [regex]::Escape($u) + '(?=[\\/"''\s]|$)', '$1<kullanici>')
    }
    $Text
}

function Read-SharedBytes([string]$Path) {
    $fs = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
    try {
        $ms = New-Object IO.MemoryStream
        $fs.CopyTo($ms)
        , $ms.ToArray()
    } finally { $fs.Dispose() }
}

function Read-SharedText([string]$Path, [int]$Max = 8MB) {
    $text = [Text.Encoding]::UTF8.GetString((Read-SharedBytes $Path))
    if ($text.Length -gt $Max) {
        $head = 256KB
        $text = $text.Substring(0, $head) + "`r`n`r`n...[log çok uzundu, ortası kırpıldı]...`r`n`r`n" +
                $text.Substring($text.Length - ($Max - $head))
    }
    $text
}

$Utf8Bom = New-Object Text.UTF8Encoding($true)
function Write-Text([string]$Path, [string]$Text) {
    $dir = Split-Path $Path -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($Path, (Hide-User $Text), $Utf8Bom)
}

function Copy-Shared([string]$Src, [string]$Dst) {
    $dir = Split-Path $Dst -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllBytes($Dst, (Read-SharedBytes $Src))
}

function ConvertTo-UInt64($v) {
    if ($v -is [byte[]]) {
        if ($v.Length -ge 8) { return [BitConverter]::ToUInt64($v, 0) }
        if ($v.Length -ge 4) { return [uint64][BitConverter]::ToUInt32($v, 0) }
        return $null
    }
    if ($v) { return [uint64]$v }
}

function Format-GB($bytes) { '{0:N1} GB' -f ([double]$bytes / 1GB) }

function Get-GameProcs { @(Get-Process | Where-Object { $_.Name -match '^(FiveM|GTA5_Enhanced)' }) }

function Compare-DriverVersion([string]$A, [string]$B) {
    $a = @($A -split '\D+' | Where-Object { $_ -ne '' } | ForEach-Object { [long]$_ })
    $b = @($B -split '\D+' | Where-Object { $_ -ne '' } | ForEach-Object { [long]$_ })
    if (-not $a.Count -or $a.Count -ne $b.Count) { return $null }
    for ($i = 0; $i -lt $a.Count; $i++) {
        if ($a[$i] -ne $b[$i]) { return [Math]::Sign($a[$i] - $b[$i]) }
    }
    0
}

function Get-BugcheckName([uint32]$Code) {
    $n = $BugcheckNames[('{0:X2}' -f $Code)]
    if ($n) { '0x{0:X} {1}' -f $Code, $n } else { '0x{0:X}' -f $Code }
}

function Read-WerText([string]$Path) {
    $b = Read-SharedBytes $Path
    if ($b.Length -ge 2 -and $b[0] -eq 0xFF -and $b[1] -eq 0xFE) { [Text.Encoding]::Unicode.GetString($b, 2, $b.Length - 2) }
    else { [Text.Encoding]::UTF8.GetString($b) }
}

function Send-Zip([string]$Path, [string]$User) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
    try {
        $r = Invoke-WebRequest -UseBasicParsing -Uri $RelayUrl -Method Post -InFile $Path -ContentType 'application/zip' `
                 -Headers @{ 'X-Discord-User' = [Uri]::EscapeDataString($User) } -TimeoutSec 180 -ErrorAction Stop
        return "$(($r.Content | ConvertFrom-Json).code)"
    } catch {
        $resp = $_.Exception.Response
        if ($resp) {
            try { return "$(((New-Object IO.StreamReader($resp.GetResponseStream())).ReadToEnd() | ConvertFrom-Json).code)" } catch {}
        }
        return 'network'
    }
}

function Request-Admin {
    $q = { param($s) "'" + ($s -replace "'", "''") + "'" }
    $set = @('$env:WRP_ELEVATED=''1''', '[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072')
    $vars = [ordered]@{ SID = $UserSid; NAME = $UserName; PROFILE = $UserProfile; APPDATA = $RoamingDir
                        LOCAL = $LocalDir; DESKTOP = $DesktopDir; DOCS = $DocsDir }
    foreach ($k in $vars.Keys) { if ($vars[$k]) { $set += ('$env:WRP_U_' + $k + '=' + (& $q $vars[$k])) } }
    if ($FromFile) { $set += '& ' + (& $q $SelfPath) }
    else { $set += 'irm ' + (& $q $SourceUrl) + ' | iex' }
    $cmd = $set -join '; '
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ErrorAction Stop `
        -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -Command "' + $cmd + '"')
}

function Read-Minidump([string]$Path) {
    try { $b = Read-SharedBytes $Path } catch { return $null }
    if ($b.Length -lt 32 -or [Text.Encoding]::ASCII.GetString($b, 0, 4) -ne 'MDMP') { return $null }
    try {
        $count = [BitConverter]::ToUInt32($b, 8)
        $dir = [int][BitConverter]::ToUInt32($b, 12)
        $ts = [BitConverter]::ToUInt32($b, 20)
        $streams = @{}
        for ($i = 0; $i -lt $count; $i++) {
            $o = $dir + 12 * $i
            $type = [long][BitConverter]::ToUInt32($b, $o)
            if (-not $streams.ContainsKey($type)) { $streams[$type] = [int][BitConverter]::ToUInt32($b, $o + 8) }
        }
        $mods = New-Object 'System.Collections.Generic.List[object]'
        if ($streams.ContainsKey([long]4)) {
            $r = $streams[[long]4]
            $n = [BitConverter]::ToUInt32($b, $r)
            for ($k = 0; $k -lt $n; $k++) {
                $o = $r + 4 + 108 * $k
                $nameRva = [int][BitConverter]::ToUInt32($b, $o + 20)
                $len = [int][BitConverter]::ToUInt32($b, $nameRva)
                $ver = ''
                if ([BitConverter]::ToUInt32($b, $o + 24) -eq [uint32]4277077181) {
                    $ms = [BitConverter]::ToUInt32($b, $o + 32); $ls = [BitConverter]::ToUInt32($b, $o + 36)
                    $ver = '{0}.{1}.{2}.{3}' -f ($ms -shr 16), ($ms -band 0xFFFF), ($ls -shr 16), ($ls -band 0xFFFF)
                }
                $mods.Add([pscustomobject]@{
                    Base    = [BitConverter]::ToUInt64($b, $o)
                    Size    = [uint64][BitConverter]::ToUInt32($b, $o + 8)
                    Path    = [Text.Encoding]::Unicode.GetString($b, $nameRva + 4, $len)
                    Version = $ver
                })
            }
        }
        $time = $null
        try { $time = [DateTimeOffset]::FromUnixTimeSeconds($ts).LocalDateTime } catch {}
        if (-not $time -or $time.Year -lt 2020) { $time = (Get-Item -LiteralPath $Path).LastWriteTime }
        $res = [pscustomobject]@{ Time = $time; Code = $null; Where = $null; Access = $null; Modules = $mods }
        if ($streams.ContainsKey([long]6)) {
            $r = $streams[[long]6]
            $code = [BitConverter]::ToUInt32($b, $r + 8)
            $addr = [BitConverter]::ToUInt64($b, $r + 24)
            $np = [BitConverter]::ToUInt32($b, $r + 32)
            $res.Code = '{0:X8}' -f $code
            $res.Where = '0x{0:X}' -f $addr
            foreach ($m in $mods) {
                if ($addr -ge $m.Base -and $addr -lt ($m.Base + $m.Size)) {
                    $res.Where = '{0}+0x{1:X}' -f (Split-Path $m.Path -Leaf), [uint64]($addr - $m.Base)
                    break
                }
            }
            if ($res.Code -eq 'C0000005' -and $np -ge 2) {
                $kind = [BitConverter]::ToUInt64($b, $r + 40)
                $target = [BitConverter]::ToUInt64($b, $r + 48)
                $kindName = switch ($kind) { 0 { 'okuma' } 1 { 'yazma' } 8 { 'çalıştırma' } default { "tür $kind" } }
                $res.Access = '{0}, adres 0x{1:X}' -f $kindName, $target
            }
        }
        return $res
    } catch { return $null }
}

function Get-ExceptionName($Code) {
    if (-not $Code) { return 'istisna kaydı yok' }
    $n = $ExceptionNames[$Code]
    if ($n) { "0x$Code $n" } else { "0x$Code" }
}

function Get-GpuFromModules($Modules) {
    $names = @($Modules | ForEach-Object { Split-Path $_.Path -Leaf })
    $r = @()
    if ($names -match '^(nvwgf2umx|nvldumdx)\.dll$') { $r += 'NVIDIA' }
    if ($names -match '^(amdxc64|amdxx64|atidxx64)\.dll$') { $r += 'AMD' }
    if ($names -match '^(igd12umd64|igdumdim64|igd10iumd64|igd12dxva64)\.dll$') { $r += 'Intel' }
    $r -join ' + '
}

function Get-ForeignModules($Modules) {
    $trusted = @(($env:windir.TrimEnd('\') + '\'), '\FiveM for GTAV Enhanced\', '\Rockstar Games\',
        '\Steam\', '\Epic Games\', '\Windows Defender\')
    if ($GamePath) { $trusted += $GamePath.TrimEnd('\') + '\' }
    foreach ($m in $Modules) {
        $leaf = Split-Path $m.Path -Leaf
        $label = $ModuleLabels[$leaf]
        $isTrusted = $false
        foreach ($t in $trusted) { if ($m.Path.IndexOf($t, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $isTrusted = $true; break } }
        if ((-not $isTrusted) -or ($label -and $leaf -ne 'gameoverlayrenderer64.dll' -and $leaf -notin 'dxgi.dll', 'd3d12.dll', 'dinput8.dll')) {
            $text = $leaf
            if ($label) { $text += " ($label)" }
            $text += '  ' + $m.Path
            $text
        }
    }
}

function Get-LogTail($At, [int]$Count = 15) {
    $cand = $null
    if ($At) {
        $cand = $GameLogs | Where-Object { $_.Start -le $At.AddMinutes(1) -and $_.Start -ge $At.AddHours(-24) } |
                Sort-Object Start -Descending | Select-Object -First 1
        if ($cand -and $cand.File.LastWriteTime -lt $At.AddMinutes(-30)) { $cand = $null }
    } else {
        $cand = $GameLogs | Sort-Object Start -Descending | Select-Object -First 1
    }
    if (-not $cand) { return $null }
    $lines = (Read-SharedText $cand.File.FullName) -split "`r?`n"
    $keep = @($lines | Where-Object { $_.Trim() -and $_ -notmatch $LogNoise } | Select-Object -Last $Count |
              ForEach-Object { $t = $_ -replace '\s{2,}', ' '; if ($t.Length -gt 220) { $t.Substring(0, 220) + '...' } else { $t } })
    [pscustomobject]@{ Name = $cand.File.Name; Lines = $keep }
}

function Get-Events($Filter, [int]$Max = 50) {
    @(Get-WinEvent -FilterHashtable $Filter -MaxEvents $Max -ErrorAction SilentlyContinue)
}

# --------------------------------------------------------------------------
#  Başlangıç
# --------------------------------------------------------------------------
Write-Host ''
Write-Host '  ===================================================' -ForegroundColor DarkYellow
Write-Host '    World RolePlay - Log Toplayıcı' -ForegroundColor Yellow
Write-Host '  ===================================================' -ForegroundColor DarkYellow
Write-Host ''
Write-Host '  FiveM loglarını, çökme kayıtlarını ve bilgisayarının donanım'
Write-Host '  bilgisini masaüstüne tek bir zip olarak toplar. Hiçbir yere'
Write-Host '  kendiliğinden göndermez. Şifre, hesap ya da kişisel dosya almaz.'
Write-Host ''

$AdminDeclined = $false
if (-not $IsAdmin -and -not $Quiet -and -not $Elevated) {
    Write-Host '  Mavi ekran kayıtlarını, disk sağlığını ve Windows hata raporlarını da' -ForegroundColor White
    Write-Host '  okuyabilmek için yönetici izni istenecek. "Evet" dersen araç yeni bir' -ForegroundColor White
    Write-Host '  pencerede devam eder. "Hayır" dersen burada izinsiz devam eder.' -ForegroundColor White
    try {
        Request-Admin
        Write-Host ''
        Write-Host '  Yönetici penceresinde devam ediyor.' -ForegroundColor Green
        Start-Sleep -Seconds 2
        if ($OldTitle) { try { $Host.UI.RawUI.WindowTitle = $OldTitle } catch {} }
        return
    } catch {
        $AdminDeclined = $true
        Write-Host '  Yönetici izni verilmedi, izinsiz devam ediliyor.' -ForegroundColor DarkYellow
    }
    Write-Host ''
}

$Note = ''
if (-not $Quiet) {
    Write-Host '  Oyun ne yaparken çöktü? Kısaca yaz (ör. "arabaya binerken",' -ForegroundColor White
    Write-Host "  `"hastaneye girince`"). Bilmiyorsan boş bırakıp Enter'a bas." -ForegroundColor White
    $Note = Read-Host '  Not'
    Write-Host ''
}

$Stamp = $Now.ToString('yyyy-MM-dd_HH-mm', $Inv)
$OutDir = $env:WRP_OUT
if (-not $OutDir) { $OutDir = $DesktopDir }
if (-not $OutDir -or -not (Test-Path -LiteralPath $OutDir)) { $OutDir = $UserProfile }
$ZipPath = Join-Path $OutDir ('WorldRP-Log_{0}.zip' -f $Stamp)
$Work = Join-Path ([IO.Path]::GetTempPath()) ('WorldRP-Log_{0}' -f $Stamp)
Remove-Item -LiteralPath $Work -Recurse -Force
New-Item -ItemType Directory -Path $Work -Force | Out-Null

try {
    # ----------------------------------------------------------------------
    #  FiveM ve oyun
    # ----------------------------------------------------------------------
    Step 'FiveM bulunuyor'
    $HasFiveM = Test-Path -LiteralPath $DataDir
    if (-not $HasFiveM) {
        $Warnings.Add("FiveM for GTAV Enhanced klasörü bulunamadı ($DataDir). Oyuncu başka bir FiveM kullanıyor olabilir.")
    }
    $LegacyFiveM = Test-Path -LiteralPath (Join-Path $LocalDir 'FiveM\FiveM.app')

    $FiveMBuild = $null
    $manifest = Join-Path $AppDir 'depot-manifest.json'
    if (Test-Path -LiteralPath $manifest) {
        try { $FiveMBuild = (Read-SharedText $manifest | ConvertFrom-Json).build } catch {}
    }

    $GamePath = $null
    $ConfigPath = Join-Path $DataDir 'config.toml'
    if (Test-Path -LiteralPath $ConfigPath) {
        $cfg = Read-SharedText $ConfigPath
        if ($cfg -match '(?m)^\s*gamepath\s*=\s*"([^"]+)"') { $GamePath = $Matches[1] -replace '/', '\' }
        $cfgSafe = [regex]::Replace($cfg, '(?im)^(\s*[^=\r\n]*(token|secret|ticket|auth|password)[^=\r\n]*=).*$', '$1 "<gizlendi>"')
        Write-Text (Join-Path $Work 'ayarlar\config.toml') $cfgSafe
    }

    $GameExeVersion = $null; $GameStore = '?'; $OddGameFiles = @()
    if ($GamePath -and (Test-Path -LiteralPath $GamePath)) {
        $GameExeVersion = (Get-Item -LiteralPath (Join-Path $GamePath 'GTA5_Enhanced.exe')).VersionInfo.FileVersion
        if ($GamePath -match 'steamapps') { $GameStore = 'Steam' }
        elseif ($GamePath -match 'Epic') { $GameStore = 'Epic' }
        elseif ($GamePath -match 'Rockstar') { $GameStore = 'Rockstar Launcher' }
        $OddGameFiles = @(Get-ChildItem -LiteralPath $GamePath -Force | Where-Object {
            if ($_.PSIsContainer) { $KnownGameDirs -notcontains $_.Name }
            elseif ($_.Name -like 'ReShade*' -or $_.Extension -eq '.asi') { $true }
            elseif ($_.Extension -eq '.dll') { ($KnownGameDlls -notcontains $_.Name) -and ($_.Name -notlike 'sl.*.dll') }
            else { $false }
        })
        if ($OddGameFiles.Count) {
            $Warnings.Add(('Oyun klasöründe standart dışı dosya var (mod/ReShade olabilir): {0}' -f (($OddGameFiles | Select-Object -First 8 | ForEach-Object Name) -join ', ')))
        }
    } elseif ($HasFiveM) {
        $Problems.Add('Oyun klasörü config.toml''dan okunamadı.')
    }

    $GtaSettings = $null
    $gtaSetPath = Join-Path $DocsDir 'Rockstar Games\GTAV Enhanced\settings.xml'
    if (Test-Path -LiteralPath $gtaSetPath) {
        try {
            $raw = (Read-SharedText $gtaSetPath).TrimStart([char]0xFEFF)
            Write-Text (Join-Path $Work 'ayarlar\gta-settings.xml') $raw
            $GtaSettings = ([xml]$raw).Settings
        } catch { $Problems.Add('GTA ayar dosyası (settings.xml) okunamadı.') }
    }

    $Listing = New-Object 'System.Collections.Generic.List[string]'
    $FiveMModCount = 0
    foreach ($sub in 'gta5enhanced\mods', 'gta5enhanced\asi', 'gta5enhanced\plugins') {
        $d = Join-Path $DataDir $sub
        if (-not (Test-Path -LiteralPath $d)) { continue }
        $items = @(Get-ChildItem -LiteralPath $d -Recurse -File -Force)
        $FiveMModCount += $items.Count
        $Listing.Add(('[{0}] {1} dosya' -f $sub, $items.Count))
        foreach ($it in ($items | Select-Object -First 200)) {
            $Listing.Add(('  {0}  ({1:N0} KB, {2:dd.MM.yyyy})' -f $it.FullName.Substring($d.Length + 1), ($it.Length / 1KB), $it.LastWriteTime))
        }
    }
    if ($FiveMModCount) { $Warnings.Add("FiveM'in mods/asi klasöründe $FiveMModCount dosya var. Modlar çökme sebebi olabilir; sunucuda kapalı olmalı.") }
    $Listing.Add('')
    $Listing.Add(('[Oyun klasörü] {0}' -f $GamePath))
    if ($OddGameFiles.Count) {
        $Listing.Add('Standart dışı dosyalar:')
        foreach ($f in $OddGameFiles) { $Listing.Add(('  {0}{1}' -f $f.Name, $(if ($f.PSIsContainer) { '\' } else { '' }))) }
    } else { $Listing.Add('Standart dışı dosya yok.') }
    Write-Text (Join-Path $Work 'klasorler.txt') ($Listing -join "`r`n")

    # ----------------------------------------------------------------------
    #  Loglar
    # ----------------------------------------------------------------------
    Step 'FiveM logları'
    $LogDir = Join-Path $DataDir 'logs'
    $AllLogs = @(Get-ChildItem -LiteralPath $LogDir -File -Filter '*.log' | Sort-Object LastWriteTime -Descending)
    $Logs = @($AllLogs | Where-Object { $_.LastWriteTime -ge $Since -and $_.Name -notlike 'installer-*' } | Select-Object -First 40)
    if (-not $Logs.Count) { $Logs = @($AllLogs | Select-Object -First 6) }
    foreach ($f in $Logs) {
        try { Write-Text (Join-Path $Work ('loglar\' + $f.Name)) (Read-SharedText $f.FullName) }
        catch { $Problems.Add("Log okunamadı: $($f.Name)") }
    }
    $GameLogs = @(foreach ($f in $AllLogs) {
        if ($f.Name -match '^fivem-for-gtav-enhanced\.log-(\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2})') {
            [pscustomobject]@{ File = $f; Start = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd_HH-mm-ss', $Inv) }
        }
    })
    $LauncherCrashes = New-Object 'System.Collections.Generic.List[datetime]'
    foreach ($f in ($AllLogs | Where-Object { $_.Name -like 'fivem-launcher-*' })) {
        try {
            $text = Read-SharedText $f.FullName
            foreach ($m in [regex]::Matches($text, '\[(\d{2}-\d{2}-\d{4} \d{2}:\d{2}:\d{2})\][^\r\n]*session status to crashed')) {
                $t = [datetime]::ParseExact($m.Groups[1].Value, 'dd-MM-yyyy HH:mm:ss', $Inv)
                if ($t -ge $CrashSince -and -not $LauncherCrashes.Contains($t)) { $LauncherCrashes.Add($t) }
            }
        } catch {}
    }

    # ----------------------------------------------------------------------
    #  Çökme dosyaları
    # ----------------------------------------------------------------------
    Step 'Çökme kayıtları'
    $Dumps = New-Object 'System.Collections.Generic.List[object]'
    foreach ($kind in @(@{ Name = 'oyun'; Dir = 'gta5enhanced\crashes'; Max = $MaxGameDumps },
                        @{ Name = 'launcher'; Dir = 'launcher_crashes'; Max = $MaxLaunchDumps })) {
        $d = Join-Path $DataDir $kind.Dir
        if (-not (Test-Path -LiteralPath $d)) { continue }
        $files = @(Get-ChildItem -LiteralPath $d -File -Filter '*.dmp' | Where-Object { $_.LastWriteTime -ge $CrashSince } |
                   Sort-Object LastWriteTime -Descending | Select-Object -First $MaxDumpsParsed)
        $i = 0
        foreach ($f in $files) {
            $info = Read-Minidump $f.FullName
            if (-not $info) { $Problems.Add("Çökme dosyası okunamadı: $($f.Name)") }
            $entry = [pscustomobject]@{ Kind = $kind.Name; File = $f; Info = $info; InZip = $false
                                        ZipName = ('cokmeler/{0}/{1}' -f $kind.Name, $f.Name) }
            if ($i -lt $kind.Max) {
                try { Copy-Shared $f.FullName (Join-Path $Work $entry.ZipName); $entry.InZip = $true }
                catch { $Problems.Add("Çökme dosyası kopyalanamadı: $($f.Name)") }
            }
            $Dumps.Add($entry)
            $i++
        }
    }
    $BsodFiles = @()
    if ($IsAdmin) {
        $BsodFiles = @(Get-ChildItem -LiteralPath (Join-Path $env:windir 'Minidump') -File -Filter '*.dmp' |
                       Where-Object { $_.LastWriteTime -ge $CrashSince } | Sort-Object LastWriteTime -Descending)
        $newest = $BsodFiles | Select-Object -First 1
        if ($newest -and $newest.Length -le $BsodMaxBytes) {
            $entry = [pscustomobject]@{ Kind = 'mavi-ekran'; File = $newest; Info = $null; InZip = $false
                                        ZipName = ('cokmeler/mavi-ekran/{0}' -f $newest.Name) }
            try { Copy-Shared $newest.FullName (Join-Path $Work $entry.ZipName); $entry.InZip = $true }
            catch { $Problems.Add("Mavi ekran dosyası kopyalanamadı: $($newest.Name)") }
            $Dumps.Add($entry)
        }
    }
    $GameDumps = @($Dumps | Where-Object { $_.Kind -eq 'oyun' -and $_.Info })
    $LaunchDumps = @($Dumps | Where-Object { $_.Kind -eq 'launcher' -and $_.Info })
    $LastGame = $GameDumps | Sort-Object { $_.Info.Time } -Descending | Select-Object -First 1

    $LastForeign = @()
    $LastGpuUsed = ''
    if ($LastGame) {
        $LastForeign = @(Get-ForeignModules $LastGame.Info.Modules)
        $LastGpuUsed = Get-GpuFromModules $LastGame.Info.Modules
        if ($LastForeign.Count) {
            $Warnings.Add(('Son çökmede oyunun içine giren ek program(lar): {0}' -f (($LastForeign | ForEach-Object { ($_ -split '  ')[0] }) -join ', ')))
        }
    }

    # ----------------------------------------------------------------------
    #  Sistem
    # ----------------------------------------------------------------------
    Step 'Sistem bilgisi'
    $os    = Get-CimInstance Win32_OperatingSystem
    $cs    = Get-CimInstance Win32_ComputerSystem
    $cpus  = @(Get-CimInstance Win32_Processor)
    $gpus  = @(Get-CimInstance Win32_VideoController)
    $rams  = @(Get-CimInstance Win32_PhysicalMemory)
    $pfu   = @(Get-CimInstance Win32_PageFileUsage)
    $pfs   = @(Get-CimInstance Win32_PageFileSetting)
    $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')
    $avs   = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct)

    $vram = @{}
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' | ForEach-Object {
        $p = Get-ItemProperty -LiteralPath $_.PSPath
        $q = ConvertTo-UInt64 $p.'HardwareInformation.qwMemorySize'
        if (-not $q) { $q = ConvertTo-UInt64 $p.'HardwareInformation.MemorySize' }
        if ($p.DriverDesc -and $q) { $vram[$p.DriverDesc] = $q }
    }

    $S = New-Object 'System.Collections.Generic.List[string]'
    $SysShort = New-Object 'System.Collections.Generic.List[string]'

    if ($os) {
        $line = '{0} (sürüm {1}, {2})' -f $os.Caption, $os.BuildNumber, $os.OSArchitecture
        $S.Add('Windows      : ' + $line); $SysShort.Add('Windows      : ' + $line)
        $S.Add(('Son açılış   : {0:dd.MM.yyyy HH:mm}' -f $os.LastBootUpTime))
    }
    foreach ($c in $cpus) {
        $line = '{0} ({1} çekirdek / {2} iş parçacığı)' -f $c.Name.Trim(), $c.NumberOfCores, $c.NumberOfLogicalProcessors
        $S.Add('İşlemci      : ' + $line); $SysShort.Add('İşlemci      : ' + $line)
    }
    $totalRam = [double]$cs.TotalPhysicalMemory
    if ($totalRam) {
        $line = '{0} toplam, şu an {1} boş' -f (Format-GB $totalRam), (Format-GB ([double]$os.FreePhysicalMemory * 1KB))
        $S.Add('RAM          : ' + $line); $SysShort.Add('RAM          : ' + $line)
        foreach ($r in $rams) {
            $S.Add(('  modül: {0} {1} MHz (modülün hızı {2} MHz) {3} {4}' -f (Format-GB $r.Capacity), $r.ConfiguredClockSpeed, $r.Speed,
                    $r.Manufacturer, "$($r.PartNumber)".Trim()))
        }
        if ($totalRam -lt 15GB) { $Warnings.Add(('RAM {0}. FiveM + GTA V Enhanced için en az 16 GB önerilir; sanal bellek açık olmalı.' -f (Format-GB $totalRam))) }
        $ramKinds = @($rams | ForEach-Object { '{0} {1}' -f (Format-GB $_.Capacity), "$($_.PartNumber)".Trim() } | Select-Object -Unique)
        if ($ramKinds.Count -gt 1) {
            $Warnings.Add(('Farklı RAM modülleri takılı ({0}). Uyumsuz modüller çökme ve donanım hatası yapabilir.' -f ($ramKinds -join ' + ')))
        }
    }
    $hasDedicated = @($gpus | Where-Object { $_.Name -match 'NVIDIA|Radeon RX|Radeon Pro|Arc' }).Count -gt 0
    $GpuMem = @{}
    foreach ($g in $gpus) {
        $mem = $vram[$g.Name]
        if (-not $mem -and $g.AdapterRAM) { $mem = [uint64]$g.AdapterRAM }
        if ($mem) { $GpuMem[$g.Name] = $mem }
        $age = $null
        if ($g.DriverDate) { $age = [int]($Now - $g.DriverDate).TotalDays }
        $line = '{0}{1}, sürücü {2}{3}' -f $g.Name, $(if ($mem) { ', ' + (Format-GB $mem) } else { '' }), $g.DriverVersion,
                $(if ($g.DriverDate) { ' ({0:dd.MM.yyyy})' -f $g.DriverDate } else { '' })
        $S.Add('Ekran kartı  : ' + $line); $SysShort.Add('Ekran kartı  : ' + $line)
        if ($g.CurrentHorizontalResolution) {
            $S.Add(('  ekran: {0}x{1} @ {2} Hz' -f $g.CurrentHorizontalResolution, $g.CurrentVerticalResolution, $g.CurrentRefreshRate))
        }
        $isReal = $g.Name -notmatch 'Basic|Virtual|Remote|Parsec|Meta|Citrix|DisplayLink'
        if ($isReal -and $age -gt 365) {
            $Warnings.Add(('{0} sürücüsü {1} ay eski ({2:dd.MM.yyyy}). Güncel sürücü kurulmalı.' -f $g.Name, [int]($age / 30), $g.DriverDate))
        }
    }
    if ($LastGpuUsed) {
        $S.Add('Oyunun kullandığı kart (son çökme dosyasından): ' + $LastGpuUsed)
        $SysShort.Add('Oyunun kartı : ' + $LastGpuUsed + ' (son çökme dosyasından)')
        if ($LastGpuUsed -eq 'Intel' -and $hasDedicated) {
            $Warnings.Add('Oyun dahili Intel ekran kartında çalışmış; harici kart varken. Windows Grafik ayarlarından GTA5_Enhanced.exe ve FiveM.exe yüksek performansa alınmalı.')
        }
    }

    $GpuPrefLines = @(); $GpuPowerSaving = $false
    $prefKey = Get-Item -LiteralPath "$UserHive\Software\Microsoft\DirectX\UserGpuPreferences"
    if ($prefKey) {
        foreach ($name in $prefKey.Property) {
            if ($name -notmatch '(?i)GTA5_Enhanced\.exe$|\\FiveM[^\\]*\.exe$') { continue }
            $val = "$($prefKey.GetValue($name))"
            $pref = if ($val -match 'GpuPreference=(\d)') { switch ($Matches[1]) { '0' { 'Windows seçsin' } '1' { 'GÜÇ TASARRUFU' } '2' { 'yüksek performans' } default { $Matches[1] } } } else { 'ayarsız' }
            if ($val -match 'GpuPreference=1') { $GpuPowerSaving = $true }
            $GpuPrefLines += ('{0}: {1}' -f (Split-Path $name -Leaf), $pref)
        }
    }
    if ($GpuPrefLines.Count) { $S.Add('Kart tercihi : ' + ($GpuPrefLines -join ', ')) }
    if ($GpuPowerSaving -and $hasDedicated) {
        $Warnings.Add('Windows grafik ayarlarında oyun "güç tasarrufu" kartına alınmış. "Yüksek performans" yapılmalı.')
    }

    $CompatLines = @()
    foreach ($k in "$UserHive\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers",
                   'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers') {
        $key = Get-Item -LiteralPath $k
        if (-not $key) { continue }
        foreach ($name in $key.Property) {
            if ($name -match '(?i)GTA5|FiveM|PlayGTAV|Rockstar') { $CompatLines += ('{0} ({1})' -f (Split-Path $name -Leaf), "$($key.GetValue($name))".Trim('~ ')) }
        }
    }
    if ($CompatLines.Count) {
        $S.Add('Uyumluluk    : ' + ($CompatLines -join ', '))
        $Warnings.Add(('GTA/FiveM için Windows uyumluluk ayarı açık: {0}. Dosyaya sağ tık > Özellikler > Uyumluluk sekmesinden kaldırılmalı.' -f ($CompatLines -join ', ')))
    }

    $GfxShort = $null
    if ($GtaSettings) {
        $gx = $GtaSettings.graphics; $vd = $GtaSettings.video
        $rtOn = "$($gx.Raytracing_Enabled.value)" -eq 'true'
        $tex = switch ("$($gx.TextureQuality.value)") { '0' { 'normal' } '1' { 'yüksek' } '2' { 'çok yüksek' } default { "$($gx.TextureQuality.value)" } }
        $win = switch ("$($vd.Windowed.value)") { '0' { 'tam ekran' } '1' { 'pencere' } '2' { 'kenarlıksız' } default { "$($vd.Windowed.value)" } }
        $GfxShort = '{0}x{1} {2}, ray tracing {3}, doku {4}, FPS sınırı {5}, ölçekleme türü {6}, kare üretimi türü {7}' -f `
            $vd.ScreenWidth.value, $vd.ScreenHeight.value, $win, $(if ($rtOn) { 'AÇIK' } else { 'kapalı' }), $tex,
            $vd.FrameLimit.value, $gx.ResScalingType.value, $gx.FrameGenType.value
        $S.Add('Oyun grafik  : ' + $GfxShort)
        $card = "$($GtaSettings.VideoCardDescription)".Trim()
        $cardMem = $GpuMem[$card]
        if ($rtOn -and $cardMem -and [double]$cardMem -le 8.5GB) {
            $Warnings.Add(('Oyunda ray tracing açık, ekran kartı belleği {0}. Bellek dolup oyun çökebilir; ray tracing kapatılmalı.' -f (Format-GB $cardMem)))
        }
        $drvHave = "$($GtaSettings.VideoDriverDescription)".Trim()
        $drvNeed = "$($GtaSettings.MinimumVideoDriverDescription)".Trim()
        $S.Add(('Oyunun gördüğü sürücü: {0} (oyunun istediği en düşük: {1})' -f $drvHave, $drvNeed))
        if ((Compare-DriverVersion $drvHave $drvNeed) -eq -1) {
            $Warnings.Add(('Ekran kartı sürücüsü ({0}) oyunun istediği en düşük sürümden ({1}) eski. Sürücü güncellenmeli.' -f $drvHave, $drvNeed))
        }
    }

    if ($pfu.Count) {
        $alloc = ($pfu | Measure-Object AllocatedBaseSize -Sum).Sum
        $mode = if ($cs.AutomaticManagedPagefile) { 'Windows yönetiyor' } else { 'elle ayarlı' }
        $line = '{0}, şu an {1:N0} MB ({2})' -f $mode, $alloc, (($pfu | ForEach-Object Name) -join ', ')
        $S.Add('Sanal bellek : ' + $line); $SysShort.Add('Sanal bellek : ' + $line)
        foreach ($p in $pfs) { $S.Add(('  ayar: {0} başlangıç {1} MB, en çok {2} MB' -f $p.Name, $p.InitialSize, $p.MaximumSize)) }
        $manualMax = ($pfs | Where-Object { $_.MaximumSize -gt 0 } | Measure-Object MaximumSize -Sum).Sum
        if (-not $cs.AutomaticManagedPagefile -and $manualMax -and $manualMax -lt 16384 -and $totalRam -lt 33GB) {
            $Warnings.Add(('Sanal bellek elle küçük ayarlanmış (en çok {0:N0} MB). Bellek dolunca oyun çöker; "Windows yönetsin" yapılmalı.' -f $manualMax))
        }
    } else {
        $S.Add('Sanal bellek : KAPALI'); $SysShort.Add('Sanal bellek : KAPALI')
        $Warnings.Add('Sanal bellek (pagefile) kapalı. Bellek dolunca oyun çöker; "Windows yönetsin" olarak açılmalı.')
    }

    $watchDrives = @($env:SystemDrive)
    if ($GamePath) { $watchDrives += $GamePath.Substring(0, 2) }
    foreach ($d in $disks) {
        if (-not $d.Size) { continue }
        $line = '{0} {1} boş / {2}' -f $d.DeviceID, (Format-GB $d.FreeSpace), (Format-GB $d.Size)
        $S.Add('Disk         : ' + $line)
        if ($watchDrives -contains $d.DeviceID) {
            $SysShort.Add('Disk         : ' + $line)
            if ([double]$d.FreeSpace -lt 15GB) { $Warnings.Add(('{0} sürücüsünde az yer var ({1}). FiveM önbelleği ve sanal bellek için en az 15-20 GB boş olmalı.' -f $d.DeviceID, (Format-GB $d.FreeSpace))) }
        }
    }

    $GameDrive = if ($GamePath) { $GamePath.Substring(0, 2).ToUpper() } else { $null }
    $diskOf = @{}
    foreach ($dl in ($watchDrives | Select-Object -Unique)) {
        $part = Get-Partition -DriveLetter $dl[0] | Select-Object -First 1
        if ($part) { $diskOf[$dl.ToUpper()] = "$($part.DiskNumber)" }
    }
    $GameDiskLine = $null
    foreach ($pd in @(Get-PhysicalDisk)) {
        $letters = @($diskOf.Keys | Where-Object { $diskOf[$_] -eq "$($pd.DeviceId)" } | Sort-Object)
        $rel = $null
        if ($IsAdmin) { $rel = $pd | Get-StorageReliabilityCounter }
        $relText = ''
        if ($rel) {
            $relText = ', {0}°C, aşınma %{1}, düzeltilemeyen okuma hatası {2}, {3:N0} saat açık' -f $rel.Temperature, $rel.Wear, $rel.ReadErrorsUncorrected, $rel.PowerOnHours
        }
        $line = '{0} ({1}, {2}, {3:N0} GB), sağlık {4}{5}{6}' -f $pd.FriendlyName, $pd.MediaType, $pd.BusType, ([double]$pd.Size / 1GB),
                $pd.HealthStatus, $relText, $(if ($letters.Count) { '  [' + ($letters -join ' ') + ']' } else { '' })
        $S.Add('Fiziksel disk: ' + $line)
        $name = "$($pd.FriendlyName)".Trim()
        if ($GameDrive -and $letters -contains $GameDrive) {
            $GameDiskLine = $line
            if ("$($pd.MediaType)" -eq 'HDD') { $Warnings.Add(("Oyun HDD üzerinde ($GameDrive). Dünya geç yüklenir, takılma ve çökme olabilir; SSD önerilir.")) }
            if ("$($pd.BusType)" -eq 'USB') { $Warnings.Add(("Oyun harici USB diskte ($GameDrive). Bağlantı anlık kesilirse oyun çöker; iç diske taşınmalı.")) }
        }
        if ($pd.HealthStatus -and "$($pd.HealthStatus)" -ne 'Healthy') { $Warnings.Add(("Disk sağlığı kötü görünüyor: $name ($($pd.HealthStatus)). Yedek alınmalı.")) }
        if ($rel) {
            if ($rel.ReadErrorsUncorrected -gt 0) { $Warnings.Add(("Diskte düzeltilemeyen okuma hatası var: $name ($($rel.ReadErrorsUncorrected)).")) }
            if ($rel.Wear -ge 90) { $Warnings.Add(("SSD ömrünün %$($rel.Wear)'ini kullanmış: $name.")) }
            if ($rel.Temperature -ge 70) { $Warnings.Add(("Disk çok sıcak: $name ($($rel.Temperature)°C).")) }
        }
    }

    if ($avs.Count) {
        $line = ($avs | ForEach-Object displayName | Select-Object -Unique) -join ', '
        $S.Add('Antivirüs    : ' + $line); $SysShort.Add('Antivirüs    : ' + $line)
    }

    $PowerLine = $null
    $pc = (powercfg /getactivescheme) -join ' '
    if ($pc -match '(?i)([0-9a-f]{8}-[0-9a-f-]{27})\s*\(([^)]*)\)') {
        $PowerLine = '{0} ({1})' -f $Matches[2].Trim(), $Matches[1]
        if ($Matches[1] -eq 'a1841308-3541-4fab-bc81-f71556f20b4a') { $Warnings.Add('Güç planı "Güç tasarrufu". Oyun kısılır; "Dengeli" ya da "Yüksek performans" yapılmalı.') }
    }
    $bats = @(Get-CimInstance Win32_Battery)
    if ($bats.Count) {
        $onBattery = @($bats | Where-Object { $_.BatteryStatus -eq 1 }).Count -gt 0
        $PowerLine = "$PowerLine, dizüstü " + $(if ($onBattery) { 'PİLDE' } else { 'şarjda' })
        if ($onBattery) { $Warnings.Add('Dizüstü bilgisayar pilde çalışıyor. Pilde ekran kartı kısılır; oyun şarja takılıyken oynanmalı.') }
    }
    if ($PowerLine) { $S.Add('Güç          : ' + $PowerLine) }

    $Installed = @(foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                                 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                                 "$UserHive\Software\Microsoft\Windows\CurrentVersion\Uninstall\*") {
        Get-ItemProperty -Path $k | Where-Object { $_.DisplayName } | ForEach-Object { [pscustomobject]@{ Name = "$($_.DisplayName)".Trim(); Version = $_.DisplayVersion } }
    })
    $SoftFound = @(@(foreach ($pat in $KnownSoftware.Keys) { if ($Installed | Where-Object { $_.Name -match $pat }) { $KnownSoftware[$pat] } }) | Select-Object -Unique)
    $nahimicSvc = @(Get-Service -Name 'Nahimic*' | Where-Object { $_.Status -eq 'Running' })
    if ($nahimicSvc.Count -and $SoftFound -notcontains 'Nahimic') { $SoftFound = @($SoftFound) + 'Nahimic' }
    $SoftLine = if ($SoftFound.Count) { $SoftFound -join ', ' } else { 'yok' }
    $S.Add('Kurulu (oyuna karışabilen): ' + $SoftLine)
    if ($SoftFound -contains 'Nahimic') {
        $Warnings.Add('Nahimic ses yazılımı kurulu. Oyunların içine girer ve çökmeleriyle bilinir; Hizmetler''den "Nahimic" kapatılıp denenmeli.')
    }
    $vc = @($Installed | Where-Object { $_.Name -match 'Visual C\+\+ (2015|2017|2019|2022|v14).*Redistributable.*x64' })
    $S.Add('Visual C++   : ' + $(if ($vc.Count) { ($vc | ForEach-Object { "$($_.Name)" } | Select-Object -Unique) -join ', ' } else { 'x64 2015-2022 YOK' }))
    if (-not $vc.Count) { $Warnings.Add('Microsoft Visual C++ 2015-2022 (x64) kurulu değil. FiveM için gerekli; Microsoft''un sitesinden kurulmalı.') }

    $running = @(Get-Process | ForEach-Object Name | Select-Object -Unique)
    $openTools = @($KnownProcs.Keys | Where-Object { $running -contains $_ } | ForEach-Object { $KnownProcs[$_] } | Select-Object -Unique)
    $line = if ($openTools.Count) { $openTools -join ', ' } else { 'yok' }
    $S.Add('Açık araçlar : ' + $line); $SysShort.Add('Açık araçlar : ' + $line)
    $gameOpen = (Get-GameProcs).Count -gt 0
    $S.Add('FiveM açık   : ' + $(if ($gameOpen) { 'evet (toplama sırasında)' } else { 'hayır' }))

    $NetFound = New-Object 'System.Collections.Generic.List[string]'
    foreach ($p in $NetProcs.Keys) { if ($running -contains $p) { $NetFound.Add($NetProcs[$p]) } }
    foreach ($svcName in $NetServices.Keys) {
        if ($NetFound -contains $NetServices[$svcName]) { continue }
        if (@(Get-Service -Name $svcName | Where-Object { $_.Status -eq 'Running' }).Count) { $NetFound.Add($NetServices[$svcName] + ' (hizmet)') }
    }
    foreach ($ad in @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match $NetAdapterPattern })) {
        $NetFound.Add(('{0} (ağ bağdaştırıcısı)' -f $ad.InterfaceDescription))
    }
    $NetTools = @($NetFound | Select-Object -Unique)
    $NetLine = if ($NetTools.Count) { $NetTools -join ', ' } else { 'yok' }
    $S.Add('Bağlantı araçları: ' + $NetLine)
    if ($NetTools.Count) {
        $Warnings.Add(('Bağlantı: {0} açık. Sunucuya bağlanamama ya da oyundan düşme yaşıyorsan oyun sırasında kapatıp dene.' -f ($NetTools -join ', ')))
    }

    $smi = @((Join-Path $env:windir 'System32\nvidia-smi.exe'), (Join-Path $env:ProgramFiles 'NVIDIA Corporation\NVSMI\nvidia-smi.exe')) |
           Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($smi) {
        $smiOut = & $smi --query-gpu=name,driver_version,temperature.gpu,power.draw,power.limit,memory.used,memory.total,clocks.gr,clocks.max.gr --format=csv,noheader 2>$null
        if ($smiOut) { $S.Add('NVIDIA anlık : ' + (@($smiOut) -join ' / ')) }
    }

    $memDiag = Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results' } 1 | Select-Object -First 1
    if ($memDiag) {
        $S.Add(('Bellek testi : {0:dd.MM.yyyy} {1}' -f $memDiag.TimeCreated, (($memDiag.Message -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 1)))
    }

    $InstallLines = New-Object 'System.Collections.Generic.List[string]'
    try {
        $dmtf = [Management.ManagementDateTimeConverter]::ToDmtfDateTime($CrashSince)
        $recs = @(Get-CimInstance Win32_ReliabilityRecords -Filter ("TimeGenerated > '{0}'" -f $dmtf) -ErrorAction Stop)
        foreach ($r in ($recs | Sort-Object TimeGenerated -Descending)) {
            $what = $null
            if ($r.SourceName -eq 'MsiInstaller') {
                $what = switch ($r.EventIdentifier) { 11707 { 'kuruldu' } 1033 { 'kuruldu' } 11724 { 'kaldırıldı' } 1034 { 'kaldırıldı' } default { $null } }
            } elseif ($r.SourceName -eq 'Microsoft-Windows-WindowsUpdateClient' -and $r.EventIdentifier -eq 19) { $what = 'güncellendi' }
            if (-not $what) { continue }
            $pn = "$($r.ProductName)".Trim()
            if (-not $pn -or $pn -match 'KB2267602|KB4052623|KB890830|^[0-9A-Z]{12}-') { continue }
            $InstallLines.Add(('{0:dd.MM.yyyy HH:mm}  {1}: {2}' -f $r.TimeGenerated, $what, $pn))
        }
    } catch { $Problems.Add('Güvenilirlik kayıtları okunamadı.') }
    if ($InstallLines.Count) {
        $S.Add('')
        $S.Add(('--- Son {0} günde kurulan / kaldırılan / güncellenen ---' -f $CrashDays))
        foreach ($l in ($InstallLines | Select-Object -First 60)) { $S.Add($l) }
    }

    $DefenderFiles = @()
    if ($IsAdmin) {
        $DefenderFiles = @(Get-MpThreatDetection | Where-Object { $_.InitialDetectionTime -ge $Now.AddDays(-30) } |
            ForEach-Object { $_.Resources } | Where-Object { $_ -match '(?i)FiveM|GTA|Rockstar|CitizenFX' } |
            ForEach-Object { Split-Path ($_ -replace '^[a-z]+:_', '') -Leaf } | Select-Object -Unique)
        if ($DefenderFiles.Count) {
            $S.Add('Defender engelledi: ' + ($DefenderFiles -join ', '))
            $Warnings.Add(('Windows Defender son 30 günde FiveM/oyun dosyası engellemiş: {0}. Dosya eksik kaldıysa FiveM onarılmalı.' -f (($DefenderFiles | Select-Object -First 5) -join ', ')))
        }
    }

    $S.Add('')
    $S.Add('--- FiveM ---')
    $S.Add('Veri klasörü : ' + $DataDir + $(if ($HasFiveM) { '' } else { '  (YOK)' }))
    $S.Add('Kurulum      : ' + $AppDir)
    $S.Add('FiveM build  : ' + $(if ($FiveMBuild) { $FiveMBuild } else { '?' }))
    $S.Add('Oyun         : ' + $(if ($GamePath) { "$GamePath ($GameStore, sürüm $GameExeVersion)" } else { '?' }))
    $S.Add('Eski FiveM   : ' + $(if ($LegacyFiveM) { 'kurulu (Legacy, sunucumuzda kullanılmaz)' } else { 'yok' }))

    if ($LastGame) {
        $S.Add('')
        $S.Add(('--- Son çökmede oyunun içinde yüklü modüller ({0}) ---' -f $LastGame.File.Name))
        foreach ($m in $LastGame.Info.Modules) { $S.Add(('{0,-18} {1}' -f $m.Version, $m.Path)) }
    }
    Write-Text (Join-Path $Work 'sistem.txt') ($S -join "`r`n")

    # ----------------------------------------------------------------------
    #  Windows kayıtları
    # ----------------------------------------------------------------------
    Step 'Windows kayıtları'
    $evApp  = @(Get-Events @{ LogName = 'Application'; Id = 1000, 1002; StartTime = $CrashSince } 300 |
                Where-Object { "$($_.Properties[0].Value)" -match '^(GTA5|FiveM|fivem)' })
    $evLive = @(Get-Events @{ LogName = 'Application'; Id = 1001; StartTime = $Since } 300 |
                Where-Object { $_.Message -match 'LiveKernelEvent' })
    $evTdr  = @(Get-Events @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101; StartTime = $Since })
    $evWhea = @(Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $Since })
    $evPow  = @(Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $Since })
    $evMem  = @(Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Resource-Exhaustion-Detector'; Id = 2004; StartTime = $Since })
    $evBug  = @(Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $CrashSince })

    $Bsods = New-Object 'System.Collections.Generic.List[object]'
    foreach ($ev in $evBug) {
        if ("$($ev.Properties[0].Value)" -match '0x([0-9a-fA-F]{1,8})') {
            $Bsods.Add([pscustomobject]@{ Time = $ev.TimeCreated; Code = [Convert]::ToUInt32($Matches[1], 16) })
        }
    }
    foreach ($ev in $evPow) {
        $bc = 0
        try { $bc = [uint32]"$((([xml]$ev.ToXml()).Event.EventData.Data | Where-Object { $_.Name -eq 'BugcheckCode' }).'#text')" } catch {}
        if (-not $bc) { continue }
        if ($Bsods | Where-Object { [Math]::Abs(($_.Time - $ev.TimeCreated).TotalMinutes) -le 15 }) { continue }
        $Bsods.Add([pscustomobject]@{ Time = $ev.TimeCreated; Code = $bc })
    }

    $WerReports = New-Object 'System.Collections.Generic.List[object]'
    $werRoots = @((Join-Path $LocalDir 'Microsoft\Windows\WER\ReportArchive'), (Join-Path $LocalDir 'Microsoft\Windows\WER\ReportQueue'))
    if ($IsAdmin) { $werRoots += (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportArchive'), (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportQueue') }
    $werDirs = @(foreach ($root in $werRoots) {
        Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -match '(?i)^[a-z0-9]+_(GTA5|FiveM)' -and $_.LastWriteTime -ge $CrashSince }
    }) | Sort-Object LastWriteTime -Descending
    $werBytes = 0
    foreach ($wd in $werDirs) {
        if ($WerReports.Count -ge $WerMaxReports) { break }
        $wf = Join-Path $wd.FullName 'Report.wer'
        if (-not (Test-Path -LiteralPath $wf)) { continue }
        try { $txt = Read-WerText $wf } catch { $Problems.Add("Windows hata raporu okunamadı: $($wd.Name)"); continue }
        $bytes = [Text.Encoding]::UTF8.GetByteCount($txt)
        if ($werBytes + $bytes -gt $WerMaxBytes) { break }
        $werBytes += $bytes
        $type = if ($txt -match '(?m)^EventType=(.+)$') { $Matches[1].Trim() } else { ($wd.Name -split '_')[0] }
        $app = if ($txt -match '(?m)^Sig\[0\]\.Value=(.+)$') { $Matches[1].Trim() } else { '?' }
        $zipName = 'windows-raporlari/{0:yyyy-MM-dd_HH-mm}_{1}.txt' -f $wd.LastWriteTime, ($type -replace '[^\w-]', '')
        Write-Text (Join-Path $Work $zipName) $txt
        $WerReports.Add([pscustomobject]@{ Time = $wd.LastWriteTime; Type = $type; App = $app; ZipName = $zipName })
    }

    $GameCrashes = New-Object 'System.Collections.Generic.List[object]'
    foreach ($d in $GameDumps) {
        $GameCrashes.Add([pscustomobject]@{ Time = $d.Info.Time; Source = 'dosya'; Where = $d.Info.Where
                                            Code = $d.Info.Code; Access = $d.Info.Access; Dump = $d })
    }
    foreach ($ev in $evApp) {
        if ($ev.Id -ne 1000 -or "$($ev.Properties[0].Value)" -notlike 'GTA5*') { continue }
        $exePath = "$($ev.Properties[10].Value)"
        if ($exePath -and $exePath -notmatch 'FiveM') { continue }
        $match = $GameCrashes | Where-Object { $_.Dump -and [Math]::Abs(($_.Time - $ev.TimeCreated).TotalMinutes) -le 3 } |
                 Select-Object -First 1
        if ($match) { $match.Source = 'dosya+windows'; continue }
        $where = '?'
        try { $where = '{0}+0x{1:X}' -f $ev.Properties[3].Value, [Convert]::ToUInt64(("$($ev.Properties[7].Value)" -replace '^0x', ''), 16) } catch {}
        $GameCrashes.Add([pscustomobject]@{ Time = $ev.TimeCreated; Source = 'windows'; Where = $where
                                            Code = "$($ev.Properties[6].Value)".ToUpper().PadLeft(8, '0'); Access = $null; Dump = $null })
    }
    $LastCrash = $GameCrashes | Sort-Object Time -Descending | Select-Object -First 1
    $ExtraTimes = @($LauncherCrashes | Where-Object { $lt = $_; -not ($GameCrashes | Where-Object { [Math]::Abs(($_.Time - $lt).TotalMinutes) -le 3 }) })
    $extra = $ExtraTimes.Count
    $crashCount = $GameCrashes.Count + $extra
    $CrashNotes = New-Object 'System.Collections.Generic.List[string]'
    if ($crashCount) {
        $CrashNotes.Add(('Son {0} günde {1} oyun çökmesi ({2} çökme dosyası, {3} yalnızca Windows kaydında, {4} yalnızca launcher logunda).' -f
            $CrashDays, $crashCount, $GameDumps.Count, @($GameCrashes | Where-Object Source -eq 'windows').Count, $extra))
    }
    foreach ($g in @($GameCrashes | Group-Object Where | Where-Object { $_.Count -gt 1 } | Sort-Object Count -Descending)) {
        $CrashNotes.Add(('Aynı yerde {0} kez çökmüş: {1} ({2})' -f $g.Count, $g.Name, (Get-ExceptionName $g.Group[0].Code)))
    }
    if ($Bsods.Count) {
        $kinds = @($Bsods | Group-Object { Get-BugcheckName $_.Code } | Sort-Object Count -Descending |
                   ForEach-Object { if ($_.Count -gt 1) { '{0} ({1} kez)' -f $_.Name, $_.Count } else { $_.Name } })
        $CrashNotes.Add(('Son {0} günde {1} mavi ekran: {2}.' -f $CrashDays, $Bsods.Count, ($kinds -join ', ')))
    }
    if ($CrashNotes.Count) { $Warnings.InsertRange(0, $CrashNotes) }

    $gpuHangs = $evTdr.Count + $evLive.Count
    if ($gpuHangs) { $Warnings.Add(("Ekran kartı sürücüsü son $Days günde $gpuHangs kez yanıt vermeyi bırakmış (TDR). Sebep: sürücü, overclock, ısı ya da güç.")) }
    if ($evWhea.Count) { $Warnings.Add(("Son $Days günde $($evWhea.Count) donanım hatası kaydı (WHEA). Overclock/XMP, ısı ya da donanım arızası olabilir.")) }
    if ($evMem.Count) { $Warnings.Add(("Windows son $Days günde $($evMem.Count) kez bellek yetmedi dedi. Sanal bellek büyütülmeli, arka plandaki programlar kapatılmalı.")) }
    if ($evPow.Count) { $Warnings.Add(("Bilgisayar son $Days günde $($evPow.Count) kez aniden kapanmış/yeniden başlamış (Kernel-Power 41). Güç kaynağı ya da ısı olabilir.")) }

    $E = New-Object 'System.Collections.Generic.List[string]'
    $sections = [ordered]@{
        'FiveM/GTA uygulama çökmeleri (Application 1000/1002)' = $evApp
        'Ekran kartı sürücüsü durması (Display 4101)'           = $evTdr
        'Ekran kartı donması (LiveKernelEvent)'                  = $evLive
        'Donanım hataları (WHEA-Logger)'                         = $evWhea
        'Bellek yetmedi (Resource-Exhaustion 2004)'              = $evMem
        'Ani kapanma (Kernel-Power 41)'                          = $evPow
        'Mavi ekran (BugCheck 1001)'                             = $evBug
    }
    foreach ($title in $sections.Keys) {
        $list = @($sections[$title])
        $E.Add(('=== {0}: {1} ===' -f $title, $list.Count))
        foreach ($ev in ($list | Select-Object -First 15)) {
            $E.Add(('[{0:dd.MM.yyyy HH:mm:ss}] olay {1}' -f $ev.TimeCreated, $ev.Id))
            $msg = @(($ev.Message -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 12)
            foreach ($l in $msg) { $E.Add('    ' + $l.Trim()) }
        }
        $E.Add('')
    }
    $E.Add(('=== Windows hata raporları (zip''te windows-raporlari/): {0} ===' -f $WerReports.Count))
    foreach ($w in $WerReports) { $E.Add(('[{0:dd.MM.yyyy HH:mm}] {1} {2}  {3}' -f $w.Time, $w.Type, $w.App, $w.ZipName)) }
    if (-not $IsAdmin) { $E.Add('(Yönetici izni olmadığı için ProgramData\Microsoft\Windows\WER okunmadı.)') }
    Write-Text (Join-Path $Work 'olaylar.txt') ($E -join "`r`n")
    $EventsShort = 'FiveM/GTA uygulama çökmesi (son {5} gün): {0}, mavi ekran: {7}, Windows hata raporu: {8} · Son {6} günde ekran sürücüsü durması: {1}, donanım hatası: {2}, bellek yetmedi: {3}, ani kapanma: {4}' -f `
        $evApp.Count, $gpuHangs, $evWhea.Count, $evMem.Count, $evPow.Count, $CrashDays, $Days, $Bsods.Count, $WerReports.Count

    if (-not $IsAdmin) {
        $Problems.Add('Yönetici izni yok: mavi ekran dosyaları, disk sağlığı, ProgramData''daki Windows hata raporları ve Defender geçmişi okunmadı.')
    }

    if ($Problems.Count) { Write-Text (Join-Path $Work 'arac-hatalari.txt') ($Problems -join "`r`n") }

    # ----------------------------------------------------------------------
    #  Özet ve zip
    # ----------------------------------------------------------------------
    function Build-Summary {
        $Out = New-Object 'System.Collections.Generic.List[string]'
        $Out.Add('WORLD ROLEPLAY - ÇÖKME / LOG RAPORU')
        $Out.Add(('Oluşturma   : {0:dd.MM.yyyy HH:mm}   (log toplayıcı sürüm {1})' -f $Now, $ToolVersion))
        $Out.Add('Oyuncu notu : ' + $(if ($Note) { $Note } else { '-' }))
        $Out.Add('Yetki       : ' + $(if ($IsAdmin) { 'yönetici' } elseif ($AdminDeclined) { 'normal (oyuncu yönetici izni vermedi; mavi ekran dosyası, disk sağlığı, Defender okunmadı)' } else { 'normal' }))
        $Out.Add('')
        $Out.Add('== OLASI SEBEPLER ==')
        if ($Warnings.Count) { foreach ($w in $Warnings) { $Out.Add('! ' + $w) } }
        else { $Out.Add('Belirgin bir sorun görünmüyor.') }
        $Out.Add('')
        $Out.Add(('== OYUN ÇÖKMELERİ (son {0} gün) ==' -f $CrashDays))
        if ($GameCrashes.Count) {
            $Out.Add(('{0,-16}  {1,-13}  {2,-30}  {3}' -f 'Tarih', 'Kaynak', 'Çöken yer', 'Hata'))
            foreach ($c in ($GameCrashes | Sort-Object Time -Descending | Select-Object -First 30)) {
                $err = Get-ExceptionName $c.Code
                if ($c.Access) { $err += ' - ' + $c.Access }
                $inZip = if ($c.Dump -and $c.Dump.InZip) { '  [zip''te]' } else { '' }
                $Out.Add(('{0:dd.MM.yyyy HH:mm}  {1,-13}  {2,-30}  {3}{4}' -f $c.Time, $c.Source, $c.Where, $err, $inZip))
            }
            $Out.Add('Kaynak: dosya = çökme dosyası (.dmp), windows = Windows olay kaydı (dosya oluşmamış).')
        } else {
            $Out.Add('Kayıtlı oyun çökmesi yok. Oyun donup kapandıysa, siyah ekranda kaldıysa ya da sunucudan atıldıysa bunu yetkiliye yaz.')
        }
        if ($ExtraTimes.Count) {
            $Out.Add(('Yalnızca launcher logunda görünen çökme anları: {0}' -f (($ExtraTimes | Sort-Object -Descending | ForEach-Object { $_.ToString('dd.MM HH:mm') }) -join ', ')))
        }
        if ($Bsods.Count -or $BsodFiles.Count) {
            $Out.Add('')
            $Out.Add(('== MAVİ EKRAN (son {0} gün) ==' -f $CrashDays))
            foreach ($b in ($Bsods | Sort-Object Time -Descending | Select-Object -First 10)) {
                $Out.Add(('{0:dd.MM.yyyy HH:mm}  {1}' -f $b.Time, (Get-BugcheckName $b.Code)))
            }
            if ($BsodFiles.Count) {
                $bz = $Dumps | Where-Object { $_.Kind -eq 'mavi-ekran' } | Select-Object -First 1
                $Out.Add(('Mavi ekran dosyası: {0} adet, en yenisi {1}{2}' -f $BsodFiles.Count, $BsodFiles[0].Name,
                          $(if ($bz -and $bz.InZip) { ' (zip''te, WinDbg ile !analyze -v)' } else { ' (zip''e konmadı)' })))
            }
        }
        if ($LaunchDumps.Count) {
            $Out.Add('')
            $Out.Add(('== LAUNCHER (FiveM.exe) ÇÖKMELERİ: {0} ==' -f $LaunchDumps.Count))
            foreach ($g in ($LaunchDumps | Group-Object { $_.Info.Where } | Sort-Object Count -Descending)) {
                $last = ($g.Group | Sort-Object { $_.Info.Time } -Descending | Select-Object -First 1).Info.Time
                $Out.Add(('{0,2} kez  {1,-24}  son: {2:dd.MM.yyyy HH:mm}' -f $g.Count, $g.Name, $last))
            }
            $Out.Add('Launcher çökmeleri oyun çökmelerinden ayrı sayılır.')
        }
        $Out.Add('')
        $gtaVer = $GameExeVersion
        if ($LastGame) {
            $gtaMod = $LastGame.Info.Modules | Where-Object { $_.Path -like '*GTA5_Enhanced.exe' } | Select-Object -First 1
            if ($gtaMod -and $gtaMod.Version) { $gtaVer = $gtaMod.Version }
        }
        if ($LastCrash) {
            $Out.Add('== SON OYUN ÇÖKMESİ ==')
            $Out.Add(('Zaman        : {0:dd.MM.yyyy HH:mm:ss}  (kaynak: {1})' -f $LastCrash.Time, $LastCrash.Source))
            $Out.Add('Çöken yer    : ' + $LastCrash.Where + '  ' + (Get-ExceptionName $LastCrash.Code))
            if ($LastCrash.Dump) {
                $Out.Add('Dosya        : ' + $LastCrash.Dump.ZipName + $(if ($LastCrash.Dump.InZip) { '' } else { ' (zip''e sığmadı)' }))
            }
            $Out.Add('Oyun sürümü  : ' + $(if ($gtaVer) { $gtaVer } else { '?' }) + $(if ($FiveMBuild) { "   FiveM build $FiveMBuild" } else { '' }))
            if ($LastGame) {
                $Out.Add(('Ek modüller  : {0}(en yeni çökme dosyasından, {1:dd.MM HH:mm})' -f $(if ($LastForeign.Count) { '' } else { 'yok ' }), $LastGame.Info.Time))
                foreach ($f in $LastForeign) { $Out.Add('  ' + $f) }
            }
            $tail = Get-LogTail $LastCrash.Time
            if ($tail) {
                $Out.Add(('Çökmeden önceki son log satırları ({0}):' -f $tail.Name))
                foreach ($l in $tail.Lines) { $Out.Add('  ' + $l) }
            } else {
                $Out.Add('Bu çökmenin oturum logu yok: FiveM yalnızca son birkaç oturumun logunu tutar. Araç çöktükten hemen sonra çalıştırılmalı.')
            }
            $Out.Add('')
        } else {
            $tail = Get-LogTail $null 12
            if ($tail) {
                $Out.Add(('== SON OTURUMUN SON LOG SATIRLARI ({0}) ==' -f $tail.Name))
                foreach ($l in $tail.Lines) { $Out.Add('  ' + $l) }
                $Out.Add('')
            }
        }
        $Out.Add('== SİSTEM ==')
        foreach ($l in $SysShort) { $Out.Add($l) }
        $Out.Add('FiveM        : ' + $(if ($HasFiveM) { "build $FiveMBuild" } else { 'BULUNAMADI' }) +
               $(if ($GamePath) { "   Oyun: $GameStore, sürüm $GameExeVersion" } else { '' }) +
               $(if ($LegacyFiveM) { '   (eski FiveM de kurulu)' } else { '' }))
        if ($GfxShort) { $Out.Add('Oyun grafik  : ' + $GfxShort) }
        if ($GameDiskLine) { $Out.Add('Oyun diski   : ' + $GameDiskLine) }
        if ($PowerLine) { $Out.Add('Güç          : ' + $PowerLine) }
        $Out.Add('Bağlantı     : ' + $NetLine)
        $Out.Add('Kurulu       : ' + $SoftLine + '   (oyuna karışabilen yazılımlar)')
        if ($InstallLines.Count) {
            $Out.Add(('Son {0} günde kurulan / güncellenen (en yeni 8; hepsi sistem.txt''de):' -f $CrashDays))
            foreach ($l in ($InstallLines | Select-Object -First 8)) { $Out.Add('  ' + $l) }
        }
        $Out.Add('')
        $Out.Add('== WINDOWS KAYITLARI ==')
        $Out.Add($EventsShort)
        $Out.Add('')
        $Out.Add('== ZİP İÇERİĞİ ==')
        $Out.Add('OZET.txt       bu dosya')
        $Out.Add('sistem.txt     donanım, sürücüler, diskler, kurulumlar, son çökmedeki modüllerin tam listesi')
        $Out.Add('olaylar.txt    Windows olay kayıtları (çökme, mavi ekran, sürücü, donanım, bellek)')
        $Out.Add('klasorler.txt  FiveM mods/asi klasörleri, oyun klasöründeki standart dışı dosyalar')
        $Out.Add('loglar/        FiveM logları (oyun, launcher, cef)')
        $Out.Add('cokmeler/      en yeni çökme dosyaları; yığın için: python -I tools/crash_sig.py cokmeler/oyun')
        $Out.Add('               mavi-ekran/ varsa en yeni Windows mavi ekran dosyası')
        $Out.Add('windows-raporlari/  Windows hata raporları (Report.wer; yüklü modüller dahil)')
        $Out.Add('ayarlar/       FiveM config.toml, GTA grafik ayarları (gta-settings.xml)')
        ($Out -join "`r`n") + "`r`n"
    }

    Step 'Zip hazırlanıyor'
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    function New-Zip {
        Write-Text (Join-Path $Work 'OZET.txt') (Build-Summary)
        Remove-Item -LiteralPath $ZipPath -Force
        $zip = [IO.Compression.ZipFile]::Open($ZipPath, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($file in [IO.Directory]::GetFiles($Work, '*', [IO.SearchOption]::AllDirectories)) {
                $entry = $file.Substring($Work.Length).TrimStart('\').Replace('\', '/')
                [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $file, $entry, [IO.Compression.CompressionLevel]::Optimal)
            }
        } finally { $zip.Dispose() }
        (Get-Item -LiteralPath $ZipPath).Length
    }
    $size = New-Zip
    $newestGame = $Dumps | Where-Object { $_.Kind -eq 'oyun' -and $_.InZip } | Sort-Object { $_.File.LastWriteTime } -Descending | Select-Object -First 1
    $removable = @($Dumps | Where-Object InZip | Sort-Object @{ Expression = {
            if ($_.Kind -eq 'launcher') { 0 } elseif ($_ -eq $newestGame) { 3 } elseif ($_.Kind -eq 'mavi-ekran') { 2 } else { 1 } } },
        @{ Expression = { $_.File.LastWriteTime } })
    foreach ($d in $removable) {
        if ($size -le $ZipLimit) { break }
        Remove-Item -LiteralPath (Join-Path $Work $d.ZipName) -Force
        $d.InZip = $false
        $size = New-Zip
    }
    Remove-Item -LiteralPath $Work -Recurse -Force

    # ----------------------------------------------------------------------
    #  Sonuç
    # ----------------------------------------------------------------------
    Write-Host ''
    if ($Warnings.Count) {
        Write-Host '  Bulunan olası sebepler:' -ForegroundColor Yellow
        foreach ($w in $Warnings) { Write-Host ('   - ' + $w) -ForegroundColor Yellow }
        Write-Host ''
    }
    Write-Host '  HAZIR!' -ForegroundColor Green
    Write-Host ('  Dosya: {0}  ({1:N1} MB)' -f $ZipPath, ($size / 1MB)) -ForegroundColor Green
    Write-Host ''

    $sendAs = $null
    if ($Quiet) { $sendAs = $env:WRP_SEND_AS }
    elseif ($RelayUrl) {
        $ans = Read-Host '  Zip yetkililere gönderilsin mi? (E/H)'
        if ($ans -match '^\s*[eEyY]') {
            for ($try = 0; $try -lt 2 -and -not $sendAs; $try++) {
                $name = (Read-Host '  Discord kullanıcı adın').Trim().TrimStart('@')
                if ($name.Length -ge 2 -and $name.Length -le 37) { $sendAs = $name }
                else { Write-Host '  Kullanıcı adı 2-37 karakter olmalı.' -ForegroundColor DarkYellow }
            }
        }
    }
    $sent = $false
    if ($sendAs -and $RelayUrl) {
        Step 'Gönderiliyor'
        $result = Send-Zip $ZipPath $sendAs
        if ($result -eq 'ok') {
            $sent = $true
            Write-Host '  Gönderildi. Yetkililer inceleyip Discord''dan sana dönecek.' -ForegroundColor Green
        } else {
            $why = switch ($result) {
                'cooldown' { 'Az önce gönderdin; birkaç dakika sonra yeniden dene.' }
                'daily'    { 'Bugün için gönderme sınırına ulaştın.' }
                'busy'     { 'Şu an çok fazla gönderim var.' }
                'size'     { 'Dosya çok büyük.' }
                'discord'  { 'Discord''a iletilemedi.' }
                default    { 'Bağlantı ya da sunucu sorunu.' }
            }
            Write-Host ('  Gönderilemedi: {0}' -f $why) -ForegroundColor Yellow
        }
    }
    if (-not $sent) {
        $copied = $false
        if (-not $Quiet) {
            try { Set-Clipboard -LiteralPath $ZipPath -ErrorAction Stop; $copied = $true } catch {}
        }
        if ($copied) {
            Write-Host "  Dosya panoya kopyalandı. Discord'da destek kanalını aç, Ctrl+V yap, gönder." -ForegroundColor White
        } else {
            Write-Host "  Bu dosyayı Discord'da destek kanalına sürükleyip bırak." -ForegroundColor White
        }
        if (-not $Quiet) { Start-Process explorer.exe -ArgumentList ('/select,"{0}"' -f $ZipPath) }
    }
    Write-Host ''
}
catch {
    Write-Host ''
    Write-Host '  Bir hata oldu. Bu pencerenin ekran görüntüsünü yetkiliye gönder:' -ForegroundColor Red
    Write-Host ('  ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host ('  ' + $_.InvocationInfo.PositionMessage) -ForegroundColor DarkGray
    Write-Host ''
}
if (-not $Quiet -and ($Elevated -or $FromFile)) { [void](Read-Host '  Kapatmak için Enter''a bas') }
if ($OldTitle -and -not $Elevated) { try { $Host.UI.RawUI.WindowTitle = $OldTitle } catch {} }
}
