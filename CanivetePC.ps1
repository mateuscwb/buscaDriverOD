<#
.SYNOPSIS
    Canivete Suíço Odistinto - toolkit interativo para técnicos de TI.

.DESCRIPTION
    Instalação de programas (perfis Básico e Desenvolvedor), PowerShell 7,
    Python/Node.js, atualizações (Windows, drivers, programas), segurança
    (antivírus, antimalware, debloat), reparos (DISM, SFC, CHKDSK...),
    diagnóstico de eventos, rede, renomear computador e ingressar em domínio.

.NOTES
    Compatível com Windows PowerShell 5.1 e PowerShell 7+.
    Alvo: Windows 10 / 11 e Windows Server 2016+ com acesso à internet.
    Execute pelo arquivo Iniciar.cmd (eleva para Administrador sozinho).
#>

[CmdletBinding()]
param(
    [switch]$SoFuncoes,       # só carrega as funções (usado pela janela do Canivete Suíço Odistinto)
    [string]$Menu,            # abre direto um menu (ex.: Menu-Repair) e fecha ao voltar
    [switch]$SemPreparacao    # não mexe em energia/relógio (a janela já cuidou disso)
)

$Script:Version = '2.0.0'
$Script:UrlInstalar = 'https://raw.githubusercontent.com/mateuscwb/buscaDriverOD/main/instalar.ps1'

# =====================================================================
#  CONFIGURAÇÕES  (altere aqui conforme sua preferência: $true / $false)
# =====================================================================
$Script:Config = @{
    ManterAcordado            = $true   # não suspender/hibernar/desligar disco enquanto o script estiver aberto
    ManterTelaLigada          = $true   # não apagar a tela nem bloquear por inatividade
    TampaNaoSuspende          = $true   # notebook: fechar a tampa não suspende
    BloquearReinicioWU        = $true   # Windows Update não reinicia o PC sozinho durante o uso
    SincronizarRelogio        = $true   # conferir e corrigir data/hora (evita erros de HTTPS/winget)
    DesativarQuickEdit        = $true   # clicar na janela não pausa o script
    PontoRestauracaoAoIniciar = $false  # criar ponto de restauração toda vez que abrir
    EspacoMinimoGB            = 10      # avisar se o disco do sistema tiver menos que isso livre
}

# =====================================================================
#  ELEVAÇÃO
# =====================================================================
function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not $SoFuncoes -and -not (Test-IsAdmin)) {
    if ($PSCommandPath) {
        Write-Host 'Solicitando permissão de Administrador...' -ForegroundColor Yellow
        $psExe = (Get-Process -Id $PID).Path
        $extras = ''
        if ($Menu) { $extras += " -Menu $Menu" }
        if ($SemPreparacao) { $extras += ' -SemPreparacao' }
        Start-Process -FilePath $psExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"$extras" -Verb RunAs
        exit
    }
    Write-Host 'Este script precisa ser executado como Administrador.' -ForegroundColor Red
    Write-Host 'Abra o PowerShell com "Executar como administrador" e rode novamente.' -ForegroundColor Yellow
    return
}

# =====================================================================
#  CONFIGURAÇÃO GLOBAL
# =====================================================================
$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'   # deixa Invoke-WebRequest muito mais rápido no PS 5.1
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
try { Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force -ErrorAction SilentlyContinue } catch {}
if (-not $SoFuncoes) { try { $Host.UI.RawUI.WindowTitle = "Canivete Suíço Odistinto v$Script:Version" } catch {} }

$Script:RootDir     = Join-Path $env:ProgramData 'CanivetePC'
$Script:DownloadDir = Join-Path $Script:RootDir 'Downloads'
$Script:LogDir      = Join-Path $Script:RootDir 'Logs'
foreach ($d in @($Script:RootDir, $Script:DownloadDir, $Script:LogDir)) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}
$Script:LogFile = Join-Path $Script:LogDir ("canivete_{0:yyyyMMdd_HHmmss}.log" -f (Get-Date))
if (-not $SoFuncoes) { try { Start-Transcript -Path $Script:LogFile -Append | Out-Null } catch {} }

$Script:RebootNeeded  = $false
$Script:WingetPath    = $null
$Script:WingetTried   = $false
$Script:HasInternet   = $null
$Script:Results       = New-Object System.Collections.Generic.List[object]
$Script:Desktop       = [Environment]::GetFolderPath('Desktop')

# Códigos de saída do winget considerados sucesso
$Script:WingetOkCodes = @(
    0,
    -1978335189,  # 0x8A15002B  nenhuma atualização aplicável (já está na última versão)
    -1978335135,  # 0x8A150061  pacote já instalado
    -1978334967,  # 0x8A150109  reinício necessário para concluir
    -1978334966,  # 0x8A15010A  reinício necessário
    3010, 1641
)

# =====================================================================
#  INTERFACE (helpers)
# =====================================================================
function Write-Line  { Write-Host ('  ' + ('-' * 66)) -ForegroundColor DarkGray }
function Write-Ok    { param([string]$m) Write-Host "  [OK] $m" -ForegroundColor Green }
function Write-Warn  { param([string]$m) Write-Host "  [!]  $m" -ForegroundColor Yellow }
function Write-Fail  { param([string]$m) Write-Host "  [X]  $m" -ForegroundColor Red }
function Write-Info  { param([string]$m) Write-Host "  [i]  $m" -ForegroundColor Cyan }
function Write-Step  { param([string]$m) Write-Host "`n  >> $m" -ForegroundColor Magenta }

function Wait-Key {
    Write-Host ''
    Read-Host '  Pressione ENTER para continuar' | Out-Null
}

function Confirm-Action {
    param([string]$Message, [bool]$DefaultYes = $true)
    $suffix = if ($DefaultYes) { '[S/n]' } else { '[s/N]' }
    $r = Read-Host "  $Message $suffix"
    if ([string]::IsNullOrWhiteSpace($r)) { return $DefaultYes }
    return (@('s', 'sim', 'y', 'yes') -contains $r.Trim().ToLower())
}

function Get-SystemInfo {
    $os  = Get-CimInstance Win32_OperatingSystem
    $cs  = Get-CimInstance Win32_ComputerSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $arch = switch ([int]$cpu.Architecture) {
        12      { 'arm64' }
        9       { 'x64' }
        default { if ([Environment]::Is64BitOperatingSystem) { 'x64' } else { 'x86' } }
    }
    $ubr = $null
    try { $ubr = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).UBR } catch {}
    $disp = $null
    try { $disp = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).DisplayVersion } catch {}
    $Script:Sys = [pscustomobject]@{
        OS           = ($os.Caption -replace '^Microsoft\s+', '')
        Build        = [int]$os.BuildNumber
        UBR          = $ubr
        DisplayVer   = $disp
        Arch         = $arch
        SKU          = [int]$os.OperatingSystemSKU
        ProductType  = [int]$os.ProductType      # 1 = estação, 2 = DC, 3 = servidor
        Domain       = $cs.Domain
        PartOfDomain = [bool]$cs.PartOfDomain
        Manufacturer = $cs.Manufacturer
        Model        = $cs.Model
        RAMGB        = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
        CPU          = $cpu.Name
        LastBoot     = $os.LastBootUpTime
    }
}

function Test-Internet {
    try {
        $r = Invoke-WebRequest -Uri 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 6 -ErrorAction Stop
        if ($r.StatusCode -eq 200) { return $true }
    } catch {}
    try { [void][Net.Dns]::GetHostAddresses('www.google.com'); return $true } catch { return $false }
}

function Test-PendingReboot {
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { return $true }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { return $true }
    return $Script:RebootNeeded
}

function Show-Header {
    Clear-Host
    $i = $Script:Sys
    $net = if ($Script:HasInternet) { 'OK' } else { 'SEM CONEXÃO' }
    $wg  = if (Find-Winget) { 'OK' } else { 'ausente' }
    $dom = if ($i.PartOfDomain) { "Domínio: $($i.Domain)" } else { "Grupo de trabalho: $($i.Domain)" }
    $ver = if ($i.DisplayVer) { " $($i.DisplayVer)" } else { '' }
    Write-Host ''
    Write-Host '  ==================================================================' -ForegroundColor DarkCyan
    Write-Host "              CANIVETE SUÍÇO ODISTINTO   v$Script:Version" -ForegroundColor White
    Write-Host '  ==================================================================' -ForegroundColor DarkCyan
    Write-Host ("  PC: {0}    Usuário: {1}" -f $env:COMPUTERNAME, $env:USERNAME) -ForegroundColor Gray
    Write-Host ("  {0}{1} (build {2}.{3}) {4}" -f $i.OS, $ver, $i.Build, $i.UBR, $i.Arch) -ForegroundColor Gray
    Write-Host ("  {0}    Internet: {1}    winget: {2}" -f $dom, $net, $wg) -ForegroundColor Gray
    if (Test-PendingReboot) { Write-Host '  ** REINICIALIZAÇÃO PENDENTE **' -ForegroundColor Yellow }
    Write-Host '  ==================================================================' -ForegroundColor DarkCyan
}

function Show-Menu {
    param([string]$Title, [string[]]$Options, [string]$BackLabel = 'Voltar')
    Show-Header
    Write-Host ''
    Write-Host "  $Title" -ForegroundColor Cyan
    Write-Line
    for ($n = 0; $n -lt $Options.Count; $n++) {
        if ($Options[$n] -eq '-') { Write-Line; continue }
        Write-Host ("  [{0,2}] {1}" -f ($n + 1), $Options[$n])
    }
    Write-Line
    Write-Host "  [ 0] $BackLabel" -ForegroundColor DarkYellow
    Write-Host ''
    return (Read-Host '  Escolha uma opção').Trim()
}

function ConvertFrom-Selection {
    param([string]$Text, [int]$Max)
    $out = New-Object System.Collections.Generic.List[int]
    foreach ($part in ($Text -split '[,; ]+')) {
        if ($part -match '^\d+$') {
            $n = [int]$part
            if ($n -ge 1 -and $n -le $Max -and -not $out.Contains($n)) { $out.Add($n) }
        } elseif ($part -match '^(\d+)-(\d+)$') {
            for ($n = [int]$Matches[1]; $n -le [int]$Matches[2]; $n++) {
                if ($n -ge 1 -and $n -le $Max -and -not $out.Contains($n)) { $out.Add($n) }
            }
        }
    }
    return $out.ToArray()
}

function Request-Restart {
    if (Test-PendingReboot) {
        Write-Warn 'Uma reinicialização é necessária para concluir algumas alterações.'
        if (Confirm-Action 'Reiniciar o computador agora?' $false) {
            Restore-WorkMode
            try { Stop-Transcript | Out-Null } catch {}
            Restart-Computer -Force
        }
    }
}

# =====================================================================
#  UTILITÁRIOS (download, execução, PATH)
# =====================================================================
function Update-SessionPath {
    $m = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $u = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$m;$u"
}

function Invoke-Exe {
    # Executa um programa mostrando a saída direto no console e devolve o código de saída
    param([string]$File, [string]$Arguments)
    try {
        if ([string]::IsNullOrWhiteSpace($Arguments)) {
            $p = Start-Process -FilePath $File -Wait -NoNewWindow -PassThru -ErrorAction Stop
        } else {
            $p = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -NoNewWindow -PassThru -ErrorAction Stop
        }
        return [int]$p.ExitCode
    } catch {
        Write-Fail "Falha ao executar $File : $($_.Exception.Message)"
        return -1
    }
}

function Get-Download {
    param([string]$Url, [string]$FileName)
    $dest = Join-Path $Script:DownloadDir $FileName
    if (Test-Path $dest) { Remove-Item $dest -Force -ErrorAction SilentlyContinue }
    Write-Info "Baixando $FileName ..."
    $ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'
    try {
        Invoke-WebRequest -Uri $Url -OutFile $dest -UseBasicParsing -UserAgent $ua -ErrorAction Stop
    } catch {
        try {
            $wc = New-Object Net.WebClient
            $wc.Headers.Add('User-Agent', $ua)
            $wc.DownloadFile($Url, $dest)
        } catch {
            try { Start-BitsTransfer -Source $Url -Destination $dest -ErrorAction Stop }
            catch { Write-Fail "Falha no download: $($_.Exception.Message)"; return $null }
        }
    }
    if ((Test-Path $dest) -and ((Get-Item $dest).Length -gt 0)) { return $dest }
    Write-Fail 'Arquivo baixado está vazio.'
    return $null
}

function Start-RemoteScriptWindow {
    # Abre um script remoto (irm | iex) em uma NOVA janela, para não derrubar este menu
    param([string]$Url, [switch]$Wait)
    $cmd = "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; & ([scriptblock]::Create((Invoke-RestMethod '$Url')))"
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if ($Wait) {
        Start-Process -FilePath $psExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$cmd`"" -Wait
    } else {
        Start-Process -FilePath $psExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$cmd`""
    }
}

# =====================================================================
#  WINGET / CHOCOLATEY
# =====================================================================
function Find-Winget {
    $c = Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path $alias) { return $alias }
    try {
        $pkg = Get-AppxPackage -Name 'Microsoft.DesktopAppInstaller' -ErrorAction Stop | Sort-Object Version -Descending | Select-Object -First 1
        if ($pkg) {
            $p = Join-Path $pkg.InstallLocation 'winget.exe'
            if (Test-Path $p) { return $p }
        }
    } catch {}
    return $null
}

function Install-Winget {
    param([switch]$Force)
    Write-Step 'Instalando / reparando o winget'

    if (-not $Force) {
        Write-Info 'Tentativa 1: registrar o App Installer já existente...'
        try {
            Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop
            if (Find-Winget) { Write-Ok 'winget registrado.'; return $true }
        } catch {}
    }

    Write-Info 'Tentativa 2: módulo oficial Microsoft.WinGet.Client (Repair-WinGetPackageManager)...'
    try {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers -ErrorAction Stop | Out-Null
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted -ErrorAction SilentlyContinue
        Install-Module -Name Microsoft.WinGet.Client -Force -AllowClobber -Scope AllUsers -ErrorAction Stop | Out-Null
        Import-Module Microsoft.WinGet.Client -ErrorAction Stop
        Repair-WinGetPackageManager -AllUsers -Latest -ErrorAction Stop | Out-Null
        if (Find-Winget) { Write-Ok 'winget instalado via Repair-WinGetPackageManager.'; return $true }
    } catch { Write-Warn "Módulo falhou: $($_.Exception.Message)" }

    Write-Info 'Tentativa 3: instalação manual do pacote MSIX + dependências...'
    $a = $Script:Sys.Arch
    $deps = @(
        @{ Url = "https://aka.ms/Microsoft.VCLibs.$a.14.00.Desktop.appx"; File = "VCLibs.$a.appx" },
        @{ Url = "https://github.com/microsoft/microsoft-ui-xaml/releases/download/v2.8.6/Microsoft.UI.Xaml.2.8.$a.appx"; File = "UIXaml.$a.appx" }
    )
    foreach ($d in $deps) {
        $f = Get-Download $d.Url $d.File
        if ($f) { try { Add-AppxPackage -Path $f -ErrorAction Stop } catch { Write-Warn "Dependência: $($_.Exception.Message)" } }
    }
    $bundle = Get-Download 'https://aka.ms/getwinget' 'winget.msixbundle'
    if ($bundle) {
        try { Add-AppxPackage -Path $bundle -ErrorAction Stop } catch { Write-Warn $_.Exception.Message }
    }
    Start-Sleep -Seconds 3
    if (Find-Winget) { Write-Ok 'winget instalado.'; return $true }
    Write-Fail 'Não foi possível instalar o winget neste sistema. O Chocolatey será usado como alternativa.'
    return $false
}

function Get-Winget {
    if ($Script:WingetPath -and (Test-Path $Script:WingetPath)) { return $Script:WingetPath }
    $p = Find-Winget
    if (-not $p -and -not $Script:WingetTried) {
        $Script:WingetTried = $true
        Write-Warn 'winget não encontrado.'
        [void](Install-Winget)
        $p = Find-Winget
    }
    if ($p) {
        $Script:WingetPath = $p
        if (-not $Script:WingetSourcesOk) {
            $Script:WingetSourcesOk = $true
            Write-Info 'Atualizando fontes do winget...'
            [void](Invoke-Exe $p 'source update')
        }
    }
    return $p
}

function Get-Choco {
    $c = Get-Command choco.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    $p = Join-Path $env:ProgramData 'chocolatey\bin\choco.exe'
    if (Test-Path $p) { return $p }
    return $null
}

function Initialize-Choco {
    if (Get-Choco) { return $true }
    Write-Step 'Instalando Chocolatey (gerenciador de pacotes alternativo)'
    try {
        $s = (New-Object Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1')
        & ([scriptblock]::Create($s)) | Out-Host
    } catch { Write-Fail "Falha ao instalar Chocolatey: $($_.Exception.Message)" }
    Update-SessionPath
    return [bool](Get-Choco)
}

function Install-WingetPackage {
    param([string]$Id, [string]$Source = 'winget', [string]$Extra)
    $wg = Get-Winget
    if (-not $wg) { return $false }
    if ([string]::IsNullOrWhiteSpace($Source)) { $Source = 'winget' }
    $a = "install --id `"$Id`" --exact --source $Source --accept-package-agreements --accept-source-agreements --silent"
    if ($Extra) { $a += " $Extra" }
    Write-Info "winget: $Id"
    $code = Invoke-Exe $wg $a
    if ($Script:WingetOkCodes -contains $code) {
        if ($code -in @(3010, 1641, -1978334967, -1978334966)) { $Script:RebootNeeded = $true }
        return $true
    }
    Write-Warn ("winget retornou código {0} (0x{0:X8})" -f $code)
    return $false
}

function Install-ChocoPackage {
    param([string]$Id, [string]$Params)
    if (-not $Id) { return $false }
    if (-not (Initialize-Choco)) { return $false }
    $a = "install $Id -y --no-progress"
    if ($Params) { $a += " --params `"'$Params'`"" }
    Write-Info "chocolatey: $Id"
    $code = Invoke-Exe (Get-Choco) $a
    if ($code -in @(3010, 1641)) { $Script:RebootNeeded = $true }
    return ($code -in @(0, 1641, 3010))
}

function Install-Pkg {
    param([string]$WingetId, [string]$Source, [string]$ChocoId, [string]$ChocoParams)
    if ($WingetId) {
        if (Install-WingetPackage -Id $WingetId -Source $Source) { return $true }
        if ($ChocoId) { Write-Warn 'Tentando novamente via Chocolatey...' }
    }
    if ($ChocoId) { return (Install-ChocoPackage -Id $ChocoId -Params $ChocoParams) }
    return $false
}

# =====================================================================
#  INSTALADORES ESPECIAIS
# =====================================================================
function Find-WindowsMedia {
    # Procura uma ISO/pendrive do Windows montado (para .NET 3.5 e DISM offline)
    foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
        foreach ($n in @('install.wim', 'install.esd')) {
            $p = Join-Path $d.Root "sources\$n"
            if (Test-Path $p -ErrorAction SilentlyContinue) {
                return [pscustomobject]@{ Root = $d.Root; Image = $p; Type = $n.Split('.')[1] }
            }
        }
    }
    return $null
}

function Install-NetFx35 {
    $f = Get-WindowsOptionalFeature -Online -FeatureName NetFx3 -ErrorAction SilentlyContinue
    if ($f -and $f.State -eq 'Enabled') { Write-Ok '.NET Framework 3.5 já está habilitado.'; return $true }

    Write-Info 'Habilitando .NET Framework 3.5 (baixa do Windows Update, pode demorar)...'
    $dismArgs = '/Online /Enable-Feature /FeatureName:NetFx3 /All /NoRestart'
    $code = Invoke-Exe 'dism.exe' $dismArgs
    if ($code -in @(0, 3010)) { return $true }

    # Máquinas com WSUS costumam falhar (0x800F0954): libera o Windows Update temporariamente
    $au = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
    $useWsus = (Get-ItemProperty $au -Name UseWUServer -ErrorAction SilentlyContinue).UseWUServer
    if ($useWsus -eq 1) {
        Write-Warn 'WSUS detectado: liberando o Windows Update temporariamente...'
        Set-ItemProperty $au -Name UseWUServer -Value 0
        Restart-Service wuauserv -Force -ErrorAction SilentlyContinue
        $code = Invoke-Exe 'dism.exe' $dismArgs
        Set-ItemProperty $au -Name UseWUServer -Value 1
        Restart-Service wuauserv -Force -ErrorAction SilentlyContinue
        if ($code -in @(0, 3010)) { return $true }
    }

    $media = Find-WindowsMedia
    if ($media) {
        $sxs = Join-Path $media.Root 'sources\sxs'
        if (Test-Path $sxs) {
            Write-Info "Usando a mídia de instalação em $sxs ..."
            $code = Invoke-Exe 'dism.exe' "$dismArgs /Source:`"$sxs`" /LimitAccess"
            if ($code -in @(0, 3010)) { return $true }
        }
    }
    Write-Fail 'Não foi possível habilitar o .NET 3.5.'
    Write-Info 'Dica: monte a ISO do Windows (mesma versão) com duplo clique e tente novamente.'
    return $false
}

function Install-NetFx48 {
    $rel = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -Name Release -ErrorAction SilentlyContinue).Release
    if ($rel -ge 528040) { Write-Ok ".NET Framework 4.8+ já instalado (release $rel)."; return $true }
    return (Install-Pkg -WingetId 'Microsoft.DotNet.Framework.DeveloperPack_4' -ChocoId 'netfx-4.8')
}

function Install-VCRedist {
    $archs = @('x64', 'x86')
    if ($Script:Sys.Arch -eq 'arm64') { $archs = @('arm64', 'x64', 'x86') }
    elseif ($Script:Sys.Arch -eq 'x86') { $archs = @('x86') }
    $allOk = $true
    foreach ($a in $archs) {
        $f = $null
        foreach ($u in @("https://aka.ms/vc14/vc_redist.$a.exe", "https://aka.ms/vs/17/release/vc_redist.$a.exe")) {
            $f = Get-Download $u "vc_redist.$a.exe"
            if ($f) { break }
        }
        $ok = $false
        if ($f) {
            $c = Invoke-Exe $f '/install /quiet /norestart'
            if ($c -in @(0, 1638, 3010)) { $ok = $true; if ($c -eq 3010) { $Script:RebootNeeded = $true } }
        }
        if (-not $ok) {
            $wid = if ($a -eq 'arm64') { 'Microsoft.VCRedist.2022.arm64' } else { "Microsoft.VCRedist.2015+.$a" }
            $ok = Install-Pkg -WingetId $wid -ChocoId 'vcredist140'
        }
        if ($ok) { Write-Ok "Visual C++ Redistributable $a OK" } else { $allOk = $false }
    }
    return $allOk
}

function Install-Office365 {
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration') {
        Write-Ok 'Já existe um Office Click-to-Run instalado neste PC.'
        return $true
    }
    $plat = if ($Script:Sys.Arch -eq 'x86') { 'x86' } else { 'x64' }
    # Instalador online oficial da Microsoft (CDN officeapps.live.com) - Microsoft 365 Apps, pt-BR
    $url = "https://c2rsetup.officeapps.live.com/c2r/download.aspx?ProductreleaseID=O365ProPlusRetail&platform=$plat&language=pt-br&version=O16GA"
    $f = Get-Download $url 'OfficeSetup.exe'
    if ($f) {
        Write-Info 'Instalando Microsoft 365 (pt-BR). Uma janela de progresso do Office vai abrir; aguarde terminar...'
        $code = Invoke-Exe $f ''
        if ($code -eq 0) { return $true }
        Write-Warn "Instalador do Office retornou $code"
    }
    Write-Warn 'Tentando via Chocolatey (office365business)...'
    return (Install-ChocoPackage -Id 'office365business' -Params '/language:pt-BR /eula:TRUE')
}

function Install-ClaudeCode {
    Write-Info 'Instalando Claude Code (instalador oficial claude.ai/install.ps1)...'
    Start-RemoteScriptWindow -Url 'https://claude.ai/install.ps1' -Wait
    Update-SessionPath
    $exe = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
    if ((Get-Command claude -ErrorAction SilentlyContinue) -or (Test-Path $exe)) {
        Write-Ok 'Claude Code instalado. Rode "claude" em um novo terminal.'
        Write-Info 'No Windows, o Claude Code usa o Git Bash (instale o Git se ainda não tiver).'
        return $true
    }
    return (Install-WingetPackage -Id 'Anthropic.ClaudeCode')
}

function Enable-WSL {
    $b = $Script:Sys.Build
    if ($b -lt 17763) { Write-Fail 'WSL requer Windows 10 1809 ou superior.'; return $false }
    if ($Script:Sys.ProductType -eq 1 -and $b -ge 19041) {
        Write-Info 'Executando: wsl --install --no-distribution'
        $code = Invoke-Exe 'wsl.exe' '--install --no-distribution'
        if ($code -eq 0) {
            $Script:RebootNeeded = $true
            Write-Ok 'WSL instalado. Após reiniciar, use "wsl --install -d Ubuntu" para instalar uma distro.'
            return $true
        }
        Write-Warn 'wsl --install falhou, habilitando os recursos manualmente...'
    }
    $c1 = Invoke-Exe 'dism.exe' '/Online /Enable-Feature /FeatureName:Microsoft-Windows-Subsystem-Linux /All /NoRestart'
    $c2 = Invoke-Exe 'dism.exe' '/Online /Enable-Feature /FeatureName:VirtualMachinePlatform /All /NoRestart'
    $Script:RebootNeeded = $true
    $ok = ($c1 -in @(0, 3010)) -and ($c2 -in @(0, 3010))
    if ($ok) { Write-Ok 'Recursos do WSL habilitados. Reinicie e depois rode "wsl --update".' }
    return $ok
}

function Add-DockerUsersGroup {
    try {
        Add-LocalGroupMember -Group 'docker-users' -Member "$env:USERDOMAIN\$env:USERNAME" -ErrorAction Stop
        Write-Ok "Usuário $env:USERNAME adicionado ao grupo docker-users."
    } catch {}
    $Script:RebootNeeded = $true
}

# =====================================================================
#  CATÁLOGO DE PROGRAMAS
# =====================================================================
$Script:Apps = [ordered]@{
    # ---- Básico ----
    'chrome'     = @{ Name = 'Google Chrome';                         Winget = 'Google.Chrome';                       Choco = 'googlechrome' }
    'firefox'    = @{ Name = 'Mozilla Firefox (pt-BR)';               Winget = 'Mozilla.Firefox.pt-BR';               Choco = 'firefox'; ChocoParams = '/l:pt-BR' }
    'java'       = @{ Name = 'Java 8 JRE (bancos, tribunais, PJe)';   Winget = 'Oracle.JavaRuntimeEnvironment';       Choco = 'jre8' }
    'netfx35'    = @{ Name = '.NET Framework 3.5';                    Custom = { Install-NetFx35 } }
    'netfx48'    = @{ Name = '.NET Framework 4.8';                    Custom = { Install-NetFx48 } }
    'net8'       = @{ Name = '.NET 8 Desktop Runtime (LTS)';          Winget = 'Microsoft.DotNet.DesktopRuntime.8';   Choco = 'dotnet-8.0-desktopruntime' }
    'net10'      = @{ Name = '.NET 10 Desktop Runtime (LTS)';         Winget = 'Microsoft.DotNet.DesktopRuntime.10';  Choco = 'dotnet-desktopruntime' }
    'vcredist'   = @{ Name = 'Visual C++ Redistributable 2015+';      Custom = { Install-VCRedist } }
    'reader'     = @{ Name = 'Adobe Acrobat Reader (PDF)';            Winget = 'Adobe.Acrobat.Reader.64-bit';         Choco = 'adobereader' }
    'office'     = @{ Name = 'Microsoft 365 / Office (pt-BR)';        Custom = { Install-Office365 } }
    'klite'      = @{ Name = 'K-Lite Codec Pack Standard';            Winget = 'CodecGuide.K-LiteCodecPack.Standard'; Choco = 'k-litecodecpack-standard' }
    'teamviewer' = @{ Name = 'TeamViewer';                            Winget = 'TeamViewer.TeamViewer';               Choco = 'teamviewer' }
    'winrar'     = @{ Name = 'WinRAR';                                Winget = 'RARLab.WinRAR';                       Choco = 'winrar' }
    # ---- Desenvolvedor ----
    'git'        = @{ Name = 'Git';                                   Winget = 'Git.Git';                             Choco = 'git' }
    'vscode'     = @{ Name = 'Visual Studio Code';                    Winget = 'Microsoft.VisualStudioCode';          Choco = 'vscode' }
    'cursor'     = @{ Name = 'Cursor';                                Winget = 'Anysphere.Cursor' }
    'claude'     = @{ Name = 'Claude (Desktop)';                      Winget = 'Anthropic.Claude' }
    'claudecode' = @{ Name = 'Claude Code (CLI)';                     Custom = { Install-ClaudeCode } }
    'chatgpt'    = @{ Name = 'ChatGPT (Desktop)';                     Winget = '9NT1R1C2HH7J'; Source = 'msstore' }
    'termius'    = @{ Name = 'Termius (SSH)';                         Winget = 'Termius.Termius' }
    'wterminal'  = @{ Name = 'Windows Terminal';                      Winget = 'Microsoft.WindowsTerminal';           Choco = 'microsoft-windows-terminal' }
    'wsl'        = @{ Name = 'WSL - Subsistema Linux (ativar)';       Custom = { Enable-WSL } }
    'docker'     = @{ Name = 'Docker Desktop';                        Winget = 'Docker.DockerDesktop';                Choco = 'docker-desktop'; Post = { Add-DockerUsersGroup } }
}

$Script:ProfileBasic = @('chrome', 'firefox', 'java', 'netfx35', 'netfx48', 'net8', 'net10', 'vcredist', 'reader', 'office', 'klite', 'teamviewer', 'winrar')
$Script:ProfileDev   = $Script:ProfileBasic + @('git', 'vscode', 'cursor', 'claude', 'claudecode', 'chatgpt', 'termius', 'wterminal', 'wsl', 'docker')

function Install-App {
    param([string]$Key)
    $app = $Script:Apps[$Key]
    if (-not $app) { return }
    Write-Step "Instalando: $($app.Name)"
    $ok = $false
    try {
        if ($app.Custom) {
            $r = & $app.Custom
            $ok = [bool]($r | Select-Object -Last 1)
        } else {
            $ok = Install-Pkg -WingetId $app.Winget -Source $app.Source -ChocoId $app.Choco -ChocoParams $app.ChocoParams
        }
        if ($ok -and $app.Post) { & $app.Post }
    } catch {
        Write-Fail $_.Exception.Message
        $ok = $false
    }
    if ($ok) { Write-Ok "$($app.Name) concluído." } else { Write-Fail "$($app.Name) falhou." }
    $Script:Results.Add([pscustomobject]@{ Programa = $app.Name; Resultado = $(if ($ok) { 'OK' } else { 'FALHOU' }) })
}

function Show-Results {
    if ($Script:Results.Count -eq 0) { return }
    Write-Host ''
    Write-Host '  RESUMO DA INSTALAÇÃO' -ForegroundColor Cyan
    Write-Line
    foreach ($r in $Script:Results) {
        $c = if ($r.Resultado -eq 'OK') { 'Green' } else { 'Red' }
        Write-Host ("  {0,-8} {1}" -f $r.Resultado, $r.Programa) -ForegroundColor $c
    }
    Write-Line
    Write-Info "Log completo: $Script:LogFile"
}

function Install-AppList {
    param([string[]]$Keys, [string]$Title)
    Show-Header
    Write-Host ''
    Write-Host "  $Title" -ForegroundColor Cyan
    Write-Line
    foreach ($k in $Keys) { Write-Host "   - $($Script:Apps[$k].Name)" }
    Write-Line
    if (-not $Script:HasInternet) { $Script:HasInternet = Test-Internet }
    if (-not $Script:HasInternet) { Write-Fail 'Sem internet. Verifique a conexão.'; return }
    if (-not (Confirm-Action 'Iniciar a instalação?')) { return }

    $Script:Results = New-Object System.Collections.Generic.List[object]
    foreach ($k in $Keys) { Install-App -Key $k }
    Update-SessionPath
    Show-Results
    Request-Restart
}

function Select-AppsManually {
    Show-Header
    Write-Host ''
    Write-Host '  ESCOLHA OS PROGRAMAS' -ForegroundColor Cyan
    Write-Line
    $keys = @($Script:Apps.Keys)
    for ($n = 0; $n -lt $keys.Count; $n++) {
        Write-Host ("  [{0,2}] {1}" -f ($n + 1), $Script:Apps[$keys[$n]].Name)
    }
    Write-Line
    Write-Host '  Exemplos: 1,2,5   ou   1-4,9   (ENTER vazio cancela)' -ForegroundColor DarkGray
    $sel = @(ConvertFrom-Selection -Text (Read-Host '  Programas') -Max $keys.Count)
    if ($sel.Count -eq 0) { return }
    $chosen = @($sel | ForEach-Object { $keys[$_ - 1] })
    Install-AppList -Keys $chosen -Title 'INSTALAÇÃO PERSONALIZADA'
}

# =====================================================================
#  ATIVAÇÃO DO WINDOWS (métodos oficiais)
# =====================================================================
function Invoke-Slmgr {
    param([string[]]$Arguments)
    $slmgr = Join-Path $env:SystemRoot 'System32\slmgr.vbs'
    & cscript.exe //nologo $slmgr @Arguments | Out-Host
}

function Show-ActivationStatus {
    Write-Step 'Status de licenciamento'
    try {
        $lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f'" -ErrorAction Stop
        foreach ($l in $lic) {
            $st = switch ([int]$l.LicenseStatus) {
                0 { 'Não licenciado' } 1 { 'ATIVADO' } 2 { 'Período de carência OOB' } 3 { 'Carência OOT' }
                4 { 'Não original (carência)' } 5 { 'Notificação (NÃO ATIVADO)' } 6 { 'Carência estendida' } default { 'Desconhecido' }
            }
            $c = if ($l.LicenseStatus -eq 1) { 'Green' } else { 'Yellow' }
            Write-Host "  Produto : $($l.Name)"
            Write-Host "  Canal   : $($l.ProductKeyChannel)    Chave final: *****-$($l.PartialProductKey)"
            Write-Host "  Status  : $st" -ForegroundColor $c
        }
    } catch { Invoke-Slmgr @('/dli') }
    Invoke-Slmgr @('/xpr')
}

function Enable-FirmwareKey {
    $key = $null
    try { $key = (Get-CimInstance SoftwareLicensingService).OA3xOriginalProductKey } catch {}
    if (-not $key) { Write-Warn 'Nenhuma chave OEM gravada no firmware (BIOS/UEFI) deste equipamento.'; return }
    $masked = ($key.Substring(0, 5) + '-*****-*****-*****-' + $key.Substring($key.Length - 5))
    Write-Ok "Chave OEM encontrada no firmware: $masked"
    if (Confirm-Action 'Instalar esta chave e ativar online?') {
        Invoke-Slmgr @('/ipk', $key)
        Invoke-Slmgr @('/ato')
    }
}

function Enable-ProductKey {
    $k = (Read-Host '  Digite a chave de produto (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX)').Trim().ToUpper()
    if ($k -notmatch '^([A-Z0-9]{5}-){4}[A-Z0-9]{5}$') { Write-Fail 'Formato de chave inválido.'; return }
    Invoke-Slmgr @('/ipk', $k)
    Invoke-Slmgr @('/ato')
}

function Menu-Activation {
    while ($true) {
        $c = Show-Menu 'ATIVAÇÃO DO WINDOWS (licença original)' @(
            'Ver status da ativação',
            'Ativar com a chave OEM gravada na BIOS/UEFI',
            'Inserir uma chave de produto e ativar',
            'Forçar ativação online (slmgr /ato)',
            'Detalhes completos da licença (slmgr /dlv)',
            'Abrir Configurações > Ativação (solucionador de problemas)'
        )
        switch ($c) {
            '1' { Show-ActivationStatus; Wait-Key }
            '2' { Enable-FirmwareKey; Wait-Key }
            '3' { Enable-ProductKey; Wait-Key }
            '4' { Invoke-Slmgr @('/ato'); Wait-Key }
            '5' { Invoke-Slmgr @('/dlv'); Wait-Key }
            '6' { Start-Process 'ms-settings:activation' }
            '0' { return }
        }
    }
}

# =====================================================================
#  POWERSHELL 7
# =====================================================================
function Install-PowerShell7 {
    Write-Step 'PowerShell 7 (última versão estável)'
    $cur = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    if ($cur) { Write-Info "Versão instalada: $((Get-Item $cur.Source).VersionInfo.ProductVersion)" }
    try {
        $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/PowerShell/PowerShell/releases/latest' -UseBasicParsing -Headers @{ 'User-Agent' = 'CanivetePC' } -ErrorAction Stop
        $arch = $Script:Sys.Arch
        $asset = $rel.assets | Where-Object { $_.name -like "PowerShell-*-win-$arch.msi" } | Select-Object -First 1
        Write-Info "Última versão disponível: $($rel.tag_name)"
        if ($asset) {
            $f = Get-Download $asset.browser_download_url $asset.name
            if ($f) {
                $msiArgs = "/i `"$f`" /qn /norestart ADD_EXPLORER_CONTEXT_MENU_OPENPOWERSHELL=1 ADD_FILE_CONTEXT_MENU_RUNPOWERSHELL=1 ADD_PATH=1 REGISTER_MANIFEST=1 USE_MU=1 ENABLE_MU=1"
                $code = Invoke-Exe 'msiexec.exe' $msiArgs
                if ($code -in @(0, 3010)) { Write-Ok "PowerShell $($rel.tag_name) instalado. Abra com: pwsh"; Update-SessionPath; return }
                Write-Warn "msiexec retornou $code"
            }
        }
    } catch { Write-Warn "GitHub indisponível: $($_.Exception.Message)" }
    if (Install-Pkg -WingetId 'Microsoft.PowerShell' -ChocoId 'powershell-core') { Write-Ok 'PowerShell 7 instalado.' }
    else { Write-Fail 'Falha ao instalar o PowerShell 7.' }
}

# =====================================================================
#  PYTHON / NODE.JS
# =====================================================================
function Get-SupportedCycles {
    param([string]$Product)
    try {
        $data = Invoke-RestMethod -Uri "https://endoflife.date/api/$Product.json" -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
    } catch { return @() }
    $today = Get-Date
    $list = foreach ($c in $data) {
        $alive = $true
        if ($c.eol -is [bool]) { $alive = -not $c.eol }
        elseif ($c.eol) { try { $alive = ([datetime]$c.eol -gt $today) } catch { $alive = $true } }
        if ($alive -and $c.latest) { $c }
    }
    return @($list)
}

function Install-PythonVersion {
    param([string]$Version, [string]$Cycle)
    $suffix = switch ($Script:Sys.Arch) { 'arm64' { '-arm64' } 'x86' { '' } default { '-amd64' } }
    $ok = $false
    $f = Get-Download "https://www.python.org/ftp/python/$Version/python-$Version$suffix.exe" "python-$Version$suffix.exe"
    if ($f) {
        Write-Info "Instalando Python $Version para todos os usuários (com PATH e py launcher)..."
        $code = Invoke-Exe $f '/quiet InstallAllUsers=1 PrependPath=1 Include_test=0 Include_launcher=1 Include_pip=1'
        $ok = ($code -in @(0, 3010))
    }
    if (-not $ok) { $ok = Install-WingetPackage -Id "Python.Python.$Cycle" }
    Update-SessionPath
    if ($ok) {
        Write-Ok "Python $Cycle instalado."
        $py = Get-Command py.exe -ErrorAction SilentlyContinue
        if ($py) { & $py.Source "-$Cycle" -m pip install --upgrade pip --quiet 2>$null | Out-Null; & $py.Source "-$Cycle" --version | Out-Host }
    } else { Write-Fail "Falha ao instalar Python $Cycle." }
}

function Menu-Python {
    Write-Step 'Consultando versões suportadas do Python...'
    $cycles = @(Get-SupportedCycles 'python' | Where-Object { $_.cycle -like '3.*' })
    if ($cycles.Count -eq 0) {
        Write-Warn 'Não foi possível consultar a lista online. Usando lista padrão via winget.'
        $cycles = @('3.14', '3.13', '3.12', '3.11') | ForEach-Object { [pscustomobject]@{ cycle = $_; latest = $null; eol = '' } }
    }
    $opts = @()
    for ($n = 0; $n -lt $cycles.Count; $n++) {
        $tag = ''
        if ($n -eq 0) { $tag = '  <- MAIS RECENTE' }
        elseif ($n -eq 1) { $tag = '  <- RECOMENDADA (maior compatibilidade de bibliotecas)' }
        $lat = if ($cycles[$n].latest) { $cycles[$n].latest } else { $cycles[$n].cycle }
        $eol = if ($cycles[$n].eol -and -not ($cycles[$n].eol -is [bool])) { "  (suporte até $($cycles[$n].eol))" } else { '' }
        $opts += "Python $lat$eol$tag"
    }
    $opts += 'Python Install Manager (gerencia várias versões - comando "py")'
    $c = Show-Menu 'PYTHON - escolha a versão' $opts
    if ($c -eq '0' -or -not ($c -match '^\d+$')) { return }
    $i = [int]$c
    if ($i -eq $opts.Count) {
        if (Install-WingetPackage -Id 'Python.PythonInstallManager') { Write-Ok 'Use "py install 3.x" para adicionar versões.' }
    } elseif ($i -ge 1 -and $i -le $cycles.Count) {
        $cy = $cycles[$i - 1]
        if ($cy.latest) { Install-PythonVersion -Version $cy.latest -Cycle $cy.cycle }
        else { [void](Install-WingetPackage -Id "Python.Python.$($cy.cycle)"); Update-SessionPath }
    }
    Wait-Key
}

function Install-NodeVersion {
    param([string]$Version)
    $arch = $Script:Sys.Arch
    $f = Get-Download "https://nodejs.org/dist/v$Version/node-v$Version-$arch.msi" "node-v$Version-$arch.msi"
    $ok = $false
    if ($f) {
        Write-Info "Instalando Node.js $Version (substitui a versão MSI anterior, se houver)..."
        $code = Invoke-Exe 'msiexec.exe' "/i `"$f`" /qn /norestart"
        $ok = ($code -in @(0, 3010))
    }
    if (-not $ok) { $ok = Install-Pkg -WingetId 'OpenJS.NodeJS.LTS' -ChocoId 'nodejs-lts' }
    Update-SessionPath
    if ($ok) {
        Write-Ok 'Node.js instalado.'
        try { Write-Host "  node $(& node -v)   npm $(& npm.cmd -v)" } catch {}
        if (Confirm-Action 'Ativar o corepack (pnpm / yarn)?' $false) { try { & corepack.cmd enable | Out-Host } catch {} }
    } else { Write-Fail 'Falha ao instalar o Node.js.' }
}

function Menu-Node {
    Write-Step 'Consultando versões suportadas do Node.js...'
    $cycles = @(Get-SupportedCycles 'nodejs')
    $opts = @()
    foreach ($cy in $cycles) {
        $kind = if ($cy.lts) { 'LTS' } else { 'Current' }
        $eol = if ($cy.eol -and -not ($cy.eol -is [bool])) { " (suporte até $($cy.eol))" } else { '' }
        $opts += "Node.js $($cy.latest) [$kind]$eol"
    }
    $opts += 'NVM for Windows (várias versões lado a lado)'
    if ($cycles.Count -eq 0) { Write-Warn 'Lista online indisponível; usando winget.'; $opts = @('Node.js LTS (winget)', 'Node.js Current (winget)', 'NVM for Windows') }
    $c = Show-Menu 'NODE.JS - escolha a versão (LTS = recomendada para produção)' $opts
    if ($c -eq '0' -or -not ($c -match '^\d+$')) { return }
    $i = [int]$c
    if ($cycles.Count -eq 0) {
        switch ($i) {
            1 { [void](Install-Pkg -WingetId 'OpenJS.NodeJS.LTS' -ChocoId 'nodejs-lts') }
            2 { [void](Install-Pkg -WingetId 'OpenJS.NodeJS' -ChocoId 'nodejs') }
            3 { [void](Install-Pkg -WingetId 'CoreyButler.NVMforWindows' -ChocoId 'nvm') }
        }
    } elseif ($i -eq $opts.Count) {
        Write-Warn 'Recomendado desinstalar o Node.js MSI antes de usar o NVM.'
        if (Install-Pkg -WingetId 'CoreyButler.NVMforWindows' -ChocoId 'nvm') {
            Write-Ok 'NVM instalado. Abra um NOVO terminal e use: nvm install lts  /  nvm use lts'
        }
    } elseif ($i -ge 1 -and $i -le $cycles.Count) {
        Install-NodeVersion -Version $cycles[$i - 1].latest
    }
    Wait-Key
}

function Menu-Languages {
    while ($true) {
        $c = Show-Menu 'PYTHON / NODE.JS' @('Instalar Python', 'Instalar Node.js', 'Mostrar versões instaladas')
        switch ($c) {
            '1' { Menu-Python }
            '2' { Menu-Node }
            '3' {
                Update-SessionPath
                foreach ($t in @(@('py', '--list'), @('python', '--version'), @('node', '-v'), @('npm.cmd', '-v'), @('nvm', 'list'))) {
                    if (Get-Command $t[0] -ErrorAction SilentlyContinue) { Write-Host "  $($t[0]) $($t[1]):" -ForegroundColor Cyan; & $t[0] $t[1] 2>&1 | Out-Host }
                    else { Write-Host "  $($t[0]): não instalado" -ForegroundColor DarkGray }
                }
                Wait-Key
            }
            '0' { return }
        }
    }
}

# =====================================================================
#  ATUALIZAÇÕES
# =====================================================================
function Invoke-WindowsUpdateScan {
    param([ValidateSet('Software', 'Driver')][string]$Type = 'Software')
    $label = if ($Type -eq 'Driver') { 'drivers' } else { 'atualizações do Windows' }
    Write-Step "Procurando $label (pode levar vários minutos)..."
    try {
        $session  = New-Object -ComObject Microsoft.Update.Session
        $session.ClientApplicationID = 'CanivetePC'
        $searcher = $session.CreateUpdateSearcher()
        if ($Type -eq 'Software') {
            # Inclui o Microsoft Update (Office, .NET, outros produtos Microsoft)
            try {
                $sm = New-Object -ComObject Microsoft.Update.ServiceManager
                [void]$sm.AddService2('7971f918-a847-4430-9279-4a52d1efe18d', 7, '')
                $searcher.ServerSelection = 3
                $searcher.ServiceID = '7971f918-a847-4430-9279-4a52d1efe18d'
            } catch {}
        } else {
            $searcher.ServerSelection = 2   # Windows Update direto (ignora WSUS para drivers)
        }
        $res = $searcher.Search("IsInstalled=0 and IsHidden=0 and Type='$Type'")
    } catch {
        Write-Fail ("Erro na pesquisa: 0x{0:X8} {1}" -f $_.Exception.HResult, $_.Exception.Message)
        Write-Info 'Tente: menu Reparar > Resetar componentes do Windows Update.'
        return
    }

    $count = $res.Updates.Count
    if ($count -eq 0) { Write-Ok "Nenhuma pendência encontrada. Sistema em dia."; return }

    Write-Host ''
    for ($n = 0; $n -lt $count; $n++) {
        $u = $res.Updates.Item($n)
        Write-Host ("  {0,3}. {1}  ({2} MB)" -f ($n + 1), $u.Title, [math]::Round($u.MaxDownloadSize / 1MB, 1))
    }
    Write-Host ''
    $ans = Read-Host "  Instalar: [T]odas, números (ex: 1,3) ou ENTER para cancelar"
    if ([string]::IsNullOrWhiteSpace($ans)) { return }
    $idx = if ($ans.Trim().ToUpper() -eq 'T') { 1..$count } else { @(ConvertFrom-Selection -Text $ans -Max $count) }

    $okN = 0; $failN = 0; $pos = 0
    foreach ($i in $idx) {
        $pos++
        $u = $res.Updates.Item($i - 1)
        Write-Host ("`n  [{0}/{1}] {2}" -f $pos, @($idx).Count, $u.Title) -ForegroundColor White
        try {
            if (-not $u.EulaAccepted) { $u.AcceptEula() }
            $coll = New-Object -ComObject Microsoft.Update.UpdateColl
            [void]$coll.Add($u)
            Write-Host '        baixando...' -ForegroundColor DarkGray
            $dl = $session.CreateUpdateDownloader(); $dl.Updates = $coll; [void]$dl.Download()
            Write-Host '        instalando...' -ForegroundColor DarkGray
            $inst = $session.CreateUpdateInstaller(); $inst.Updates = $coll
            $r = $inst.Install()
            if ($r.ResultCode -in @(2, 3)) { Write-Ok 'Instalada.'; $okN++ }
            else { Write-Fail ("Falhou (código {0}, HRESULT 0x{1:X8})" -f $r.ResultCode, $r.GetUpdateResult(0).HResult); $failN++ }
            if ($r.RebootRequired) { $Script:RebootNeeded = $true }
        } catch {
            Write-Fail ("Erro: 0x{0:X8} {1}" -f $_.Exception.HResult, $_.Exception.Message); $failN++
        }
    }
    Write-Line
    Write-Host "  Instaladas: $okN    Falhas: $failN" -ForegroundColor Cyan
    Request-Restart
}

function Show-ProblemDevices {
    Write-Step 'Dispositivos com problema no Gerenciador de Dispositivos'
    $codes = @{ 1 = 'Não configurado'; 3 = 'Driver corrompido'; 10 = 'Não pode iniciar'; 12 = 'Conflito de recursos'; 18 = 'Reinstalar driver';
                22 = 'Desabilitado'; 24 = 'Ausente/sem driver'; 28 = 'DRIVER NÃO INSTALADO'; 31 = 'Driver não carregou'; 39 = 'Driver corrompido/ausente';
                43 = 'Dispositivo reportou falha (hardware/driver)'; 45 = 'Desconectado' }
    $bad = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 -and $_.ConfigManagerErrorCode -ne 45 })
    if ($bad.Count -eq 0) { Write-Ok 'Nenhum dispositivo com problema.'; return }
    foreach ($d in $bad) {
        $desc = $codes[[int]$d.ConfigManagerErrorCode]; if (-not $desc) { $desc = 'Erro' }
        $name = if ($d.Name) { $d.Name } else { $d.DeviceID }
        Write-Host ("  [Código {0,2}] {1}" -f $d.ConfigManagerErrorCode, $name) -ForegroundColor Yellow
        Write-Host ("               {0}  |  {1}" -f $desc, $d.DeviceID) -ForegroundColor DarkGray
    }
    Write-Info 'Dica: pesquise o VEN_/DEV_ do DeviceID para achar o driver correto.'
}

function Menu-OEMDrivers {
    $gpus = @(Get-CimInstance Win32_VideoController | Select-Object -ExpandProperty Name)
    while ($true) {
        Show-Header
        Write-Host ''
        Write-Host "  Fabricante: $($Script:Sys.Manufacturer)   Modelo: $($Script:Sys.Model)" -ForegroundColor White
        Write-Host "  Vídeo: $($gpus -join ' | ')" -ForegroundColor White
        $c = Show-Menu 'FERRAMENTAS DE DRIVER DO FABRICANTE' @(
            'Dell Command Update (instalar e aplicar atualizações)',
            'Lenovo System Update',
            'HP Support Assistant (site oficial)',
            'Intel Driver & Support Assistant',
            'AMD Adrenalin / chipset (site oficial)',
            'NVIDIA App (site oficial)'
        )
        switch ($c) {
            '1' {
                if (Install-Pkg -WingetId 'Dell.CommandUpdate' -ChocoId 'dellcommandupdate') {
                    $dcu = @("$env:ProgramFiles\Dell\CommandUpdate\dcu-cli.exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\dcu-cli.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
                    if ($dcu -and (Confirm-Action 'Procurar e aplicar atualizações Dell agora?')) {
                        [void](Invoke-Exe $dcu '/scan'); [void](Invoke-Exe $dcu '/applyUpdates -reboot=disable')
                        $Script:RebootNeeded = $true
                    }
                }
                Wait-Key
            }
            '2' { if (Install-Pkg -WingetId 'Lenovo.SystemUpdate' -ChocoId 'lenovo-thinkvantage-system-update') { Write-Ok 'Abra "System Update" no menu Iniciar.' }; Wait-Key }
            '3' { Start-Process 'https://support.hp.com/br-pt/help/hp-support-assistant' }
            '4' { if (-not (Install-Pkg -WingetId 'Intel.IntelDriverAndSupportAssistant' -ChocoId 'intel-dsa')) { Start-Process 'https://www.intel.com.br/content/www/br/pt/support/detect.html' }; Wait-Key }
            '5' { Start-Process 'https://www.amd.com/pt/support/download/drivers.html' }
            '6' { Start-Process 'https://www.nvidia.com/pt-br/software/nvidia-app/' }
            '0' { return }
        }
    }
}

function Start-BuscaDriverOD {
    # Abre o BuscaDriverOD: janela que compara cada driver e a BIOS com o Windows Update e o site do fabricante
    $psExe  = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arquivo = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'BuscaDriverOD.ps1' } else { $null }
    if ($arquivo -and (Test-Path $arquivo)) {
        Write-Info 'Abrindo o BuscaDriverOD em outra janela. O canivete continua aberto aqui (o PC segue sem suspender).'
        Start-Process -FilePath $psExe -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$arquivo`"")
        return
    }
    if (-not $Script:HasInternet) { Write-Fail 'O BuscaDriverOD.ps1 não está nesta pasta e não há internet para baixá-lo.'; return }
    Write-Info 'O BuscaDriverOD.ps1 não está nesta pasta. Baixando a versão mais recente do GitHub...'
    $env:BUSCADRIVER_MODO = 'drivers'
    try { Start-RemoteScriptWindow -Url $Script:UrlInstalar }
    finally { Remove-Item Env:BUSCADRIVER_MODO -ErrorAction SilentlyContinue }
}

function Menu-Drivers {
    while ($true) {
        $c = Show-Menu 'ATUALIZAÇÃO DE DRIVERS' @(
            'Verificar TODOS os drivers e a BIOS (BuscaDriverOD: Windows Update + site do fabricante)',
            '-',
            'Buscar e instalar drivers pelo Windows Update',
            'Listar dispositivos com problema / sem driver',
            'Reescanear hardware (detectar novos dispositivos)',
            'Ferramentas do fabricante (Dell, Lenovo, HP, Intel, AMD, NVIDIA)',
            'Abrir Gerenciador de Dispositivos'
        )
        switch ($c) {
            '1' { Start-BuscaDriverOD; Wait-Key }
            '3' { Invoke-WindowsUpdateScan -Type Driver; Wait-Key }
            '4' { Show-ProblemDevices; Wait-Key }
            '5' { [void](Invoke-Exe 'pnputil.exe' '/scan-devices'); Wait-Key }
            '6' { Menu-OEMDrivers }
            '7' { Start-Process 'devmgmt.msc' }
            '0' { return }
        }
    }
}

function Update-AllPrograms {
    Write-Step 'Atualizando programas via winget'
    $wg = Get-Winget
    if ($wg) {
        [void](Invoke-Exe $wg 'upgrade --include-unknown --accept-source-agreements')
        if (Confirm-Action 'Atualizar TODOS os programas listados acima?') {
            [void](Invoke-Exe $wg 'upgrade --all --include-unknown --silent --accept-package-agreements --accept-source-agreements')
        }
    } else { Write-Warn 'winget indisponível.' }

    $choco = Get-Choco
    if ($choco) {
        Write-Step 'Atualizando pacotes do Chocolatey'
        [void](Invoke-Exe $choco 'upgrade all -y --no-progress')
    }

    Write-Step 'Solicitando atualização dos apps da Microsoft Store'
    try {
        Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop |
            Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop | Out-Null
        Write-Ok 'Verificação da Store iniciada em segundo plano.'
    } catch {
        Write-Warn 'Não foi possível acionar a Store automaticamente; abrindo a página de atualizações.'
        Start-Process 'ms-windows-store://downloadsandupdates'
    }

    $c2r = Join-Path $env:CommonProgramFiles 'microsoft shared\ClickToRun\OfficeC2RClient.exe'
    if (Test-Path $c2r) {
        Write-Step 'Atualizando o Microsoft Office'
        Start-Process -FilePath $c2r -ArgumentList '/update user updatepromptuser=false forceappshutdown=false displaylevel=true'
        Write-Ok 'Atualizador do Office iniciado.'
    }
}

function Update-DefenderSignatures {
    Write-Step 'Atualizando assinaturas do Microsoft Defender'
    try { Update-MpSignature -ErrorAction Stop; Write-Ok 'Assinaturas atualizadas.' }
    catch {
        $mp = Get-MpCmdRun
        if ($mp) { [void](Invoke-Exe $mp '-SignatureUpdate') } else { Write-Warn 'Defender não disponível (outro antivírus ativo?).' }
    }
}

function Menu-Updates {
    while ($true) {
        $c = Show-Menu 'ATUALIZAÇÕES' @(
            'Windows Update (buscar e instalar)',
            'Drivers',
            'Programas (winget, Chocolatey, Store, Office)',
            'Assinaturas do Microsoft Defender',
            'ATUALIZAR TUDO (Windows + drivers + programas + Defender)',
            '-',
            'Abrir Configurações > Windows Update'
        )
        switch ($c) {
            '1' { Invoke-WindowsUpdateScan -Type Software; Wait-Key }
            '2' { Menu-Drivers }
            '3' { Update-AllPrograms; Wait-Key }
            '4' { Update-DefenderSignatures; Wait-Key }
            '5' {
                Update-DefenderSignatures
                Update-AllPrograms
                Invoke-WindowsUpdateScan -Type Driver
                Invoke-WindowsUpdateScan -Type Software
                Wait-Key
            }
            '7' { Start-Process 'ms-settings:windowsupdate' }
            '0' { return }
        }
    }
}

# =====================================================================
#  SEGURANÇA
# =====================================================================
function Get-MpCmdRun {
    $plat = Get-ChildItem "$env:ProgramData\Microsoft\Windows Defender\Platform" -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1
    if ($plat -and (Test-Path (Join-Path $plat.FullName 'MpCmdRun.exe'))) { return (Join-Path $plat.FullName 'MpCmdRun.exe') }
    $p = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
    if (Test-Path $p) { return $p }
    return $null
}

function Start-DefenderScan {
    param([ValidateSet('Quick', 'Full')][string]$Kind)
    $mp = Get-MpCmdRun
    if (-not $mp) { Write-Fail 'Microsoft Defender não encontrado.'; return }
    Update-DefenderSignatures
    $t = if ($Kind -eq 'Quick') { 1 } else { 2 }
    Write-Step "Verificação $(if ($t -eq 1) {'rápida'} else {'COMPLETA (pode levar horas)'}) do Defender"
    [void](Invoke-Exe $mp "-Scan -ScanType $t")
    try {
        $th = @(Get-MpThreatDetection -ErrorAction Stop)
        if ($th.Count -gt 0) { Write-Warn "$($th.Count) detecção(ões) no histórico. Veja em Segurança do Windows > Histórico de proteção." }
    } catch {}
}

function New-RestorePoint {
    Write-Step 'Criando ponto de restauração'
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        $k = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
        New-ItemProperty -Path $k -Name SystemRestorePointCreationFrequency -Value 0 -PropertyType DWord -Force | Out-Null
        Checkpoint-Computer -Description ("CanivetePC {0:dd-MM-yyyy HH:mm}" -f (Get-Date)) -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Write-Ok 'Ponto de restauração criado.'
        return $true
    } catch {
        Write-Warn "Não foi possível criar ponto de restauração: $($_.Exception.Message)"
        return $false
    }
}

function Start-PortableTool {
    param([string]$Url, [string]$FileName, [string]$Arguments)
    $f = Get-Download $Url $FileName
    if (-not $f) { return }
    Write-Ok "Abrindo $FileName ..."
    if ($Arguments) { Start-Process -FilePath $f -ArgumentList $Arguments } else { Start-Process -FilePath $f }
}

function Start-Autoruns {
    $zip = Get-Download 'https://download.sysinternals.com/files/Autoruns.zip' 'Autoruns.zip'
    if (-not $zip) { return }
    $dir = Join-Path $Script:DownloadDir 'Autoruns'
    Expand-Archive -Path $zip -DestinationPath $dir -Force
    $exe = if ($Script:Sys.Arch -eq 'arm64') { 'Autoruns64a.exe' } elseif ($Script:Sys.Arch -eq 'x64') { 'Autoruns64.exe' } else { 'Autoruns.exe' }
    Start-Process -FilePath (Join-Path $dir $exe) -ArgumentList '-accepteula'
    Write-Info 'Dica: menu Options > Hide Microsoft Entries e procure itens sem editor verificado.'
}

function Show-SecurityStatus {
    Write-Step 'Status de segurança'
    try {
        $av = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)
        Write-Host "  Antivírus registrados: $(($av | Select-Object -ExpandProperty displayName) -join ', ')"
    } catch {}
    try {
        $s = Get-MpComputerStatus -ErrorAction Stop
        $rt = if ($s.RealTimeProtectionEnabled) { 'Ligada' } else { 'DESLIGADA' }
        Write-Host "  Defender: serviço=$($s.AMServiceEnabled)  tempo real=$rt  assinaturas=$($s.AntivirusSignatureLastUpdated)"
        Write-Host "  Última verificação rápida há $($s.QuickScanAge) dia(s); completa há $($s.FullScanAge) dia(s)"
    } catch { Write-Warn 'Defender não disponível.' }
    try { Get-NetFirewallProfile | ForEach-Object { Write-Host ("  Firewall {0,-8}: {1}" -f $_.Name, $(if ($_.Enabled) { 'Ativo' } else { 'DESATIVADO' })) } } catch {}
    $uac = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue).EnableLUA
    Write-Host "  UAC: $(if ($uac -eq 1) {'Ativo'} else {'DESATIVADO'})"
    try { $sb = Confirm-SecureBootUEFI -ErrorAction Stop; Write-Host "  Secure Boot: $(if ($sb) {'Ativo'} else {'Desativado'})" } catch { Write-Host '  Secure Boot: não suportado (BIOS legado)' }
    try { $tpm = Get-Tpm -ErrorAction Stop; Write-Host "  TPM: presente=$($tpm.TpmPresent) pronto=$($tpm.TpmReady)" } catch {}
    try { $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop; Write-Host "  BitLocker ($env:SystemDrive): $($bl.ProtectionStatus)" } catch {}
    try {
        $thr = @(Get-MpThreat -ErrorAction Stop)
        if ($thr.Count -gt 0) { Write-Warn "Ameaças conhecidas: $(($thr | Select-Object -ExpandProperty ThreatName) -join ', ')" } else { Write-Ok 'Nenhuma ameaça ativa registrada pelo Defender.' }
    } catch {}
}

function Menu-Security {
    while ($true) {
        $c = Show-Menu 'SEGURANÇA - ANTIVÍRUS, ANTIMALWARE E DEBLOAT' @(
            'Status de segurança do PC',
            'Defender: atualizar assinaturas',
            'Defender: verificação rápida',
            'Defender: verificação completa',
            'Defender: verificação OFFLINE (reinicia o PC, pega rootkits)',
            '-',
            'Malwarebytes (instalar)',
            'AdwCleaner - remove adware/PUPs/toolbars (portátil)',
            'Microsoft Safety Scanner - MSERT (portátil)',
            'ESET Online Scanner (portátil)',
            'Kaspersky Virus Removal Tool - KVRT (portátil)',
            'Autoruns (Sysinternals) - inspecionar inicialização',
            '-',
            'Criar ponto de restauração',
            'DEBLOAT: WinUtil (Chris Titus Tech)',
            'DEBLOAT: Win11Debloat (Raphire)',
            'DEBLOAT/Privacidade: O&O ShutUp10++'
        )
        switch ($c) {
            '1'  { Show-SecurityStatus; Wait-Key }
            '2'  { Update-DefenderSignatures; Wait-Key }
            '3'  { Start-DefenderScan -Kind Quick; Wait-Key }
            '4'  { Start-DefenderScan -Kind Full; Wait-Key }
            '5'  {
                if (Confirm-Action 'O PC vai REINICIAR para a verificação offline (~15 min). Salve seus arquivos. Continuar?' $false) {
                    Restore-WorkMode
                    try { Start-MpWDOScan -ErrorAction Stop } catch { $mp = Get-MpCmdRun; if ($mp) { [void](Invoke-Exe $mp '-Scan -ScanType 4') } }
                }
            }
            '7'  { [void](Install-Pkg -WingetId 'Malwarebytes.Malwarebytes' -ChocoId 'malwarebytes'); Wait-Key }
            '8'  { Start-PortableTool 'https://adwcleaner.malwarebytes.com/adwcleaner?channel=release' 'AdwCleaner.exe'; Wait-Key }
            '9'  {
                $u = if ($Script:Sys.Arch -eq 'x86') { 'https://go.microsoft.com/fwlink/?LinkId=212733' } else { 'https://go.microsoft.com/fwlink/?LinkId=212732' }
                Start-PortableTool $u 'msert.exe'; Wait-Key
            }
            '10' { Start-PortableTool 'https://download.eset.com/com/eset/tools/online_scanner/latest/esetonlinescanner.exe' 'esetonlinescanner.exe'; Wait-Key }
            '11' { Start-PortableTool 'https://devbuilds.s.kaspersky-labs.com/devbuilds/KVRT/latest/full/KVRT.exe' 'KVRT.exe'; Wait-Key }
            '12' { Start-Autoruns; Wait-Key }
            '14' { [void](New-RestorePoint); Wait-Key }
            '15' {
                Write-Warn 'O WinUtil abre uma interface gráfica com instalação de apps, tweaks e debloat.'
                if (Confirm-Action 'Criar ponto de restauração antes?') { [void](New-RestorePoint) }
                Start-RemoteScriptWindow -Url 'https://christitus.com/win'
            }
            '16' {
                Write-Warn 'O Win11Debloat remove apps pré-instalados e ajusta privacidade/telemetria.'
                if (Confirm-Action 'Criar ponto de restauração antes?') { [void](New-RestorePoint) }
                Start-RemoteScriptWindow -Url 'https://debloat.raphi.re/'
            }
            '17' {
                if (Confirm-Action 'Criar ponto de restauração antes?') { [void](New-RestorePoint) }
                if (-not (Install-WingetPackage -Id 'OO-Software.ShutUp10')) {
                    Start-PortableTool 'https://dl5.oo-software.com/files/ooshutup10/OOSU10.exe' 'OOSU10.exe'
                } else { Write-Ok 'Abra "O&O ShutUp10++" pelo menu Iniciar.' }
                Wait-Key
            }
            '0'  { return }
        }
    }
}

# =====================================================================
#  REPARO DO WINDOWS
# =====================================================================
function Invoke-DismRestoreFromMedia {
    $m = Find-WindowsMedia
    if (-not $m) { Write-Fail 'Nenhuma ISO/pendrive do Windows encontrado. Monte a ISO (duplo clique) e tente de novo.'; return }
    Write-Info "Mídia encontrada: $($m.Image)"
    $index = 1
    try {
        $imgs = @(Get-WindowsImage -ImagePath $m.Image -ErrorAction Stop)
        $want = $Script:Sys.OS
        $match = $imgs | Where-Object { $want -like "*$($_.ImageName)*" -or $_.ImageName -like "*$($want -replace '^Windows\s+\d+\s+', '')" } | Select-Object -First 1
        foreach ($im in $imgs) { Write-Host ("   {0}. {1}" -f $im.ImageIndex, $im.ImageName) }
        if ($match) { $index = $match.ImageIndex }
        $r = Read-Host "  Índice da edição a usar [$index]"
        if ($r -match '^\d+$') { $index = [int]$r }
    } catch {}
    [void](Invoke-Exe 'dism.exe' "/Online /Cleanup-Image /RestoreHealth /Source:$($m.Type):`"$($m.Image)`":$index /LimitAccess")
}

function Reset-WindowsUpdateComponents {
    Write-Step 'Resetando componentes do Windows Update'
    $svcs = @('wuauserv', 'cryptSvc', 'bits', 'msiserver', 'UsoSvc', 'dosvc')
    foreach ($s in $svcs) { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 2
    $stamp = Get-Date -Format 'yyyyMMddHHmmss'
    foreach ($p in @("$env:SystemRoot\SoftwareDistribution", "$env:SystemRoot\System32\catroot2")) {
        if (Test-Path $p) {
            try { Rename-Item -Path $p -NewName ((Split-Path $p -Leaf) + ".bak$stamp") -ErrorAction Stop; Write-Ok "Renomeado: $p" }
            catch { Write-Warn "Não foi possível renomear $p : $($_.Exception.Message)" }
        }
    }
    Remove-Item "$env:ProgramData\Microsoft\Network\Downloader\qmgr*.dat" -Force -ErrorAction SilentlyContinue
    foreach ($s in $svcs) { Start-Service -Name $s -ErrorAction SilentlyContinue }
    Write-Ok 'Componentes resetados. Procure atualizações novamente.'
}

function Reset-Network {
    Write-Warn 'Isso redefine Winsock e TCP/IP. Conexões remotas (TeamViewer/RDP) podem cair.'
    if (-not (Confirm-Action 'Continuar?' $false)) { return }
    [void](Invoke-Exe 'ipconfig.exe' '/flushdns')
    [void](Invoke-Exe 'netsh.exe' 'winsock reset')
    [void](Invoke-Exe 'netsh.exe' 'int ip reset')
    [void](Invoke-Exe 'netsh.exe' 'int ipv6 reset')
    $Script:RebootNeeded = $true
    Write-Ok 'Rede redefinida. Reinicie o computador.'
}

function Clear-TempFiles {
    Write-Step 'Limpando arquivos temporários'
    $before = (Get-PSDrive ($env:SystemDrive.TrimEnd(':'))).Free
    $paths = @("$env:SystemRoot\Temp\*", "$env:TEMP\*")
    Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | ForEach-Object { $paths += (Join-Path $_.FullName 'AppData\Local\Temp\*') }
    foreach ($p in $paths) { Remove-Item -Path $p -Recurse -Force -ErrorAction SilentlyContinue }
    try { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } catch {}
    if (Confirm-Action 'Limpar também o cache de downloads do Windows Update?' $false) {
        Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
        Remove-Item "$env:SystemRoot\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
        Start-Service wuauserv -ErrorAction SilentlyContinue
    }
    $after = (Get-PSDrive ($env:SystemDrive.TrimEnd(':'))).Free
    Write-Ok ("Espaço liberado: {0:N0} MB" -f (($after - $before) / 1MB))
    if (Confirm-Action 'Abrir também a Limpeza de Disco do Windows?' $false) { Start-Process 'cleanmgr.exe' }
}

function Repair-PrintSpooler {
    Write-Step 'Reparando a fila de impressão'
    Stop-Service Spooler -Force -ErrorAction SilentlyContinue
    Remove-Item "$env:SystemRoot\System32\spool\PRINTERS\*" -Force -Recurse -ErrorAction SilentlyContinue
    Start-Service Spooler -ErrorAction SilentlyContinue
    Write-Ok 'Fila de impressão limpa e serviço reiniciado.'
}

function Repair-Store {
    Write-Step 'Reparando a Microsoft Store'
    try {
        Get-AppxPackage -AllUsers Microsoft.WindowsStore | ForEach-Object {
            Add-AppxPackage -DisableDevelopmentMode -Register (Join-Path $_.InstallLocation 'AppXManifest.xml') -ErrorAction SilentlyContinue
        }
    } catch {}
    Start-Process 'wsreset.exe'
    Write-Ok 'Store re-registrada e cache limpo (wsreset).'
}

function Show-DiskHealth {
    Write-Step 'Saúde dos discos'
    try {
        Get-PhysicalDisk -ErrorAction Stop | ForEach-Object {
            $c = if ($_.HealthStatus -eq 'Healthy') { 'Green' } else { 'Red' }
            Write-Host ("  {0,-35} {1,-6} {2,8:N0} GB  Saúde: {3}  ({4})" -f $_.FriendlyName, $_.MediaType, ($_.Size / 1GB), $_.HealthStatus, $_.OperationalStatus) -ForegroundColor $c
            try {
                $rel = $_ | Get-StorageReliabilityCounter -ErrorAction Stop
                if ($rel) { Write-Host ("        Temperatura: {0}°C  Desgaste: {1}%  Erros de leitura: {2}  Horas ligado: {3}" -f $rel.Temperature, $rel.Wear, $rel.ReadErrorsUncorrected, $rel.PowerOnHours) -ForegroundColor DarkGray }
            } catch {}
        }
    } catch {}
    try {
        $smart = @(Get-CimInstance -Namespace 'root\wmi' -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction Stop)
        if ($smart | Where-Object { $_.PredictFailure }) { Write-Fail 'SMART PREVÊ FALHA EM UM DISCO! Faça backup imediatamente.' }
        else { Write-Ok 'SMART: nenhuma falha prevista.' }
    } catch {}
    Write-Host ''
    Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.Size -gt 0 } | ForEach-Object {
        $pct = [math]::Round(($_.SizeRemaining / $_.Size) * 100, 0)
        $c = if ($pct -lt 10) { 'Red' } elseif ($pct -lt 20) { 'Yellow' } else { 'Gray' }
        Write-Host ("  {0}:  {1,8:N1} GB livres de {2,8:N1} GB ({3}%)  {4}" -f $_.DriveLetter, ($_.SizeRemaining / 1GB), ($_.Size / 1GB), $pct, $_.FileSystem) -ForegroundColor $c
    }
}

function Invoke-FullRepair {
    Write-Warn 'Reparo completo: DISM RestoreHealth + SFC + verificação do disco. Pode levar 30-60 min.'
    if (-not (Confirm-Action 'Iniciar?')) { return }
    Write-Step '1/4 DISM - verificando a imagem'
    [void](Invoke-Exe 'dism.exe' '/Online /Cleanup-Image /ScanHealth')
    Write-Step '2/4 DISM - restaurando a imagem (usa o Windows Update)'
    $code = Invoke-Exe 'dism.exe' '/Online /Cleanup-Image /RestoreHealth'
    if ($code -ne 0 -and (Find-WindowsMedia)) {
        Write-Warn 'DISM online falhou; tentando com a mídia de instalação montada...'
        Invoke-DismRestoreFromMedia
    }
    Write-Step '3/4 SFC - verificando arquivos do sistema'
    [void](Invoke-Exe 'sfc.exe' '/scannow')
    Write-Step "4/4 CHKDSK - verificação online de $env:SystemDrive"
    [void](Invoke-Exe 'chkdsk.exe' "$env:SystemDrive /scan")
    Write-Line
    Write-Ok 'Reparo concluído. Reinicie o computador.'
    Write-Info 'Se o SFC reportou arquivos que não pôde reparar, rode o reparo novamente após reiniciar.'
    $Script:RebootNeeded = $true
}

function Menu-Repair {
    while ($true) {
        $c = Show-Menu 'REPARAR O WINDOWS' @(
            'REPARO COMPLETO AUTOMÁTICO (DISM + SFC + CHKDSK)',
            '-',
            'DISM /CheckHealth (rápido)',
            'DISM /ScanHealth',
            'DISM /RestoreHealth (via Windows Update)',
            'DISM /RestoreHealth usando ISO montada',
            'SFC /scannow',
            'CHKDSK online (/scan)',
            'CHKDSK completo /f /r (agenda para o próximo boot)',
            'Limpeza de componentes (DISM /StartComponentCleanup)',
            '-',
            'Resetar componentes do Windows Update',
            'Resetar rede (Winsock / TCP-IP / DNS)',
            'Limpar arquivos temporários',
            'Reparar fila de impressão (spooler)',
            'Reparar Microsoft Store',
            'Saúde dos discos (SMART / espaço livre)',
            'Teste de memória RAM (reinicia)',
            'Criar ponto de restauração',
            'Abrir Restauração do Sistema'
        )
        switch ($c) {
            '1'  { Invoke-FullRepair; Wait-Key }
            '3'  { [void](Invoke-Exe 'dism.exe' '/Online /Cleanup-Image /CheckHealth'); Wait-Key }
            '4'  { [void](Invoke-Exe 'dism.exe' '/Online /Cleanup-Image /ScanHealth'); Wait-Key }
            '5'  { [void](Invoke-Exe 'dism.exe' '/Online /Cleanup-Image /RestoreHealth'); Wait-Key }
            '6'  { Invoke-DismRestoreFromMedia; Wait-Key }
            '7'  { [void](Invoke-Exe 'sfc.exe' '/scannow'); Wait-Key }
            '8'  { [void](Invoke-Exe 'chkdsk.exe' "$env:SystemDrive /scan"); Wait-Key }
            '9'  {
                $yes = if ((Get-UICulture).Name -like 'pt*') { 'S' } elseif ((Get-UICulture).Name -like 'es*') { 'S' } else { 'Y' }
                Write-Info "Agendando CHKDSK /f /r em $env:SystemDrive para o próximo boot (pode levar horas)."
                [void](Invoke-Exe 'cmd.exe' "/c echo $yes| chkdsk $env:SystemDrive /f /r")
                $Script:RebootNeeded = $true; Wait-Key
            }
            '10' { [void](Invoke-Exe 'dism.exe' '/Online /Cleanup-Image /StartComponentCleanup'); Wait-Key }
            '12' { Reset-WindowsUpdateComponents; Wait-Key }
            '13' { Reset-Network; Wait-Key }
            '14' { Clear-TempFiles; Wait-Key }
            '15' { Repair-PrintSpooler; Wait-Key }
            '16' { Repair-Store; Wait-Key }
            '17' { Show-DiskHealth; Wait-Key }
            '18' { Start-Process 'mdsched.exe' }
            '19' { [void](New-RestorePoint); Wait-Key }
            '20' { Start-Process 'rstrui.exe' }
            '0'  { return }
        }
    }
}

# =====================================================================
#  DIAGNÓSTICO DE EVENTOS
# =====================================================================
$Script:EventKB = @(
    @{ Id = 41;    P = 'Kernel-Power';            T = 'Desligamento/reinício inesperado';             D = 'Queda de energia, travamento, superaquecimento ou fonte ruim. Verifique fonte/nobreak, temperaturas (poeira, pasta térmica) e se houve tela azul (evento 1001) no mesmo horário.' }
    @{ Id = 6008;  P = 'EventLog';                T = 'O desligamento anterior foi inesperado';      D = 'Mesmas causas do Kernel-Power 41: energia, travamento ou tela azul.' }
    @{ Id = 1001;  P = 'BugCheck';                T = 'TELA AZUL (BSOD)';                            D = 'Veja o código na opção "Telas azuis". Atualize drivers (vídeo, chipset, rede) e BIOS, teste a memória e o disco.' }
    @{ Id = 7;     P = 'disk';                    T = 'SETOR DEFEITUOSO no disco';                   D = 'Disco com bad blocks. FAÇA BACKUP JÁ e planeje a troca do disco.' }
    @{ Id = 51;    P = 'disk';                    T = 'Erro de E/S durante paginação';               D = 'Cabo SATA, porta, controladora ou disco falhando. Verifique SMART (menu Reparar > Saúde dos discos).' }
    @{ Id = 153;   P = 'disk';                    T = 'Operação de E/S repetida no disco';           D = 'Disco demorando a responder. Pode ser disco falhando, cabo ou driver de armazenamento.' }
    @{ Id = 11;    P = 'disk';                    T = 'Erro de controlador no disco';                D = 'Verifique cabos, porta SATA/USB e SMART.' }
    @{ Id = 157;   P = 'disk';                    T = 'Disco removido inesperadamente';              D = 'Mau contato, pendrive/HD externo desconectado ou SSD desligando sozinho (firmware/energia).' }
    @{ Id = 129;   P = 'stor|iaStor|nvme';        T = 'Reset do controlador de armazenamento';       D = 'Atualize driver de chipset/armazenamento e firmware do SSD; verifique cabos.' }
    @{ Id = 55;    P = 'Ntfs';                    T = 'Sistema de arquivos corrompido';              D = 'Agende CHKDSK /f /r (menu Reparar).' }
    @{ Id = 98;    P = 'Ntfs';                    T = 'Volume precisa de verificação';               D = 'Agende CHKDSK /f (menu Reparar).' }
    @{ Id = 17;    P = 'WHEA';                    T = 'Erro de hardware corrigido (PCIe)';           D = 'Atualize BIOS e chipset. Se for muito frequente, desative ASPM/economia de energia PCIe.' }
    @{ Id = 18;    P = 'WHEA';                    T = 'ERRO FATAL DE HARDWARE';                      D = 'CPU, memória ou placa-mãe. Remova overclock/XMP, atualize BIOS, teste RAM e temperaturas.' }
    @{ Id = 19;    P = 'WHEA';                    T = 'Erro de hardware corrigido (CPU/cache)';      D = 'Verifique temperaturas e overclock; atualize BIOS.' }
    @{ Id = 47;    P = 'WHEA';                    T = 'Erro de memória corrigido';                   D = 'Teste a RAM (menu Reparar > Teste de memória).' }
    @{ Id = 4101;  P = 'Display';                 T = 'Driver de vídeo travou e se recuperou';       D = 'Reinstale o driver de vídeo (DDU), verifique temperatura da GPU e fonte.' }
    @{ Id = 7000;  P = 'Service Control Manager'; T = 'Serviço não conseguiu iniciar';               D = 'Veja o serviço na mensagem; pode ser de programa desinstalado ou driver ausente.' }
    @{ Id = 7001;  P = 'Service Control Manager'; T = 'Serviço depende de outro que falhou';         D = 'Corrija o serviço do qual ele depende.' }
    @{ Id = 7009;  P = 'Service Control Manager'; T = 'Tempo esgotado iniciando serviço';            D = 'Lentidão no boot ou serviço travado. Normalmente sem impacto se ocorrer raramente.' }
    @{ Id = 7011;  P = 'Service Control Manager'; T = 'Serviço não respondeu a tempo';               D = 'Lentidão/disco sobrecarregado. Verifique saúde do disco.' }
    @{ Id = 7023;  P = 'Service Control Manager'; T = 'Serviço terminou com erro';                   D = 'Pesquise o serviço e o erro citado na mensagem.' }
    @{ Id = 7026;  P = 'Service Control Manager'; T = 'Driver de inicialização não carregou';        D = 'Driver de programa removido/antigo. Geralmente inofensivo.' }
    @{ Id = 7031;  P = 'Service Control Manager'; T = 'Serviço parou inesperadamente';               D = 'Se repetir muito, reinstale o programa do serviço ou rode SFC/DISM.' }
    @{ Id = 7034;  P = 'Service Control Manager'; T = 'Serviço parou inesperadamente';               D = 'Se repetir muito, reinstale o programa do serviço ou rode SFC/DISM.' }
    @{ Id = 1000;  P = 'Application Error';       T = 'Aplicativo travou (crash)';                   D = 'Atualize/reinstale o programa citado. Se o módulo for ntdll.dll/KERNELBASE.dll com vários apps, rode SFC/DISM.' }
    @{ Id = 1002;  P = 'Application Hang';        T = 'Aplicativo parou de responder';               D = 'Atualize o programa; verifique disco/memória se acontecer com vários apps.' }
    @{ Id = 1026;  P = '.NET Runtime';            T = 'Erro em aplicativo .NET';                     D = 'Reinstale/repare o .NET (menu Instalar) e o programa.' }
    @{ Id = 10016; P = 'DistributedCOM';          T = 'Permissão DCOM';                              D = 'Normalmente INOFENSIVO. Pode ignorar.' }
    @{ Id = 10010; P = 'DistributedCOM';          T = 'Servidor DCOM não registrou a tempo';         D = 'Geralmente inofensivo.' }
    @{ Id = 20;    P = 'WindowsUpdateClient';     T = 'Falha ao instalar atualização';               D = 'Use "Resetar componentes do Windows Update" e o reparo DISM/SFC.' }
    @{ Id = 1014;  P = 'DNS';                     T = 'Tempo esgotado na resolução DNS';             D = 'Problema de DNS/rede. Teste outro DNS (menu Rede).' }
    @{ Id = 5719;  P = 'NETLOGON';                T = 'Sem contato com controlador de domínio';      D = 'Verifique rede e se o DNS aponta para o servidor do domínio.' }
    @{ Id = 1129;  P = 'GroupPolicy';             T = 'Política de grupo falhou (rede)';             D = 'Sem conexão com o domínio no boot. Verifique rede/DNS.' }
    @{ Id = 219;   P = 'Kernel-PnP';              T = 'Driver não carregou para um dispositivo';     D = 'Veja o dispositivo no Gerenciador de Dispositivos e atualize o driver.' }
    @{ Id = 134;   P = 'Time-Service';            T = 'Falha na sincronização de horário';           D = 'Rode "w32tm /resync"; verifique rede/firewall (porta UDP 123).' }
    @{ Id = 36887; P = 'Schannel';                T = 'Alerta TLS recebido';                         D = 'Geralmente inofensivo (conexões seguras recusadas).' }
    @{ Id = 161;   P = 'volmgr';                  T = 'Falha ao gerar dump de memória';              D = 'Ajuste o arquivo de paginação (gerenciado pelo sistema) para gravar dumps de tela azul.' }
)

$Script:BugCheckKB = @{
    '0000000A' = 'IRQL_NOT_LESS_OR_EQUAL - driver defeituoso (rede, vídeo, antivírus).'
    '0000001A' = 'MEMORY_MANAGEMENT - teste a memória RAM.'
    '0000001E' = 'KMODE_EXCEPTION_NOT_HANDLED - driver defeituoso.'
    '0000003B' = 'SYSTEM_SERVICE_EXCEPTION - driver ou arquivos de sistema (SFC/DISM).'
    '00000050' = 'PAGE_FAULT_IN_NONPAGED_AREA - RAM, driver ou antivírus.'
    '0000007B' = 'INACCESSIBLE_BOOT_DEVICE - driver de armazenamento/modo SATA (AHCI/RAID).'
    '0000007E' = 'SYSTEM_THREAD_EXCEPTION_NOT_HANDLED - driver defeituoso.'
    '0000009F' = 'DRIVER_POWER_STATE_FAILURE - driver com problema de energia (suspensão/hibernação).'
    '000000D1' = 'DRIVER_IRQL_NOT_LESS_OR_EQUAL - geralmente driver de rede/Wi-Fi ou vídeo.'
    '000000EF' = 'CRITICAL_PROCESS_DIED - sistema corrompido ou disco falhando (DISM/SFC, SMART).'
    '00000116' = 'VIDEO_TDR_FAILURE - driver/placa de vídeo.'
    '00000124' = 'WHEA_UNCORRECTABLE_ERROR - HARDWARE (CPU, RAM, temperatura, overclock, fonte).'
    '00000133' = 'DPC_WATCHDOG_VIOLATION - firmware de SSD ou driver de armazenamento/chipset.'
    '00000139' = 'KERNEL_SECURITY_CHECK_FAILURE - driver incompatível ou RAM.'
    '00000154' = 'UNEXPECTED_STORE_EXCEPTION - disco/SSD ou antivírus.'
    '000000C2' = 'BAD_POOL_CALLER - driver defeituoso.'
    '00000019' = 'BAD_POOL_HEADER - driver ou RAM.'
}

function Find-EventKB {
    param([int]$Id, [string]$Provider)
    foreach ($k in $Script:EventKB) {
        if ($k.Id -eq $Id -and $Provider -match $k.P) { return $k }
    }
    return $null
}

function Get-ProblemEvents {
    param([int]$Days = 7, [int[]]$Ids, [switch]$IncludeWarnings)
    $start = (Get-Date).AddDays(-$Days)
    $all = New-Object System.Collections.Generic.List[object]
    foreach ($log in @('System', 'Application')) {
        $f = @{ LogName = $log; StartTime = $start }
        if ($Ids) { $f['Id'] = $Ids }
        elseif ($IncludeWarnings) { $f['Level'] = @(1, 2, 3) }
        else { $f['Level'] = @(1, 2) }
        try {
            Get-WinEvent -FilterHashtable $f -MaxEvents 5000 -ErrorAction Stop | ForEach-Object { $all.Add($_) }
        } catch {}
    }
    return $all.ToArray()
}

function Get-ShortMessage {
    param($Event)
    $m = $Event.Message
    if (-not $m) { return '(sem descrição disponível)' }
    $m = ($m -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1).Trim()
    if ($m.Length -gt 170) { $m = $m.Substring(0, 167) + '...' }
    return $m
}

function Get-EventGroups {
    param($Events)
    return @($Events | Group-Object -Property ProviderName, Id |
        Sort-Object @{ Expression = { ($_.Group | Measure-Object -Property Level -Minimum).Minimum } }, @{ Expression = 'Count'; Descending = $true })
}

function Show-EventSummary {
    param($Events, [string]$Title, [int]$Top = 30)
    Write-Step $Title
    $Events = @($Events)
    if ($Events.Count -eq 0) { Write-Ok 'Nenhum evento encontrado no período.'; return }
    $groups = Get-EventGroups $Events | Select-Object -First $Top
    foreach ($g in $groups) {
        $last = $g.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1
        $kb = Find-EventKB -Id $last.Id -Provider $last.ProviderName
        switch ([int]$last.Level) {
            1 { $lv = 'CRÍTICO'; $col = 'Red' }
            2 { $lv = 'ERRO';    $col = 'Red' }
            3 { $lv = 'AVISO';   $col = 'Yellow' }
            default { $lv = 'INFO'; $col = 'Gray' }
        }
        if ($kb -and $kb.D -match 'INOFENSIVO|inofensivo') { $col = 'DarkGray' }
        Write-Host ''
        Write-Host ("  [{0,4}x] {1,-8} {2} (ID {3})   último: {4:dd/MM/yyyy HH:mm}" -f $g.Count, $lv, $last.ProviderName, $last.Id, $last.TimeCreated) -ForegroundColor $col
        if ($kb) {
            Write-Host "          O que é    : $($kb.T)" -ForegroundColor White
            Write-Host "          O que fazer: $($kb.D)" -ForegroundColor Cyan
        }
        Write-Host "          Mensagem   : $(Get-ShortMessage $last)" -ForegroundColor DarkGray
    }
    Write-Host ''
    Write-Info "Total: $($Events.Count) eventos em $(@(Get-EventGroups $Events).Count) tipos diferentes."
}

function Show-BSODs {
    param([int]$Days = 90)
    Write-Step "Telas azuis nos últimos $Days dias"
    $ev = @(Get-ProblemEvents -Days $Days -Ids @(1001) | Where-Object { $_.ProviderName -match 'BugCheck|WER-SystemErrorReporting' })
    if ($ev.Count -eq 0) { Write-Ok 'Nenhuma tela azul registrada.' }
    foreach ($e in $ev) {
        $code = $null
        if ($e.Message -match '0x([0-9a-fA-F]{8})') { $code = $Matches[1].ToUpper() }
        $desc = if ($code -and $Script:BugCheckKB[$code]) { $Script:BugCheckKB[$code] } else { 'Pesquise o código para mais detalhes.' }
        Write-Host ("  {0:dd/MM/yyyy HH:mm}  Código 0x{1}" -f $e.TimeCreated, $code) -ForegroundColor Red
        Write-Host "                    $desc" -ForegroundColor Cyan
    }
    $dumps = @(Get-ChildItem "$env:SystemRoot\Minidump" -Filter *.dmp -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if ($dumps.Count -gt 0) {
        Write-Info "$($dumps.Count) arquivo(s) de dump em $env:SystemRoot\Minidump (analise com WinDbg ou BlueScreenView):"
        $dumps | Select-Object -First 10 | ForEach-Object { Write-Host ("     {0}  {1:dd/MM/yyyy HH:mm}" -f $_.Name, $_.LastWriteTime) -ForegroundColor DarkGray }
    }
}

function Show-AppCrashes {
    param([int]$Days = 30)
    Write-Step "Programas que mais travaram nos últimos $Days dias"
    $ev = @(Get-ProblemEvents -Days $Days -Ids @(1000, 1002) | Where-Object { $_.ProviderName -match 'Application Error|Application Hang' })
    if ($ev.Count -eq 0) { Write-Ok 'Nenhum travamento registrado.'; return }
    $ev | ForEach-Object { [pscustomobject]@{ App = $_.Properties[0].Value; Tipo = $(if ($_.Id -eq 1000) { 'Crash' } else { 'Não responde' }) } } |
        Group-Object App, Tipo | Sort-Object Count -Descending | Select-Object -First 20 |
        ForEach-Object { Write-Host ("  {0,4}x  {1}" -f $_.Count, $_.Name) }
}

function Invoke-QuickDiagnosis {
    param([int]$Days = 30)
    Write-Step "Diagnóstico rápido (últimos $Days dias)"
    $checks = @(
        @{ N = 'Desligamentos inesperados';  Ids = @(41, 6008);              P = 'Kernel-Power|EventLog' }
        @{ N = 'Telas azuis (BSOD)';         Ids = @(1001);                  P = 'BugCheck|WER-SystemErrorReporting' }
        @{ N = 'Erros de disco';             Ids = @(7, 11, 51, 153, 157, 129); P = 'disk|stor|iaStor|nvme' }
        @{ N = 'Sistema de arquivos (NTFS)'; Ids = @(55, 98);                P = 'Ntfs' }
        @{ N = 'Erros de hardware (WHEA)';   Ids = @(17, 18, 19, 47);        P = 'WHEA' }
        @{ N = 'Driver de vídeo travando';   Ids = @(4101);                  P = 'Display' }
        @{ N = 'Falhas do Windows Update';   Ids = @(20);                    P = 'WindowsUpdateClient' }
    )
    $problems = 0
    foreach ($c in $checks) {
        $n = @(Get-ProblemEvents -Days $Days -Ids $c.Ids | Where-Object { $_.ProviderName -match $c.P }).Count
        if ($n -eq 0) { Write-Host ("  [ OK ] {0,-30} nenhum" -f $c.N) -ForegroundColor Green }
        else { $problems++; Write-Host ("  [ !! ] {0,-30} {1} ocorrência(s)" -f $c.N, $n) -ForegroundColor Red }
    }
    $uptime = (Get-Date) - $Script:Sys.LastBoot
    if ($uptime.TotalDays -gt 7) { Write-Host ("  [ !  ] Ligado sem reiniciar há {0:N0} dias - reinicie." -f $uptime.TotalDays) -ForegroundColor Yellow }
    $sysVol = Get-Volume -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue
    if ($sysVol -and $sysVol.Size -gt 0 -and ($sysVol.SizeRemaining / $sysVol.Size) -lt 0.1) { Write-Host '  [ !! ] Pouco espaço livre no disco do sistema (< 10%).' -ForegroundColor Red; $problems++ }
    try {
        if (@(Get-CimInstance -Namespace 'root\wmi' -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction Stop | Where-Object { $_.PredictFailure }).Count -gt 0) {
            Write-Host '  [ !! ] SMART prevê FALHA DE DISCO - faça backup!' -ForegroundColor Red; $problems++
        }
    } catch {}
    try { if (-not (Get-MpComputerStatus -ErrorAction Stop).RealTimeProtectionEnabled) { Write-Host '  [ !  ] Proteção em tempo real do Defender desligada.' -ForegroundColor Yellow } } catch {}
    if (Test-PendingReboot) { Write-Host '  [ !  ] Há uma reinicialização pendente.' -ForegroundColor Yellow }
    Write-Line
    if ($problems -eq 0) { Write-Ok 'Nenhum problema grave detectado.' } else { Write-Warn 'Use as opções deste menu para ver os detalhes e as dicas de correção.' }
}

function Export-EventReport {
    param([int]$Days = 30)
    Write-Step 'Gerando relatório HTML'
    $ev = @(Get-ProblemEvents -Days $Days -IncludeWarnings)
    $rows = foreach ($g in (Get-EventGroups $ev)) {
        $last = $g.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1
        $kb = Find-EventKB -Id $last.Id -Provider $last.ProviderName
        [pscustomobject]@{
            'Qtde'        = $g.Count
            'Nível'       = switch ([int]$last.Level) { 1 { 'Crítico' } 2 { 'Erro' } 3 { 'Aviso' } default { 'Info' } }
            'Origem'      = $last.ProviderName
            'ID'          = $last.Id
            'Último'      = $last.TimeCreated.ToString('dd/MM/yyyy HH:mm')
            'O que é'     = $(if ($kb) { $kb.T } else { '' })
            'O que fazer' = $(if ($kb) { $kb.D } else { '' })
            'Mensagem'    = Get-ShortMessage $last
        }
    }
    $style = '<meta charset="utf-8"><style>body{font-family:Segoe UI,Arial;margin:20px}table{border-collapse:collapse;width:100%;font-size:13px}th{background:#1f4e79;color:#fff;padding:6px;text-align:left}td{border:1px solid #ddd;padding:5px;vertical-align:top}tr:nth-child(even){background:#f4f6f9}</style>'
    $pre = "<h2>Relatório de eventos - $env:COMPUTERNAME</h2><p>$($Script:Sys.OS) build $($Script:Sys.Build) | Últimos $Days dias | Gerado em $(Get-Date -Format 'dd/MM/yyyy HH:mm')</p>"
    $file = Join-Path $Script:Desktop ("Eventos_{0}_{1:yyyyMMdd_HHmm}.html" -f $env:COMPUTERNAME, (Get-Date))
    $html = $rows | ConvertTo-Html -Head $style -PreContent $pre -Title "Eventos $env:COMPUTERNAME"
    [IO.File]::WriteAllLines($file, $html, (New-Object Text.UTF8Encoding($true)))
    Write-Ok "Relatório salvo em: $file"
    Start-Process $file
}

function Menu-Events {
    while ($true) {
        $c = Show-Menu 'DIAGNÓSTICO - EVENTOS PREOCUPANTES DO WINDOWS' @(
            'DIAGNÓSTICO RÁPIDO (resumo com semáforo)',
            'Erros e críticos dos últimos 7 dias (com explicação)',
            'Erros, críticos e avisos - escolher período',
            'Telas azuis (BSOD) com significado do código',
            'Desligamentos inesperados',
            'Problemas de disco / sistema de arquivos',
            'Programas que mais travam',
            'Exportar relatório HTML para a Área de Trabalho',
            '-',
            'Abrir Histórico de Confiabilidade',
            'Abrir Visualizador de Eventos',
            'Relatório de bateria (notebooks)'
        )
        switch ($c) {
            '1'  { Invoke-QuickDiagnosis; Wait-Key }
            '2'  { Show-EventSummary -Events (Get-ProblemEvents -Days 7) -Title 'Erros e eventos críticos - últimos 7 dias'; Wait-Key }
            '3'  {
                $d = Read-Host '  Quantos dias? [30]'; if ($d -notmatch '^\d+$') { $d = 30 }
                Show-EventSummary -Events (Get-ProblemEvents -Days ([int]$d) -IncludeWarnings) -Title "Eventos - últimos $d dias" -Top 40; Wait-Key
            }
            '4'  { Show-BSODs; Wait-Key }
            '5'  { Show-EventSummary -Events (Get-ProblemEvents -Days 60 -Ids @(41, 6008, 1074, 6006)) -Title 'Desligamentos (60 dias) - 1074/6006 são desligamentos normais'; Wait-Key }
            '6'  { Show-EventSummary -Events (@(Get-ProblemEvents -Days 60 -Ids @(7, 11, 51, 55, 98, 129, 153, 157))) -Title 'Disco e NTFS (60 dias)'; Wait-Key }
            '7'  { Show-AppCrashes; Wait-Key }
            '8'  { Export-EventReport; Wait-Key }
            '10' { Start-Process 'perfmon.exe' -ArgumentList '/rel' }
            '11' { Start-Process 'eventvwr.msc' }
            '12' {
                $f = Join-Path $Script:Desktop 'RelatorioBateria.html'
                [void](Invoke-Exe 'powercfg.exe' "/batteryreport /output `"$f`"")
                if (Test-Path $f) { Start-Process $f } else { Write-Warn 'Sem bateria detectada.' }
                Wait-Key
            }
            '0'  { return }
        }
    }
}

# =====================================================================
#  REDE
# =====================================================================
function Show-NetworkInfo {
    Write-Step 'Configuração de rede'
    try {
        Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $_.NetAdapter.Status -eq 'Up' } | ForEach-Object {
            Write-Host "  $($_.InterfaceAlias)  ($($_.NetAdapter.InterfaceDescription))" -ForegroundColor White
            Write-Host "     IPv4   : $(($_.IPv4Address | Select-Object -ExpandProperty IPAddress) -join ', ')"
            Write-Host "     Gateway: $(($_.IPv4DefaultGateway | Select-Object -ExpandProperty NextHop) -join ', ')"
            Write-Host "     DNS    : $(($_.DNSServer | Where-Object AddressFamily -eq 2 | Select-Object -ExpandProperty ServerAddresses) -join ', ')"
            Write-Host "     MAC    : $($_.NetAdapter.MacAddress)   Velocidade: $($_.NetAdapter.LinkSpeed)"
        }
    } catch { & ipconfig.exe /all | Out-Host }
    try { $pub = Invoke-RestMethod 'https://api.ipify.org' -UseBasicParsing -TimeoutSec 5; Write-Host "  IP público: $pub" -ForegroundColor Cyan } catch {}
}

function Test-NetworkConnectivity {
    Write-Step 'Teste de conectividade'
    $gw = $null
    try { $gw = (Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1).IPv4DefaultGateway.NextHop } catch {}
    $tests = @()
    if ($gw) { $tests += @{ N = "Gateway ($gw)"; T = $gw } } else { Write-Fail 'Sem gateway padrão (cabo/Wi-Fi desconectado ou sem DHCP).' }
    $tests += @{ N = 'Internet por IP (1.1.1.1)'; T = '1.1.1.1' }
    $tests += @{ N = 'Internet por IP (8.8.8.8)'; T = '8.8.8.8' }
    foreach ($t in $tests) {
        $ok = Test-Connection -ComputerName $t.T -Count 2 -Quiet -ErrorAction SilentlyContinue
        if ($ok) { Write-Ok "$($t.N): responde" } else { Write-Fail "$($t.N): sem resposta" }
    }
    try { [void][Net.Dns]::GetHostAddresses('www.google.com'); Write-Ok 'DNS: resolvendo nomes' } catch { Write-Fail 'DNS: NÃO resolve nomes (troque o DNS na opção do menu)' }
    if (Test-Internet) { Write-Ok 'HTTP: acesso à internet OK'; $Script:HasInternet = $true } else { Write-Fail 'HTTP: sem acesso (proxy/firewall?)'; $Script:HasInternet = $false }
}

function Set-DnsServers {
    $ads = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
    if ($ads.Count -eq 0) { Write-Fail 'Nenhum adaptador conectado.'; return }
    for ($n = 0; $n -lt $ads.Count; $n++) { Write-Host ("  [{0}] {1} ({2})" -f ($n + 1), $ads[$n].Name, $ads[$n].InterfaceDescription) }
    $a = Read-Host '  Adaptador'
    if ($a -notmatch '^\d+$' -or [int]$a -lt 1 -or [int]$a -gt $ads.Count) { return }
    $ad = $ads[[int]$a - 1]
    Write-Host '  [1] Cloudflare (1.1.1.1)  [2] Google (8.8.8.8)  [3] Quad9 (9.9.9.9)  [4] Automático (DHCP)  [5] Personalizado'
    $servers = switch (Read-Host '  DNS') {
        '1' { @('1.1.1.1', '1.0.0.1') }
        '2' { @('8.8.8.8', '8.8.4.4') }
        '3' { @('9.9.9.9', '149.112.112.112') }
        '4' { 'DHCP' }
        '5' { @((Read-Host '  Servidores separados por vírgula') -split '[,; ]+' | Where-Object { $_ }) }
        default { $null }
    }
    if (-not $servers) { return }
    if ($servers -eq 'DHCP') { Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ResetServerAddresses }
    else { Set-DnsClientServerAddress -InterfaceIndex $ad.ifIndex -ServerAddresses $servers }
    Clear-DnsClientCache
    Write-Ok "DNS de '$($ad.Name)' alterado."
}

function Show-WifiPasswords {
    Write-Step 'Redes Wi-Fi salvas neste PC'
    $tmp = Join-Path $Script:RootDir ("wifi_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    & netsh.exe wlan export profile key=clear folder="$tmp" | Out-Null
    $files = @(Get-ChildItem $tmp -Filter *.xml -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) { Write-Warn 'Nenhum perfil Wi-Fi (ou serviço WLAN inexistente).' }
    foreach ($f in $files) {
        try {
            [xml]$x = Get-Content $f.FullName -Raw
            $name = $x.WLANProfile.name
            $key = $x.WLANProfile.MSM.security.sharedKey.keyMaterial
            if (-not $key) { $key = '(sem senha / corporativa)' }
            Write-Host ("  {0,-35} {1}" -f $name, $key)
        } catch {}
    }
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

function Menu-Network {
    while ($true) {
        $c = Show-Menu 'AJUSTES DE REDE' @(
            'Abrir Conexões de Rede (adaptadores - ncpa.cpl)',
            'Abrir Configurações de Rede e Internet',
            'Abrir Central de Rede e Compartilhamento',
            'Mostrar configuração de IP',
            'Testar conectividade (gateway, internet, DNS)',
            'Limpar cache DNS',
            'Renovar IP (release/renew) - derruba acesso remoto',
            'Alterar servidores DNS',
            'Resetar rede completa (Winsock/TCP-IP)',
            'Mostrar redes Wi-Fi salvas e senhas',
            'Abrir Firewall do Windows',
            'Abrir configurações de Proxy'
        )
        switch ($c) {
            '1'  { Start-Process 'ncpa.cpl' }
            '2'  { try { Start-Process 'ms-settings:network-status' -ErrorAction Stop } catch { Start-Process 'control.exe' '/name Microsoft.NetworkAndSharingCenter' } }
            '3'  { Start-Process 'control.exe' '/name Microsoft.NetworkAndSharingCenter' }
            '4'  { Show-NetworkInfo; Wait-Key }
            '5'  { Test-NetworkConnectivity; Wait-Key }
            '6'  { [void](Invoke-Exe 'ipconfig.exe' '/flushdns'); Wait-Key }
            '7'  { if (Confirm-Action 'Renovar IP agora?' $false) { [void](Invoke-Exe 'ipconfig.exe' '/release'); [void](Invoke-Exe 'ipconfig.exe' '/renew') }; Wait-Key }
            '8'  { Set-DnsServers; Wait-Key }
            '9'  { Reset-Network; Wait-Key }
            '10' { Show-WifiPasswords; Wait-Key }
            '11' { Start-Process 'wf.msc' }
            '12' { Start-Process 'ms-settings:network-proxy' }
            '0'  { return }
        }
    }
}

# =====================================================================
#  NOME DO COMPUTADOR / DOMÍNIO
# =====================================================================
function Test-ComputerNameValid {
    param([string]$Name)
    if ($Name -notmatch '^[A-Za-z0-9-]{1,15}$') { Write-Fail 'Use até 15 caracteres: letras, números e hífen.'; return $false }
    if ($Name -match '^\d+$') { Write-Fail 'O nome não pode ser só números.'; return $false }
    if ($Name.StartsWith('-') -or $Name.EndsWith('-')) { Write-Fail 'O nome não pode começar/terminar com hífen.'; return $false }
    return $true
}

function Rename-ThisComputer {
    Write-Host "  Nome atual: $env:COMPUTERNAME" -ForegroundColor White
    $new = (Read-Host '  Novo nome (ENTER cancela)').Trim().ToUpper()
    if (-not $new) { return }
    if (-not (Test-ComputerNameValid $new)) { return }
    try {
        if ($Script:Sys.PartOfDomain) {
            $cred = Get-Credential -Message 'Credencial de DOMÍNIO com permissão para renomear (DOMINIO\usuario)'
            Rename-Computer -NewName $new -DomainCredential $cred -Force -ErrorAction Stop
        } else {
            Rename-Computer -NewName $new -Force -ErrorAction Stop
        }
        Write-Ok "Computador será renomeado para '$new' após reiniciar."
        $Script:RebootNeeded = $true
        Request-Restart
    } catch { Write-Fail $_.Exception.Message }
}

function Join-ThisComputerToDomain {
    if ($Script:Sys.SKU -in @(98, 99, 100, 101)) {
        Write-Fail "Esta edição ($($Script:Sys.OS)) é HOME e não pode ingressar em domínio. Faça upgrade para Pro."
        return
    }
    if ($Script:Sys.PartOfDomain) { Write-Warn "Este PC já está no domínio $($Script:Sys.Domain)." ; if (-not (Confirm-Action 'Continuar mesmo assim?' $false)) { return } }
    $domain = (Read-Host '  Nome do domínio (ex: empresa.local)').Trim()
    if (-not $domain) { return }

    Write-Info 'Verificando se o controlador de domínio é encontrado pelo DNS...'
    $found = $false
    try { $srv = Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$domain" -Type SRV -ErrorAction Stop; $found = [bool]$srv } catch {}
    if ($found) { Write-Ok 'Controlador de domínio localizado.' }
    else {
        Write-Fail "Não encontrei o domínio '$domain' no DNS."
        Write-Info 'O DNS deste PC precisa apontar para o servidor do domínio (AD).'
        if (Confirm-Action 'Deseja configurar o DNS agora?') { Set-DnsServers }
        if (-not (Confirm-Action 'Tentar ingressar mesmo assim?' $false)) { return }
    }

    $newName = (Read-Host "  Novo nome do PC (ENTER mantém '$env:COMPUTERNAME')").Trim().ToUpper()
    if ($newName -and -not (Test-ComputerNameValid $newName)) { return }
    $ou = (Read-Host '  OU de destino (opcional, ex: OU=Computadores,DC=empresa,DC=local)').Trim()
    $cred = Get-Credential -Message "Usuário com permissão para ingressar no domínio ($domain\usuario)"
    if (-not $cred) { return }

    $params = @{ DomainName = $domain; Credential = $cred; Force = $true; ErrorAction = 'Stop' }
    if ($newName -and $newName -ne $env:COMPUTERNAME) { $params['NewName'] = $newName }
    if ($ou) { $params['OUPath'] = $ou }
    try {
        Add-Computer @params
        Write-Ok "PC ingressado no domínio $domain. Reinicie para concluir."
        $Script:RebootNeeded = $true
        Request-Restart
    } catch { Write-Fail $_.Exception.Message }
}

function Remove-ThisComputerFromDomain {
    if (-not $Script:Sys.PartOfDomain) { Write-Warn 'Este PC não está em domínio.'; return }
    Write-Warn 'Certifique-se de ter a senha de um ADMINISTRADOR LOCAL antes de sair do domínio!'
    if (-not (Confirm-Action 'Remover do domínio e ir para o grupo WORKGROUP?' $false)) { return }
    $wg = (Read-Host '  Grupo de trabalho [WORKGROUP]').Trim(); if (-not $wg) { $wg = 'WORKGROUP' }
    try {
        $cred = Get-Credential -Message 'Credencial de domínio (opcional - cancele para remover sem desativar a conta no AD)'
        if ($cred) { Remove-Computer -UnjoinDomainCredential $cred -WorkgroupName $wg -Force -ErrorAction Stop }
        else { Remove-Computer -WorkgroupName $wg -Force -ErrorAction Stop }
        Write-Ok 'PC removido do domínio.'; $Script:RebootNeeded = $true; Request-Restart
    } catch { Write-Fail $_.Exception.Message }
}

function Menu-Computer {
    while ($true) {
        Get-SystemInfo
        $c = Show-Menu 'NOME DO COMPUTADOR E DOMÍNIO' @(
            'Renomear o computador',
            'Ingressar em um domínio (Active Directory)',
            'Sair do domínio (voltar para grupo de trabalho)',
            'Alterar grupo de trabalho',
            'Testar relação de confiança com o domínio',
            'Reparar relação de confiança (sem sair do domínio)',
            'Abrir Propriedades do Sistema (sysdm.cpl)'
        )
        switch ($c) {
            '1' { Rename-ThisComputer; Wait-Key }
            '2' { Join-ThisComputerToDomain; Wait-Key }
            '3' { Remove-ThisComputerFromDomain; Wait-Key }
            '4' {
                if ($Script:Sys.PartOfDomain) { Write-Warn 'Primeiro saia do domínio.' }
                else {
                    $wg = (Read-Host '  Nome do grupo de trabalho').Trim().ToUpper()
                    if ($wg) { try { Add-Computer -WorkgroupName $wg -ErrorAction Stop; Write-Ok 'Alterado.'; $Script:RebootNeeded = $true } catch { Write-Fail $_.Exception.Message } }
                }
                Wait-Key
            }
            '5' {
                if (-not $Script:Sys.PartOfDomain) { Write-Warn 'Este PC não está em domínio.' }
                elseif (Test-ComputerSecureChannel -ErrorAction SilentlyContinue) { Write-Ok 'Relação de confiança OK.' }
                else { Write-Fail 'Relação de confiança QUEBRADA. Use a opção 6.' }
                Wait-Key
            }
            '6' {
                if ($Script:Sys.PartOfDomain) {
                    $cred = Get-Credential -Message 'Credencial de administrador do domínio'
                    try { if (Test-ComputerSecureChannel -Repair -Credential $cred -ErrorAction Stop) { Write-Ok 'Relação de confiança reparada.' } else { Write-Fail 'Não foi possível reparar.' } }
                    catch { Write-Fail $_.Exception.Message }
                } else { Write-Warn 'Este PC não está em domínio.' }
                Wait-Key
            }
            '7' { Start-Process 'sysdm.cpl' }
            '0' { return }
        }
    }
}

# =====================================================================
#  INFORMAÇÕES DO SISTEMA
# =====================================================================
function Show-SystemSummary {
    Get-SystemInfo
    $i = $Script:Sys
    $bios = Get-CimInstance Win32_BIOS
    $gpu = (Get-CimInstance Win32_VideoController | Select-Object -ExpandProperty Name) -join ' | '
    $up = (Get-Date) - $i.LastBoot
    Write-Step 'Resumo do sistema'
    Write-Host "  Sistema     : $($i.OS) $($i.DisplayVer) (build $($i.Build).$($i.UBR)) $($i.Arch)"
    Write-Host "  Fabricante  : $($i.Manufacturer)   Modelo: $($i.Model)"
    Write-Host "  Nº de série : $($bios.SerialNumber)   BIOS: $($bios.SMBIOSBIOSVersion)"
    Write-Host "  Processador : $($i.CPU)"
    Write-Host "  Memória RAM : $($i.RAMGB) GB"
    Write-Host "  Vídeo       : $gpu"
    Write-Host ("  Ligado há   : {0}d {1}h {2}min" -f $up.Days, $up.Hours, $up.Minutes)
    Write-Host "  Domínio     : $($i.Domain)  (em domínio: $($i.PartOfDomain))"
    Show-DiskHealth
}

function Export-InstalledPrograms {
    param([string]$Folder = $Script:Desktop)
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
              'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
              'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
    $list = Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent } |
            Select-Object DisplayName, DisplayVersion, Publisher, InstallDate | Sort-Object DisplayName -Unique
    $f = Join-Path $Folder "Programas_$env:COMPUTERNAME.csv"
    $list | Export-Csv -Path $f -NoTypeInformation -Delimiter ';' -Encoding UTF8
    Write-Ok "$(@($list).Count) programas exportados para $f"
}

# =====================================================================
#  BACKUP / FORMATAÇÃO / TROCA DE PC
# =====================================================================
$Script:UserFolders = @('Desktop', 'Documents', 'Downloads', 'Pictures', 'Music', 'Videos', 'Favorites', 'Contacts', 'Links', 'Saved Games')

function Get-UserProfiles {
    $skip = @('Public', 'Default', 'Default User', 'All Users', 'defaultuser0', 'WDAGUtilityAccount')
    $list = @()
    try {
        $profiles = Get-CimInstance Win32_UserProfile -ErrorAction Stop | Where-Object { -not $_.Special -and $_.LocalPath -and (Test-Path $_.LocalPath) }
        $list = foreach ($p in $profiles) {
            $n = Split-Path $p.LocalPath -Leaf
            if ($skip -notcontains $n) { [pscustomobject]@{ Name = $n; Path = $p.LocalPath; LastUse = $p.LastUseTime } }
        }
    } catch {
        $list = Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | Where-Object { $skip -notcontains $_.Name } |
                ForEach-Object { [pscustomobject]@{ Name = $_.Name; Path = $_.FullName; LastUse = $_.LastWriteTime } }
    }
    return @($list | Sort-Object Name)
}

function Select-UserProfiles {
    param([switch]$Single)
    $profiles = @(Get-UserProfiles)
    if ($profiles.Count -eq 0) { Write-Fail 'Nenhum perfil de usuário encontrado.'; return @() }
    for ($n = 0; $n -lt $profiles.Count; $n++) {
        $p = $profiles[$n]
        $me = if ($p.Path -eq $env:USERPROFILE) { '  (usuário atual)' } else { '' }
        $lu = if ($p.LastUse) { ([datetime]$p.LastUse).ToString('dd/MM/yyyy') } else { '-' }
        Write-Host ("  [{0,2}] {1,-28} último uso: {2}{3}" -f ($n + 1), $p.Name, $lu, $me)
    }
    if ($Single) {
        $r = Read-Host '  Número do usuário'
        if ($r -match '^\d+$' -and [int]$r -ge 1 -and [int]$r -le $profiles.Count) { return @($profiles[[int]$r - 1]) }
        return @()
    }
    $r = Read-Host '  Usuários (ex: 1,3  ou  T para todos)'
    if ($r.Trim().ToUpper() -eq 'T') { return $profiles }
    $sel = @(ConvertFrom-Selection -Text $r -Max $profiles.Count)
    return @($sel | ForEach-Object { $profiles[$_ - 1] })
}

function Select-BackupDrive {
    param([string]$Purpose = 'destino do backup')
    $sysLetter = $env:SystemDrive.TrimEnd(':')
    $vols = @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.Size -gt 0 -and (@('Fixed', 'Removable') -contains [string]$_.DriveType) } | Sort-Object DriveLetter)
    Write-Host ''
    Write-Host "  Escolha o ${Purpose}:" -ForegroundColor Cyan
    for ($n = 0; $n -lt $vols.Count; $n++) {
        $v = $vols[$n]
        $tag = ''
        if ([string]$v.DriveLetter -eq $sysLetter) { $tag = '  (disco do sistema)' }
        elseif ([string]$v.DriveType -eq 'Removable') { $tag = '  (removível)' }
        Write-Host ("  [{0}] {1}:  {2,-18} {3,8:N1} GB livres de {4,8:N1} GB{5}" -f ($n + 1), $v.DriveLetter, $v.FileSystemLabel, ($v.SizeRemaining / 1GB), ($v.Size / 1GB), $tag)
    }
    Write-Host '  [P] Digitar um caminho (ex: \\servidor\pasta ou D:\Backups)'
    $r = (Read-Host '  Opção').Trim()
    if ($r.ToUpper() -eq 'P') {
        $p = (Read-Host '  Caminho').Trim().Trim('"')
        if ($p) { return $p }
        return $null
    }
    if ($r -match '^\d+$' -and [int]$r -ge 1 -and [int]$r -le $vols.Count) { return ('{0}:\' -f $vols[[int]$r - 1].DriveLetter) }
    return $null
}

function New-BackupRoot {
    param([string]$Base)
    $root = Join-Path $Base ("CanivetePC_Backup\{0}_{1:yyyyMMdd_HHmm}" -f $env:COMPUTERNAME, (Get-Date))
    try { New-Item -ItemType Directory -Path $root -Force -ErrorAction Stop | Out-Null }
    catch { Write-Fail "Não foi possível criar $root : $($_.Exception.Message)"; return $null }
    $m = [ordered]@{
        Ferramenta = "CanivetePC $Script:Version"
        Computador = $env:COMPUTERNAME
        Data       = (Get-Date).ToString('dd/MM/yyyy HH:mm')
        Sistema    = "$($Script:Sys.OS) build $($Script:Sys.Build)"
        Usuarios   = @()
    }
    $m | ConvertTo-Json | Set-Content -Path (Join-Path $root 'manifest.json') -Encoding UTF8
    return $root
}

function Select-BackupFolder {
    $d = Select-BackupDrive -Purpose 'local onde está o backup'
    if (-not $d) { return $null }
    if (Test-Path (Join-Path $d 'manifest.json')) { return $d }
    $base = Join-Path $d 'CanivetePC_Backup'
    if (-not (Test-Path $base)) { $base = $d }
    $list = @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
              Where-Object { Test-Path (Join-Path $_.FullName 'manifest.json') } | Sort-Object Name -Descending)
    if ($list.Count -eq 0) { Write-Fail 'Nenhum backup do Canivete encontrado nesse local.'; return $null }
    Write-Host ''
    for ($n = 0; $n -lt $list.Count; $n++) {
        $sz = ''
        Write-Host ("  [{0}] {1}{2}" -f ($n + 1), $list[$n].Name, $sz)
    }
    $r = Read-Host '  Qual backup'
    if ($r -match '^\d+$' -and [int]$r -ge 1 -and [int]$r -le $list.Count) { return $list[[int]$r - 1].FullName }
    return $null
}

function Get-FolderSize {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [int64]0 }
    $s = (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    if ($s) { return [int64]$s }
    return [int64]0
}

function Invoke-Robocopy {
    param([string]$Source, [string]$Dest, [string]$Files, [switch]$NoRecurse)
    if (-not (Test-Path -LiteralPath $Source)) { return $true }
    $a = "`"$($Source.TrimEnd('\'))`" `"$($Dest.TrimEnd('\'))`""
    if ($Files) { $a += " $Files" }
    if (-not $NoRecurse) { $a += ' /E' }
    $a += ' /R:1 /W:1 /XJ /MT:8 /DCOPY:T /NP /NFL /NDL /NJH /XF desktop.ini thumbs.db ~$* *.tmp'
    $code = Invoke-Exe 'robocopy.exe' $a
    return ($code -lt 8)
}

function Close-AppsForBackup {
    $names = @('OUTLOOK', 'chrome', 'msedge', 'firefox', 'brave', 'Microsoft.Notes')
    $running = @(Get-Process -Name $names -ErrorAction SilentlyContinue)
    if ($running.Count -eq 0) { return }
    Write-Warn "Programas abertos que podem impedir a cópia: $(($running | Select-Object -ExpandProperty ProcessName -Unique) -join ', ')"
    if (Confirm-Action 'Fechar esses programas agora? (salve o trabalho antes)') {
        $running | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
}

function ConvertTo-BookmarkHtml {
    # Converte o arquivo "Bookmarks" (Chrome/Edge/Brave) em HTML importável por qualquer navegador
    param([string]$JsonPath, [string]$HtmlPath)
    try { $j = Get-Content -LiteralPath $JsonPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE NETSCAPE-Bookmark-file-1>')
    [void]$sb.AppendLine('<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">')
    [void]$sb.AppendLine('<TITLE>Bookmarks</TITLE><H1>Bookmarks</H1><DL><p>')
    $walk = {
        param($node)
        if ($node.type -eq 'url') {
            [void]$sb.AppendLine(('<DT><A HREF="{0}">{1}</A>' -f [Net.WebUtility]::HtmlEncode($node.url), [Net.WebUtility]::HtmlEncode($node.name)))
        } elseif ($node.type -eq 'folder') {
            [void]$sb.AppendLine(('<DT><H3>{0}</H3><DL><p>' -f [Net.WebUtility]::HtmlEncode($node.name)))
            foreach ($c in $node.children) { & $walk $c }
            [void]$sb.AppendLine('</DL><p>')
        }
    }
    foreach ($r in @($j.roots.bookmark_bar, $j.roots.other, $j.roots.synced)) { if ($r) { & $walk $r } }
    [void]$sb.AppendLine('</DL><p>')
    [IO.File]::WriteAllText($HtmlPath, $sb.ToString(), (New-Object Text.UTF8Encoding($false)))
}

function Backup-BrowserBookmarks {
    param([string]$UserPath, [string]$Dest)
    $chromium = [ordered]@{
        'Chrome' = 'AppData\Local\Google\Chrome\User Data'
        'Edge'   = 'AppData\Local\Microsoft\Edge\User Data'
        'Brave'  = 'AppData\Local\BraveSoftware\Brave-Browser\User Data'
    }
    foreach ($b in $chromium.Keys) {
        $root = Join-Path $UserPath $chromium[$b]
        if (-not (Test-Path $root)) { continue }
        $profs = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' })
        foreach ($p in $profs) {
            $bm = Join-Path $p.FullName 'Bookmarks'
            if (-not (Test-Path $bm)) { continue }
            $d = Join-Path $Dest "$b\$($p.Name)"
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            Copy-Item -LiteralPath $bm -Destination $d -Force -ErrorAction SilentlyContinue
            ConvertTo-BookmarkHtml -JsonPath $bm -HtmlPath (Join-Path $d "Favoritos_$($b)_$($p.Name -replace ' ', '').html")
            Write-Ok "Favoritos do $b ($($p.Name))"
        }
    }
    $ff = Join-Path $UserPath 'AppData\Roaming\Mozilla\Firefox\Profiles'
    if (Test-Path $ff) {
        foreach ($p in Get-ChildItem -LiteralPath $ff -Directory -ErrorAction SilentlyContinue) {
            $d = Join-Path $Dest "Firefox\$($p.Name)"
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            foreach ($f in @('places.sqlite', 'favicons.sqlite')) {
                $src = Join-Path $p.FullName $f
                if (Test-Path $src) { Copy-Item -LiteralPath $src -Destination $d -Force -ErrorAction SilentlyContinue }
            }
            $bb = Join-Path $p.FullName 'bookmarkbackups'
            if (Test-Path $bb) { Copy-Item -LiteralPath $bb -Destination $d -Recurse -Force -ErrorAction SilentlyContinue }
            Write-Ok "Favoritos do Firefox ($($p.Name))"
        }
    }
}

function Backup-UserData {
    param([string]$BackupRoot, [object[]]$Users)
    foreach ($u in $Users) {
        Write-Step "Usuário: $($u.Name)"
        $ud = Join-Path $BackupRoot "Usuarios\$($u.Name)"
        foreach ($f in $Script:UserFolders) {
            $src = Join-Path $u.Path $f
            if (Test-Path -LiteralPath $src) {
                Write-Info "Copiando $f ..."
                if (-not (Invoke-Robocopy -Source $src -Dest (Join-Path $ud "Arquivos\$f"))) { Write-Warn "Alguns arquivos de $f não foram copiados (veja acima)." }
            }
        }
        foreach ($o in @(Get-ChildItem -LiteralPath $u.Path -Directory -Filter 'OneDrive*' -ErrorAction SilentlyContinue)) {
            if (Confirm-Action "Copiar também '$($o.Name)'? (arquivos que estão só na nuvem serão baixados)" $false) {
                [void](Invoke-Robocopy -Source $o.FullName -Dest (Join-Path $ud "Arquivos\$($o.Name)"))
            }
        }
        Backup-BrowserBookmarks -UserPath $u.Path -Dest (Join-Path $ud 'Navegadores')

        $sig = Join-Path $u.Path 'AppData\Roaming\Microsoft\Signatures'
        if (Test-Path $sig) { Write-Info 'Copiando assinaturas do Outlook...'; [void](Invoke-Robocopy -Source $sig -Dest (Join-Path $ud 'Outlook\Assinaturas')) }
        $ol = Join-Path $u.Path 'AppData\Local\Microsoft\Outlook'
        if (@(Get-ChildItem -LiteralPath $ol -Filter *.pst -ErrorAction SilentlyContinue).Count -gt 0) {
            Write-Info 'Copiando arquivos PST do Outlook...'
            [void](Invoke-Robocopy -Source $ol -Dest (Join-Path $ud 'Outlook\PST') -Files '*.pst' -NoRecurse)
        }
        $sn = Join-Path $u.Path 'AppData\Local\Packages\Microsoft.MicrosoftStickyNotes_8wekyb3d8bbwe\LocalState'
        if (Test-Path $sn) { Write-Info 'Copiando Notas Autoadesivas...'; [void](Invoke-Robocopy -Source $sn -Dest (Join-Path $ud 'StickyNotes') -NoRecurse) }
    }
}

function Backup-OtherPsts {
    param([string]$Dest, [object[]]$Users)
    Write-Info "Procurando arquivos .pst no disco $env:SystemDrive (pode demorar)..."
    $excluded = @('Windows', 'Program Files', 'Program Files (x86)', 'ProgramData', '$Recycle.Bin', 'System Volume Information', 'Recovery', 'PerfLogs', '$WinREAgent', 'Windows.old')
    $covered = @(foreach ($u in $Users) {
        foreach ($f in $Script:UserFolders) { (Join-Path $u.Path $f) + '\' }
        (Join-Path $u.Path 'AppData\Local\Microsoft\Outlook') + '\'
    })
    $found = New-Object System.Collections.Generic.List[object]
    Get-ChildItem "$env:SystemDrive\" -Filter *.pst -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $found.Add($_) }
    foreach ($t in Get-ChildItem "$env:SystemDrive\" -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $excluded -notcontains $_.Name }) {
        Get-ChildItem -LiteralPath $t.FullName -Filter *.pst -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $found.Add($_) }
    }
    $extra = @($found | Where-Object { $p = $_.FullName; -not ($covered | Where-Object { $p.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }) })
    if ($extra.Count -eq 0) { Write-Ok 'Nenhum PST adicional encontrado.'; return }
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    foreach ($f in $extra) {
        $name = "$($f.Directory.Name)_$($f.Name)"
        Write-Info ("Copiando {0} ({1:N0} MB)" -f $f.FullName, ($f.Length / 1MB))
        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $Dest $name) -Force -ErrorAction SilentlyContinue
    }
    @($extra | ForEach-Object { $_.FullName }) | Set-Content (Join-Path $Dest 'origem_dos_arquivos.txt') -Encoding UTF8
    Write-Ok "$($extra.Count) PST(s) adicionais copiados."
}

function Backup-WifiProfiles {
    param([string]$Dest)
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    [void](Invoke-Exe 'netsh.exe' "wlan export profile key=clear folder=`"$Dest`"")
    $n = @(Get-ChildItem $Dest -Filter *.xml -ErrorAction SilentlyContinue).Count
    if ($n -gt 0) { Write-Ok "$n rede(s) Wi-Fi salvas (com senha)." } else { Write-Info 'Nenhuma rede Wi-Fi para salvar.' }
}

function Restore-WifiProfiles {
    param([string]$Folder)
    foreach ($x in @(Get-ChildItem $Folder -Filter *.xml -ErrorAction SilentlyContinue)) {
        $code = Invoke-Exe 'netsh.exe' "wlan add profile filename=`"$($x.FullName)`" user=all"
        if ($code -eq 0) { Write-Ok "Wi-Fi importado: $($x.BaseName)" } else { Write-Warn "Falhou: $($x.BaseName)" }
    }
}

function Backup-Printers {
    param([string]$Dest)
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    try { Get-Printer -ErrorAction Stop | Select-Object Name, DriverName, PortName, Shared | Format-Table -AutoSize | Out-String -Width 250 | Set-Content (Join-Path $Dest 'lista_impressoras.txt') -Encoding UTF8 } catch {}
    try { Get-PrinterPort -ErrorAction Stop | Where-Object { $_.PrinterHostAddress } | Select-Object Name, PrinterHostAddress | Format-Table -AutoSize | Out-String | Add-Content (Join-Path $Dest 'lista_impressoras.txt') -Encoding UTF8 } catch {}
    $brm = Join-Path $env:SystemRoot 'System32\spool\tools\PrintBrm.exe'
    if (-not (Test-Path $brm)) { Write-Warn 'PrintBrm não disponível nesta edição; salvei apenas a lista de impressoras.'; return }
    $f = Join-Path $Dest "Impressoras_$env:COMPUTERNAME.printerExport"
    Write-Info 'Exportando impressoras, portas e drivers (PrintBrm)...'
    $code = Invoke-Exe $brm "-B -F `"$f`" -O FORCE"
    if ($code -eq 0 -and (Test-Path $f)) { Write-Ok 'Impressoras exportadas.' } else { Write-Warn "PrintBrm retornou $code." }
}

function Restore-Printers {
    param([string]$File)
    $brm = Join-Path $env:SystemRoot 'System32\spool\tools\PrintBrm.exe'
    if (-not (Test-Path $brm)) { Write-Fail 'PrintBrm não disponível nesta edição do Windows.'; return }
    if (-not $File) { $File = (Read-Host '  Caminho do arquivo .printerExport').Trim().Trim('"') }
    if (-not $File -or -not (Test-Path $File)) { Write-Fail 'Arquivo não encontrado.'; return }
    Write-Info 'Importando impressoras (PrintBrm)...'
    [void](Invoke-Exe $brm "-R -F `"$File`" -O FORCE")
}

function Backup-Drivers {
    param([string]$Dest)
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    Write-Info 'Exportando drivers de terceiros (pode levar alguns minutos)...'
    try {
        $d = @(Export-WindowsDriver -Online -Destination $Dest -ErrorAction Stop)
        $d | Select-Object ClassName, ProviderName, Version, Date, OriginalFileName | Sort-Object ClassName |
            Format-Table -AutoSize | Out-String -Width 300 | Set-Content (Join-Path $Dest 'lista_drivers.txt') -Encoding UTF8
        Write-Ok "$($d.Count) drivers exportados."
        return $true
    } catch {
        $code = Invoke-Exe 'dism.exe' "/Online /Export-Driver /Destination:`"$Dest`""
        return ($code -eq 0)
    }
}

function Restore-Drivers {
    param([string]$Folder)
    if (-not $Folder) {
        $root = Select-BackupFolder
        if ($root) { $Folder = Join-Path $root 'Drivers' }
        if (-not $Folder -or -not (Test-Path $Folder)) { $Folder = (Read-Host '  Pasta com os drivers (.inf)').Trim().Trim('"') }
    }
    if (-not $Folder -or -not (Test-Path $Folder)) { Write-Fail 'Pasta não encontrada.'; return }
    Write-Info 'Instalando drivers (pode levar alguns minutos)...'
    [void](Invoke-Exe 'pnputil.exe' "/add-driver `"$Folder\*.inf`" /subdirs /install")
    $Script:RebootNeeded = $true
    Write-Ok 'Drivers adicionados. Reinicie o PC.'
}

function Export-ProgramList {
    param([string]$Dest)
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    Export-InstalledPrograms -Folder $Dest
    $wg = Get-Winget
    if ($wg) {
        $f = Join-Path $Dest 'winget_programas.json'
        [void](Invoke-Exe $wg "export -o `"$f`" --accept-source-agreements")
        if (Test-Path $f) {
            $n = 0
            try { $n = @((Get-Content $f -Raw | ConvertFrom-Json).Sources | ForEach-Object { $_.Packages }).Count } catch {}
            Write-Ok "$n programas prontos para reinstalação automática (winget)."
        }
    } else { Write-Warn 'winget indisponível: salvei apenas a lista (CSV).' }
}

function Import-ProgramList {
    param([string]$File)
    if (-not $File) {
        $root = Select-BackupFolder
        if ($root) { $File = Join-Path $root 'Programas\winget_programas.json' }
        if (-not $File -or -not (Test-Path $File)) { $File = (Read-Host '  Caminho do arquivo winget_programas.json').Trim().Trim('"') }
    }
    if (-not $File -or -not (Test-Path $File)) { Write-Fail 'Arquivo não encontrado.'; return }
    $pk = @()
    try { $pk = @((Get-Content $File -Raw | ConvertFrom-Json).Sources | ForEach-Object { $_.Packages } | ForEach-Object { $_.PackageIdentifier }) } catch {}
    Write-Host "  $($pk.Count) programas na lista:" -ForegroundColor Cyan
    Write-Host ('  ' + ($pk -join ', ')) -ForegroundColor DarkGray
    if (-not (Confirm-Action 'Reinstalar todos?')) { return }
    $wg = Get-Winget
    if (-not $wg) { Write-Fail 'winget indisponível.'; return }
    [void](Invoke-Exe $wg "import -i `"$File`" --accept-package-agreements --accept-source-agreements --ignore-unavailable --ignore-versions")
    Update-SessionPath
    Write-Ok 'Reinstalação concluída (programas indisponíveis no winget foram ignorados).'
}

function Get-ActivationInfo {
    try {
        $l = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f'" -ErrorAction Stop | Select-Object -First 1
        $code = [int]$l.LicenseStatus
        $st = switch ($code) { 1 { 'Ativado' } 0 { 'Não licenciado' } 5 { 'NÃO ATIVADO (notificação)' } default { "Pendente/carência (código $code)" } }
        return [pscustomobject]@{ Status = $st; Ativado = ($code -eq 1); Canal = $l.ProductKeyChannel; Final = $l.PartialProductKey; Produto = $l.Name }
    } catch {
        return [pscustomobject]@{ Status = 'Desconhecido'; Ativado = $false; Canal = ''; Final = ''; Produto = '' }
    }
}

function Get-OfficeInfo {
    $c = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
    if ($c) { return "$($c.ProductReleaseIds) - versão $($c.VersionToReport) ($($c.Platform))" }
    return 'Não encontrado (Click-to-Run)'
}

function Get-BitLockerRecoveryInfo {
    $out = @()
    try {
        foreach ($v in Get-BitLockerVolume -ErrorAction Stop) {
            $rp = @($v.KeyProtector | Where-Object { [string]$_.KeyProtectorType -eq 'RecoveryPassword' })
            foreach ($k in $rp) { $out += ("{0}  Status: {1}  ID: {2}  CHAVE DE RECUPERAÇÃO: {3}" -f $v.MountPoint, $v.ProtectionStatus, $k.KeyProtectorId, $k.RecoveryPassword) }
            if ($rp.Count -eq 0 -and [string]$v.ProtectionStatus -eq 'On') { $out += "$($v.MountPoint)  Protegido, mas sem senha de recuperação numérica." }
        }
    } catch {}
    return $out
}

function Get-PCInfoText {
    Get-SystemInfo
    $i    = $Script:Sys
    $bios = Get-CimInstance Win32_BIOS
    $bb   = Get-CimInstance Win32_BaseBoard
    $osi  = Get-CimInstance Win32_OperatingSystem
    $act  = Get-ActivationInfo
    $oem  = $null
    try { $oem = (Get-CimInstance SoftwareLicensingService).OA3xOriginalProductKey } catch {}
    $L = New-Object System.Collections.Generic.List[string]
    $L.Add("==== INFORMAÇÕES DO PC - $env:COMPUTERNAME ====")
    $L.Add("Gerado em        : $(Get-Date -Format 'dd/MM/yyyy HH:mm') (CanivetePC $Script:Version)")
    $L.Add('')
    $L.Add("Fabricante       : $($i.Manufacturer)")
    $L.Add("Modelo           : $($i.Model)")
    $L.Add("Nº de série      : $($bios.SerialNumber)")
    $L.Add("Placa-mãe        : $($bb.Manufacturer) $($bb.Product)  (S/N $($bb.SerialNumber))")
    $bdate = if ($bios.ReleaseDate) { $bios.ReleaseDate.ToString('dd/MM/yyyy') } else { '' }
    $L.Add("BIOS             : $($bios.SMBIOSBIOSVersion)  $bdate")
    $L.Add("Processador      : $($i.CPU)")
    $L.Add("Memória RAM      : $($i.RAMGB) GB")
    foreach ($m in Get-CimInstance Win32_PhysicalMemory) {
        $L.Add(("   - {0}: {1} GB  {2} MHz  {3}  {4}" -f $m.DeviceLocator, ($m.Capacity / 1GB), $m.Speed, "$($m.Manufacturer)".Trim(), "$($m.PartNumber)".Trim()))
    }
    foreach ($d in Get-CimInstance Win32_DiskDrive) {
        $L.Add(("Disco            : {0}  {1:N0} GB  S/N {2}" -f $d.Model, ($d.Size / 1GB), "$($d.SerialNumber)".Trim()))
    }
    foreach ($g in Get-CimInstance Win32_VideoController) { $L.Add("Vídeo            : $($g.Name)  (driver $($g.DriverVersion))") }
    $L.Add('')
    $L.Add("Sistema          : $($i.OS) $($i.DisplayVer)  build $($i.Build).$($i.UBR)  $($i.Arch)")
    $L.Add("Instalado em     : $($osi.InstallDate.ToString('dd/MM/yyyy'))")
    $L.Add("Ativação         : $($act.Status)  | Canal: $($act.Canal)  | Chave instalada termina em: $($act.Final)")
    $L.Add("CHAVE OEM (BIOS) : $(if ($oem) { $oem } else { 'não há chave gravada no firmware' })")
    $L.Add("Office           : $(Get-OfficeInfo)")
    $L.Add("Domínio/Grupo    : $($i.Domain)  (em domínio: $($i.PartOfDomain))")
    $L.Add('')
    $bl = @(Get-BitLockerRecoveryInfo)
    if ($bl.Count -gt 0) {
        $L.Add('BITLOCKER - GUARDE ESTAS CHAVES EM LOCAL SEGURO:')
        foreach ($b in $bl) { $L.Add("   $b") }
        $L.Add('')
    }
    $L.Add('Usuários locais:')
    try { foreach ($u in Get-LocalUser -ErrorAction Stop) { $L.Add(("   - {0,-25} {1}" -f $u.Name, $(if ($u.Enabled) { 'ativo' } else { 'desativado' }))) } } catch {}
    $L.Add('Perfis neste PC  : ' + ((Get-UserProfiles | Select-Object -ExpandProperty Name) -join ', '))
    $L.Add('')
    $L.Add('Rede:')
    try {
        foreach ($a in Get-NetAdapter -ErrorAction Stop | Where-Object { $_.HardwareInterface }) {
            $ip = (Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty IPAddress) -join ', '
            $L.Add(("   - {0,-20} {1}  MAC {2}  IP {3}  [{4}]" -f $a.Name, $a.InterfaceDescription, $a.MacAddress, $ip, $a.Status))
        }
    } catch {}
    $L.Add('')
    $L.Add('Impressoras:')
    try { foreach ($p in Get-Printer -ErrorAction Stop) { $L.Add("   - $($p.Name)  | driver: $($p.DriverName) | porta: $($p.PortName)") } } catch {}
    $L.Add('')
    $L.Add('Unidades de rede mapeadas (usuário atual):')
    $maps = @(Get-ChildItem 'HKCU:\Network' -ErrorAction SilentlyContinue)
    if ($maps.Count -eq 0) { $L.Add('   (nenhuma)') }
    foreach ($k in $maps) { $L.Add("   - $($k.PSChildName): $((Get-ItemProperty $k.PSPath).RemotePath)") }
    return $L.ToArray()
}

function Save-PCInfo {
    param([string]$Dest)
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    $f = Join-Path $Dest "Info_$env:COMPUTERNAME.txt"
    [IO.File]::WriteAllLines($f, [string[]](Get-PCInfoText), (New-Object Text.UTF8Encoding($true)))
    Write-Ok "Informações salvas em $f"
    if (@(Get-BitLockerRecoveryInfo).Count -gt 0) { Write-Warn 'O arquivo contém as CHAVES DO BITLOCKER. Guarde em local seguro.' }
    return $f
}

function Invoke-Backup {
    param([switch]$Full)
    Show-Header
    Write-Step $(if ($Full) { 'BACKUP COMPLETO PRÉ-FORMATAÇÃO' } else { 'BACKUP DOS ARQUIVOS DOS USUÁRIOS' })
    Write-Host ''
    Write-Host '  De quais usuários?' -ForegroundColor Cyan
    $users = @(Select-UserProfiles)
    if ($users.Count -eq 0) { return }
    $base = Select-BackupDrive
    if (-not $base) { return }
    if ($base.TrimEnd('\') -eq $env:SystemDrive) {
        Write-Warn 'Você escolheu o disco do sistema. Se for formatar, o backup será APAGADO!'
        if (-not (Confirm-Action 'Continuar mesmo assim?' $false)) { return }
    }

    Write-Info 'Calculando o tamanho das pastas...'
    $total = [int64]0
    foreach ($u in $users) { foreach ($f in $Script:UserFolders) { $total += Get-FolderSize (Join-Path $u.Path $f) } }
    $free = $null
    try { $free = (New-Object IO.DriveInfo($base)).AvailableFreeSpace } catch {}
    $freeTxt = if ($free) { " | Livre no destino: {0:N1} GB" -f ($free / 1GB) } else { '' }
    Write-Info ("Tamanho estimado das pastas pessoais: {0:N1} GB{1}" -f ($total / 1GB), $freeTxt)
    if ($free -and $total -gt $free) {
        Write-Fail 'Espaço insuficiente no destino.'
        if (-not (Confirm-Action 'Continuar mesmo assim?' $false)) { return }
    }
    if (-not (Confirm-Action 'Iniciar o backup?')) { return }

    Close-AppsForBackup
    $root = New-BackupRoot $base
    if (-not $root) { return }
    $start = Get-Date
    if ($Full) {
        Write-Step 'Informações do PC (chave OEM, serial, modelo, BitLocker)'
        [void](Save-PCInfo -Dest (Join-Path $root 'Info'))
        Write-Step 'Lista de programas instalados'
        Export-ProgramList -Dest (Join-Path $root 'Programas')
        Write-Step 'Redes Wi-Fi'
        Backup-WifiProfiles -Dest (Join-Path $root 'WiFi')
        Write-Step 'Impressoras'
        Backup-Printers -Dest (Join-Path $root 'Impressoras')
        if (Confirm-Action 'Incluir backup dos drivers (recomendado antes de formatar)?') {
            Write-Step 'Drivers'
            [void](Backup-Drivers -Dest (Join-Path $root 'Drivers'))
        }
    }
    Backup-UserData -BackupRoot $root -Users $users
    if ($Full -and (Confirm-Action 'Procurar arquivos .pst do Outlook em outras pastas do disco?' $false)) {
        Backup-OtherPsts -Dest (Join-Path $root 'Outlook_PST_outros') -Users $users
    }
    try {
        $mf = Join-Path $root 'manifest.json'
        $m = Get-Content $mf -Raw | ConvertFrom-Json
        $m.Usuarios = @($users | ForEach-Object { $_.Name })
        $m | ConvertTo-Json | Set-Content $mf -Encoding UTF8
    } catch {}
    $size = Get-FolderSize $root
    Write-Line
    Write-Ok ("Backup concluído em {0:hh\:mm\:ss}. Tamanho total: {1:N1} GB" -f ((Get-Date) - $start), ($size / 1GB))
    Write-Ok "Local: $root"
    Write-Info 'Confira o backup antes de formatar (abra algumas pastas e arquivos).'
    Start-Process explorer.exe $root
}

function Get-UserFolderPath {
    param($Prof, [string]$Name)
    if ($Prof.Path -eq $env:USERPROFILE) {
        $map = @{ 'Desktop' = 'Desktop'; 'Documents' = 'MyDocuments'; 'Pictures' = 'MyPictures'; 'Music' = 'MyMusic'; 'Videos' = 'MyVideos'; 'Favorites' = 'Favorites' }
        if ($map.ContainsKey($Name)) {
            $p = [Environment]::GetFolderPath($map[$Name])
            if ($p) { return $p }
        }
        if ($Name -eq 'Downloads') {
            $p = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
            if ($p) { return [Environment]::ExpandEnvironmentVariables($p) }
        }
    }
    return (Join-Path $Prof.Path $Name)
}

function Restore-UserData {
    param([string]$Source, $Target)
    $arq = Join-Path $Source 'Arquivos'
    if (Test-Path $arq) {
        foreach ($f in Get-ChildItem -LiteralPath $arq -Directory) {
            $dst = Get-UserFolderPath -Prof $Target -Name $f.Name
            Write-Info "Restaurando $($f.Name) -> $dst"
            [void](Invoke-Robocopy -Source $f.FullName -Dest $dst)
        }
    }
    $desk = Get-UserFolderPath -Prof $Target -Name 'Desktop'
    $nav = Join-Path $Source 'Navegadores'
    if (Test-Path $nav) {
        $favDir = Join-Path $desk 'Favoritos do backup'
        [void](Invoke-Robocopy -Source $nav -Dest $favDir -Files '*.html *.jsonlz4')
        Write-Ok "Favoritos copiados para '$favDir'."
        Write-Info 'Chrome/Edge: Favoritos > Importar favoritos > Arquivo HTML.  Firefox: Favoritos > Gerenciar > Restaurar.'
    }
    $sig = Join-Path $Source 'Outlook\Assinaturas'
    if (Test-Path $sig) {
        [void](Invoke-Robocopy -Source $sig -Dest (Join-Path $Target.Path 'AppData\Roaming\Microsoft\Signatures'))
        Write-Ok 'Assinaturas do Outlook restauradas.'
    }
    $pst = Join-Path $Source 'Outlook\PST'
    if (Test-Path $pst) {
        $pd = Join-Path (Get-UserFolderPath -Prof $Target -Name 'Documents') 'Outlook PST (backup)'
        [void](Invoke-Robocopy -Source $pst -Dest $pd)
        Write-Ok "PSTs copiados para '$pd'. No Outlook: Arquivo > Abrir e Exportar > Abrir Arquivo de Dados do Outlook."
    }
    $sn = Join-Path $Source 'StickyNotes'
    $snDst = Join-Path $Target.Path 'AppData\Local\Packages\Microsoft.MicrosoftStickyNotes_8wekyb3d8bbwe\LocalState'
    if ((Test-Path $sn) -and (Test-Path $snDst)) {
        Get-Process -Name 'Microsoft.Notes' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        [void](Invoke-Robocopy -Source $sn -Dest $snDst -NoRecurse)
        Write-Ok 'Notas Autoadesivas restauradas.'
    }
}

function Restore-Backup {
    Show-Header
    Write-Step 'RESTAURAR BACKUP'
    $root = Select-BackupFolder
    if (-not $root) { return }
    try {
        $m = Get-Content (Join-Path $root 'manifest.json') -Raw | ConvertFrom-Json
        Write-Info "Backup do PC $($m.Computador) feito em $($m.Data) ($($m.Sistema))"
    } catch {}
    $uroot = Join-Path $root 'Usuarios'
    if (Test-Path $uroot) {
        foreach ($bu in Get-ChildItem -LiteralPath $uroot -Directory) {
            Write-Step "Backup do usuário '$($bu.Name)'"
            if (-not (Confirm-Action 'Restaurar os arquivos deste usuário?')) { continue }
            Write-Host '  Restaurar para qual usuário deste PC? (o usuário precisa ter feito logon ao menos uma vez)' -ForegroundColor Cyan
            $t = @(Select-UserProfiles -Single)
            if ($t.Count -eq 0) { continue }
            Restore-UserData -Source $bu.FullName -Target $t[0]
        }
    }
    $wifi = Join-Path $root 'WiFi'
    if ((Test-Path $wifi) -and @(Get-ChildItem $wifi -Filter *.xml -ErrorAction SilentlyContinue).Count -gt 0 -and (Confirm-Action 'Importar as redes Wi-Fi salvas?')) {
        Restore-WifiProfiles -Folder $wifi
    }
    $pf = Get-ChildItem (Join-Path $root 'Impressoras') -Filter *.printerExport -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pf -and (Confirm-Action 'Restaurar as impressoras?' $false)) { Restore-Printers -File $pf.FullName }
    $drv = Join-Path $root 'Drivers'
    if ((Test-Path $drv) -and (Confirm-Action 'Instalar os drivers do backup? (use só se for o MESMO computador)' $false)) { Restore-Drivers -Folder $drv }
    $wj = Join-Path $root 'Programas\winget_programas.json'
    if ((Test-Path $wj) -and (Confirm-Action 'Reinstalar os programas da lista (winget)?' $false)) { Import-ProgramList -File $wj }
    Write-Line
    Write-Ok 'Restauração concluída.'
    Request-Restart
}

function Invoke-SingleBackupTask {
    param([ValidateSet('Programas', 'Drivers', 'Info')][string]$Task)
    $base = Select-BackupDrive
    if (-not $base) { return }
    $root = New-BackupRoot $base
    if (-not $root) { return }
    switch ($Task) {
        'Programas' { Export-ProgramList -Dest (Join-Path $root 'Programas') }
        'Drivers'   { [void](Backup-Drivers -Dest (Join-Path $root 'Drivers')) }
        'Info'      { [void](Save-PCInfo -Dest (Join-Path $root 'Info')) }
    }
    Write-Ok "Salvo em $root"
    Start-Process explorer.exe $root
}

function Menu-Backup {
    while ($true) {
        $c = Show-Menu 'BACKUP / FORMATAÇÃO / TROCA DE PC' @(
            'BACKUP COMPLETO PRÉ-FORMATAÇÃO (arquivos, favoritos, Outlook, Wi-Fi, impressoras, programas, drivers, chaves)',
            'Backup só dos arquivos dos usuários',
            'RESTAURAR um backup',
            '-',
            'Exportar lista de programas instalados',
            'Reinstalar programas a partir de uma lista (winget import)',
            'Backup dos drivers',
            'Restaurar drivers de uma pasta',
            'Salvar informações do PC (chave OEM, serial, modelo, BitLocker)',
            'Mostrar chave OEM / BitLocker na tela'
        )
        switch ($c) {
            '1'  { Invoke-Backup -Full; Wait-Key }
            '2'  { Invoke-Backup; Wait-Key }
            '3'  { Restore-Backup; Wait-Key }
            '5'  { Invoke-SingleBackupTask -Task Programas; Wait-Key }
            '6'  { Import-ProgramList; Wait-Key }
            '7'  { Invoke-SingleBackupTask -Task Drivers; Wait-Key }
            '8'  { Restore-Drivers; Wait-Key }
            '9'  { Invoke-SingleBackupTask -Task Info; Wait-Key }
            '10' { Get-PCInfoText | Out-Host; Wait-Key }
            '0'  { return }
        }
    }
}

# =====================================================================
#  IMPRESSORAS
# =====================================================================
function Get-DefaultPrinterName {
    try { return (Get-CimInstance Win32_Printer -Filter 'Default=TRUE' -ErrorAction Stop | Select-Object -First 1).Name } catch { return $null }
}

function Show-Printers {
    $def = Get-DefaultPrinterName
    $list = @()
    try { $list = @(Get-Printer -ErrorAction Stop | Sort-Object Name) } catch { Write-Fail "Spooler indisponível: $($_.Exception.Message)"; return @() }
    if ($list.Count -eq 0) { Write-Info 'Nenhuma impressora instalada.'; return @() }
    for ($n = 0; $n -lt $list.Count; $n++) {
        $p = $list[$n]
        $jobs = @(Get-PrintJob -PrinterName $p.Name -ErrorAction SilentlyContinue).Count
        $flags = @()
        if ($p.Name -eq $def) { $flags += 'PADRÃO' }
        if ($p.Name -match '\((C[oó]pia|Copy) \d+\)') { $flags += 'DUPLICADA?' }
        if ([string]$p.PrinterStatus -match 'Offline|Error') { $flags += [string]$p.PrinterStatus }
        $col = if ($flags -match 'DUPLICADA|Offline|Error') { 'Yellow' } else { 'White' }
        $ft = if ($flags.Count) { '  [' + ($flags -join ', ') + ']' } else { '' }
        Write-Host ("  [{0,2}] {1}{2}" -f ($n + 1), $p.Name, $ft) -ForegroundColor $col
        Write-Host ("       Driver: {0} | Porta: {1} | Fila: {2} documento(s){3}" -f $p.DriverName, $p.PortName, $jobs, $(if ($p.Shared) { ' | Compartilhada' } else { '' })) -ForegroundColor DarkGray
    }
    return $list
}

function Select-PrinterOne {
    $list = @(Show-Printers)
    if ($list.Count -eq 0) { return $null }
    $r = Read-Host '  Número da impressora'
    if ($r -match '^\d+$' -and [int]$r -ge 1 -and [int]$r -le $list.Count) { return $list[[int]$r - 1] }
    return $null
}

function Test-TcpPort {
    param([string]$HostName, [int]$Port, [int]$TimeoutMs = 1500)
    try {
        $c = New-Object Net.Sockets.TcpClient
        $ar = $c.BeginConnect($HostName, $Port, $null, $null)
        $ok = $ar.AsyncWaitHandle.WaitOne($TimeoutMs) -and $c.Connected
        $c.Close()
        return $ok
    } catch { return $false }
}

function Set-DefaultPrinterByName {
    param([string]$Name)
    try { New-ItemProperty 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Windows' -Name LegacyDefaultPrinterMode -Value 1 -PropertyType DWord -Force | Out-Null } catch {}
    $p = Get-CimInstance Win32_Printer | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if ($p) { [void](Invoke-CimMethod -InputObject $p -MethodName SetDefaultPrinter); Write-Ok "'$Name' definida como padrão (o Windows não vai mais trocar sozinho)." }
}

function Send-PrinterTestPage {
    param([string]$Name)
    $p = Get-CimInstance Win32_Printer | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if ($p) { $r = Invoke-CimMethod -InputObject $p -MethodName PrintTestPage; if ($r.ReturnValue -eq 0) { Write-Ok 'Página de teste enviada.' } else { Write-Fail "Falhou (código $($r.ReturnValue))." } }
}

function Add-NetworkPrinter {
    $ip = (Read-Host '  IP ou nome da impressora na rede').Trim()
    if (-not $ip) { return }
    Write-Info 'Testando conexão com a impressora...'
    $ping = Test-Connection -ComputerName $ip -Count 2 -Quiet -ErrorAction SilentlyContinue
    $raw  = Test-TcpPort $ip 9100
    $ipp  = Test-TcpPort $ip 631
    Write-Host ("  Ping: {0}   RAW/9100: {1}   IPP/631: {2}" -f $(if ($ping) { 'OK' } else { 'não' }), $(if ($raw) { 'OK' } else { 'não' }), $(if ($ipp) { 'OK' } else { 'não' }))
    if (-not ($ping -or $raw -or $ipp)) {
        Write-Warn 'A impressora não respondeu. Confira o IP (imprima a página de configuração da impressora).'
        if (-not (Confirm-Action 'Continuar mesmo assim?' $false)) { return }
    }
    $name = (Read-Host "  Nome para a impressora [Impressora $ip]").Trim()
    if (-not $name) { $name = "Impressora $ip" }

    $drivers = @(Get-PrinterDriver -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name -Unique | Sort-Object)
    Write-Host ''
    Write-Host '  Escolha o driver:' -ForegroundColor Cyan
    Write-Host '  [U] Universal IPP da Microsoft (sem driver do fabricante - impressoras modernas)' -ForegroundColor Green
    Write-Host '  [I] Instalar driver do fabricante a partir de um arquivo .INF (pasta extraída)'
    for ($n = 0; $n -lt $drivers.Count; $n++) { Write-Host ("  [{0,2}] {1}" -f ($n + 1), $drivers[$n]) }
    $r = (Read-Host '  Opção').Trim().ToUpper()

    try {
        if ($r -eq 'U') {
            Add-Printer -Name $name -IppURL "http://${ip}:631/ipp/print" -ErrorAction Stop
        } else {
            $drv = $null
            if ($r -eq 'I') {
                $inf = (Read-Host '  Caminho do arquivo .inf ou da pasta do driver').Trim().Trim('"')
                if (Test-Path $inf -PathType Container) {
                    $infs = @(Get-ChildItem -LiteralPath $inf -Filter *.inf -Recurse -ErrorAction SilentlyContinue)
                    for ($n = 0; $n -lt $infs.Count; $n++) { Write-Host ("  [{0}] {1}" -f ($n + 1), $infs[$n].FullName.Substring($inf.Length)) }
                    $k = Read-Host '  Qual .inf'
                    if ($k -match '^\d+$' -and [int]$k -ge 1 -and [int]$k -le $infs.Count) { $inf = $infs[[int]$k - 1].FullName } else { return }
                }
                if (-not (Test-Path $inf)) { Write-Fail 'Arquivo não encontrado.'; return }
                [void](Invoke-Exe 'pnputil.exe' "/add-driver `"$inf`" /install")
                $models = @(Select-String -LiteralPath $inf -Pattern '^\s*"([^"]+)"\s*=' -ErrorAction SilentlyContinue | ForEach-Object { $_.Matches[0].Groups[1].Value } | Select-Object -Unique)
                for ($n = 0; $n -lt $models.Count; $n++) { Write-Host ("  [{0,2}] {1}" -f ($n + 1), $models[$n]) }
                $k = Read-Host '  Modelo (número) ou digite o nome exato do driver'
                $drv = if ($k -match '^\d+$' -and [int]$k -ge 1 -and [int]$k -le $models.Count) { $models[[int]$k - 1] } else { $k.Trim() }
                Add-PrinterDriver -Name $drv -InfPath $inf -ErrorAction SilentlyContinue
                if (-not (Get-PrinterDriver -Name $drv -ErrorAction SilentlyContinue)) { Add-PrinterDriver -Name $drv -ErrorAction Stop }
            } elseif ($r -match '^\d+$' -and [int]$r -ge 1 -and [int]$r -le $drivers.Count) {
                $drv = $drivers[[int]$r - 1]
            } else { return }
            $port = "IP_$ip"
            if (-not (Get-PrinterPort -Name $port -ErrorAction SilentlyContinue)) { Add-PrinterPort -Name $port -PrinterHostAddress $ip -ErrorAction Stop }
            Add-Printer -Name $name -DriverName $drv -PortName $port -ErrorAction Stop
        }
        Write-Ok "Impressora '$name' adicionada."
        if (Confirm-Action 'Definir como impressora padrão?' $false) { Set-DefaultPrinterByName $name }
        if (Confirm-Action 'Imprimir página de teste?' $false) { Send-PrinterTestPage $name }
    } catch { Write-Fail $_.Exception.Message }
}

function Remove-PrintersInteractive {
    $list = @(Show-Printers)
    if ($list.Count -gt 0) {
        $sel = @(ConvertFrom-Selection -Text (Read-Host '  Números das impressoras a REMOVER (ex: 2,4  | ENTER pula)') -Max $list.Count)
        foreach ($i in $sel) {
            try { Remove-Printer -Name $list[$i - 1].Name -ErrorAction Stop; Write-Ok "Removida: $($list[$i - 1].Name)" }
            catch { Write-Fail "$($list[$i - 1].Name): $($_.Exception.Message)" }
        }
    }
    if (Confirm-Action 'Remover portas TCP/IP e WSD que não estão em uso?') {
        $used = @(Get-Printer -ErrorAction SilentlyContinue | Select-Object -ExpandProperty PortName)
        Get-PrinterPort -ErrorAction SilentlyContinue |
            Where-Object { $used -notcontains $_.Name -and ($_.PrinterHostAddress -or $_.Name -like 'WSD-*' -or $_.Name -like 'IP_*') } |
            ForEach-Object {
                try { Remove-PrinterPort -Name $_.Name -ErrorAction Stop; Write-Ok "Porta removida: $($_.Name)" } catch {}
            }
    }
    try {
        $ghost = @(Get-PnpDevice -Class PrintQueue, Printer -ErrorAction Stop | Where-Object { $_.Status -eq 'Unknown' })
        if ($ghost.Count -gt 0) {
            Write-Warn "$($ghost.Count) dispositivo(s) de impressão fantasma (não conectados):"
            $ghost | ForEach-Object { Write-Host "     $($_.FriendlyName)" -ForegroundColor DarkGray }
            if (Confirm-Action 'Remover os dispositivos fantasma?') {
                foreach ($g in $ghost) { [void](Invoke-Exe 'pnputil.exe' "/remove-device `"$($g.InstanceId)`"") }
            }
        }
    } catch {}
}

function Remove-UnusedPrinterDrivers {
    $used = @(Get-Printer -ErrorAction SilentlyContinue | Select-Object -ExpandProperty DriverName)
    $unused = @(Get-PrinterDriver -ErrorAction SilentlyContinue |
                Where-Object { $used -notcontains $_.Name -and $_.Name -notmatch '^(Microsoft|Remote Desktop|Send to Microsoft OneNote|OneNote)' } | Sort-Object Name)
    if ($unused.Count -eq 0) { Write-Ok 'Nenhum driver de impressão sem uso.'; return }
    for ($n = 0; $n -lt $unused.Count; $n++) { Write-Host ("  [{0,2}] {1}  ({2})" -f ($n + 1), $unused[$n].Name, $unused[$n].PrinterEnvironment) }
    $r = Read-Host '  Remover quais? (números, T = todos, ENTER cancela)'
    if ([string]::IsNullOrWhiteSpace($r)) { return }
    $idx = if ($r.Trim().ToUpper() -eq 'T') { 1..$unused.Count } else { @(ConvertFrom-Selection -Text $r -Max $unused.Count) }
    $restarted = $false
    foreach ($i in $idx) {
        $d = $unused[$i - 1]
        $done = $false
        for ($try = 1; $try -le 2 -and -not $done; $try++) {
            try {
                Remove-PrinterDriver -Name $d.Name -PrinterEnvironment $d.PrinterEnvironment -RemoveFromDriverStore -ErrorAction Stop
                $done = $true
            } catch {
                try { Remove-PrinterDriver -Name $d.Name -PrinterEnvironment $d.PrinterEnvironment -ErrorAction Stop; $done = $true }
                catch {
                    if (-not $restarted) { Restart-Service Spooler -Force -ErrorAction SilentlyContinue; $restarted = $true; Start-Sleep -Seconds 2 }
                    elseif ($try -eq 2) { Write-Fail "$($d.Name): $($_.Exception.Message)" }
                }
            }
        }
        if ($done) { Write-Ok "Driver removido: $($d.Name)" }
    }
}

function Menu-Printers {
    while ($true) {
        $c = Show-Menu 'IMPRESSORAS' @(
            'Listar impressoras',
            'Adicionar impressora de rede por IP',
            'Remover impressoras (fantasmas, duplicadas, offline) e portas sem uso',
            'Remover drivers de impressão sem uso / travados',
            'Destravar fila de impressão (limpa e reinicia o spooler)',
            'Definir impressora padrão',
            'Imprimir página de teste',
            'Backup das impressoras (PrintBrm)',
            'Restaurar impressoras de um backup',
            '-',
            'Abrir Impressoras e scanners',
            'Abrir Gerenciamento de Impressão'
        )
        switch ($c) {
            '1'  { [void](Show-Printers); Wait-Key }
            '2'  { Add-NetworkPrinter; Wait-Key }
            '3'  { Remove-PrintersInteractive; Wait-Key }
            '4'  { Remove-UnusedPrinterDrivers; Wait-Key }
            '5'  { Repair-PrintSpooler; Wait-Key }
            '6'  { $p = Select-PrinterOne; if ($p) { Set-DefaultPrinterByName $p.Name }; Wait-Key }
            '7'  { $p = Select-PrinterOne; if ($p) { Send-PrinterTestPage $p.Name }; Wait-Key }
            '8'  {
                $base = Select-BackupDrive
                if ($base) { $root = New-BackupRoot $base; if ($root) { Backup-Printers -Dest (Join-Path $root 'Impressoras'); Start-Process explorer.exe $root } }
                Wait-Key
            }
            '9'  { Restore-Printers; Wait-Key }
            '11' { try { Start-Process 'ms-settings:printers' -ErrorAction Stop } catch { Start-Process 'control.exe' 'printers' } }
            '12' { if (Test-Path "$env:SystemRoot\System32\printmanagement.msc") { Start-Process 'printmanagement.msc' } else { Write-Warn 'Disponível só no Windows Pro/Enterprise.'; Start-Process 'control.exe' 'printers' } }
            '0'  { return }
        }
    }
}

# =====================================================================
#  HARDWARE: TESTES, WINDOWS 11, RELATÓRIO PARA O CLIENTE
# =====================================================================
$Script:HwTools = @(
    @{ Name = 'HWiNFO - sensores, temperaturas e informações completas';  Winget = 'REALiX.HWiNFO';                         Choco = 'hwinfo';          Url = 'https://www.hwinfo.com/download/'; Kit = $true }
    @{ Name = 'CPU-Z - processador, placa-mãe e memória';                 Winget = 'CPUID.CPU-Z';                           Choco = 'cpu-z';           Url = 'https://www.cpuid.com/softwares/cpu-z.html'; Kit = $true }
    @{ Name = 'GPU-Z - placa de vídeo';                                   Winget = 'TechPowerUp.GPU-Z';                     Choco = 'gpu-z';           Url = 'https://www.techpowerup.com/gpuz/'; Kit = $true }
    @{ Name = 'CrystalDiskInfo - saúde S.M.A.R.T. dos discos';            Winget = 'CrystalDewWorld.CrystalDiskInfo';       Choco = 'crystaldiskinfo'; Url = 'https://crystalmark.info/en/software/crystaldiskinfo/'; Kit = $true }
    @{ Name = 'CrystalDiskMark - velocidade dos discos';                  Winget = 'CrystalDewWorld.CrystalDiskMark';       Choco = 'crystaldiskmark'; Url = 'https://crystalmark.info/en/software/crystaldiskmark/'; Kit = $true }
    @{ Name = 'OCCT - estabilidade de CPU, GPU, RAM e fonte';             Winget = 'OCBase.OCCT.Personal';                  Choco = 'occt';            Url = 'https://www.ocbase.com/download'; Kit = $true }
    @{ Name = 'AIDA64 Extreme - diagnóstico e estresse (pago / trial)';   Winget = 'FinalWire.AIDA64.Extreme';              Choco = 'aida64-extreme';  Url = 'https://www.aida64.com/downloads' }
    @{ Name = 'FurMark 2 - estresse da placa de vídeo';                   Winget = 'Geeks3D.FurMark.2';                     Choco = 'furmark';         Url = 'https://geeks3d.com/furmark/downloads/' }
    @{ Name = 'HWMonitor - temperaturas e voltagens';                     Winget = 'CPUID.HWMonitor';                       Choco = 'hwmonitor';       Url = 'https://www.cpuid.com/softwares/hwmonitor.html' }
    @{ Name = 'Core Temp - temperatura do processador';                   Winget = 'ALCPU.CoreTemp';                        Choco = 'coretemp';        Url = 'https://www.alcpu.com/CoreTemp/' }
    @{ Name = 'Cinebench - benchmark e estresse do processador';          Url = 'https://www.maxon.net/pt/downloads/cinebench-2024-downloads' }
    @{ Name = 'Prime95 - estresse de CPU e memória';                      Choco = 'prime95';                                Url = 'https://www.mersenne.org/download/' }
    @{ Name = 'MemTest86 - teste de RAM por pendrive de boot';            Url = 'https://www.memtest86.com/download.htm' }
    @{ Name = 'Hard Disk Sentinel - monitoramento de discos';             Choco = 'hdsentinel';                             Url = 'https://www.hdsentinel.com/download.php' }
    @{ Name = 'BlueScreenView - analisar telas azuis';                    Winget = 'NirSoft.BlueScreenView';                Choco = 'bluescreenview';  Url = 'https://www.nirsoft.net/utils/blue_screen_view.html' }
    @{ Name = 'DDU - remover driver de vídeo por completo';               Winget = 'Wagnardsoft.DisplayDriverUninstaller';  Choco = 'ddu';             Url = 'https://www.wagnardsoft.com/' }
    @{ Name = 'BatteryInfoView - saúde da bateria';                       Choco = 'batteryinfoview';                        Url = 'https://www.nirsoft.net/utils/battery_information_view.html' }
)

function Install-HwTool {
    param($Tool)
    Write-Step $Tool.Name
    $ok = $false
    if ($Tool.Winget -or $Tool.Choco) { $ok = Install-Pkg -WingetId $Tool.Winget -ChocoId $Tool.Choco }
    if ($ok) { Write-Ok 'Instalado. Procure pelo nome no menu Iniciar.' }
    elseif ($Tool.Url) { Write-Warn 'Abrindo o site oficial para download.'; Start-Process $Tool.Url }
    return $ok
}

function Menu-HwTools {
    Show-Header
    Write-Host ''
    Write-Host '  FERRAMENTAS DE TESTE E DIAGNÓSTICO DE HARDWARE' -ForegroundColor Cyan
    Write-Line
    for ($n = 0; $n -lt $Script:HwTools.Count; $n++) {
        $t = $Script:HwTools[$n]
        $mark = if ($t.Kit) { ' *' } else { '' }
        $how = if ($t.Winget -or $t.Choco) { '' } else { '  (abre o site)' }
        Write-Host ("  [{0,2}] {1}{2}{3}" -f ($n + 1), $t.Name, $mark, $how)
    }
    Write-Line
    Write-Host '  [K] KIT DO TÉCNICO: instala os marcados com *' -ForegroundColor Green
    Write-Host '  Exemplos: 1,3,8  ou  1-6  (ENTER volta)' -ForegroundColor DarkGray
    $r = (Read-Host '  Opção').Trim()
    if (-not $r) { return }
    $tools = if ($r.ToUpper() -eq 'K') { @($Script:HwTools | Where-Object { $_.Kit }) }
             else { @(ConvertFrom-Selection -Text $r -Max $Script:HwTools.Count | ForEach-Object { $Script:HwTools[$_ - 1] }) }
    $Script:Results = New-Object System.Collections.Generic.List[object]
    foreach ($t in $tools) {
        $ok = Install-HwTool $t
        $Script:Results.Add([pscustomobject]@{ Programa = $t.Name; Resultado = $(if ($ok) { 'OK' } elseif ($t.Url) { 'SITE' } else { 'FALHOU' }) })
    }
    Show-Results
    Wait-Key
}

function Test-Win11Cpu {
    param([string]$Name)
    if ($Name -match 'Core\(TM\) Ultra|Core Ultra') { return @{ Ok = $true; Info = 'Intel Core Ultra' } }
    if ($Name -match 'Intel.*Core.*i[3579]-(\d{3,5})') {
        $m = $Matches[1]
        $gen = if ($m.Length -eq 3) { 1 } elseif ($m.Length -eq 5 -or $m.StartsWith('1')) { [int]$m.Substring(0, 2) } else { [int]$m.Substring(0, 1) }
        return @{ Ok = ($gen -ge 8); Info = "Intel Core de ${gen}ª geração (mínimo: 8ª)" }
    }
    if ($Name -match 'Intel.*Core\(TM\)\s+[3579]\s+\d{3}') { return @{ Ok = $true; Info = 'Intel Core série 1/2' } }
    if ($Name -match 'Ryzen AI') { return @{ Ok = $true; Info = 'AMD Ryzen AI' } }
    if ($Name -match 'Ryzen\s+\d\s+(PRO\s+)?(\d)\d{3}') {
        $s = [int]$Matches[2]
        $info = "AMD Ryzen série ${s}000 (mínimo: 2000)"
        if ($s -eq 2) { $info += ' - alguns modelos 2000 G/U não estão na lista' }
        return @{ Ok = ($s -ge 2); Info = $info }
    }
    if ($Name -match 'Snapdragon|Qualcomm|Microsoft SQ') { return @{ Ok = $true; Info = 'Qualcomm Snapdragon' } }
    return @{ Ok = $null; Info = 'Verifique o modelo na lista oficial de processadores da Microsoft' }
}

function Get-Win11Readiness {
    $res = New-Object System.Collections.Generic.List[object]
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $c = Test-Win11Cpu $cpu.Name
    $res.Add([pscustomobject]@{ Item = 'Processador'; Valor = "$($cpu.Name.Trim()) - $($c.Info)"; Ok = $c.Ok })
    $res.Add([pscustomobject]@{ Item = 'Núcleos / clock'; Valor = "$($cpu.NumberOfCores) núcleos, $([math]::Round($cpu.MaxClockSpeed / 1000, 2)) GHz"; Ok = ($cpu.NumberOfCores -ge 2 -and $cpu.MaxClockSpeed -ge 1000) })
    $res.Add([pscustomobject]@{ Item = '64 bits'; Valor = $Script:Sys.Arch; Ok = ($Script:Sys.Arch -ne 'x86') })
    $ram = [math]::Round(((Get-CimInstance Win32_PhysicalMemory | Measure-Object -Property Capacity -Sum).Sum) / 1GB, 1)
    $res.Add([pscustomobject]@{ Item = 'Memória RAM (mín. 4 GB)'; Valor = "$ram GB"; Ok = ($ram -ge 4) })
    try {
        $num = (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction Stop).DiskNumber
        $dsz = [math]::Round((Get-Disk -Number $num -ErrorAction Stop).Size / 1GB)
        $res.Add([pscustomobject]@{ Item = 'Disco do sistema (mín. 64 GB)'; Valor = "$dsz GB"; Ok = ($dsz -ge 64) })
    } catch {}
    $fw = (Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control' -Name PEFirmwareType -ErrorAction SilentlyContinue).PEFirmwareType
    $res.Add([pscustomobject]@{ Item = 'Firmware UEFI'; Valor = $(if ($fw -eq 2) { 'UEFI' } elseif ($fw -eq 1) { 'BIOS legado (converta o disco para GPT com mbr2gpt)' } else { 'Desconhecido' }); Ok = $(if ($fw) { $fw -eq 2 } else { $null }) })
    try {
        $sb = Confirm-SecureBootUEFI -ErrorAction Stop
        $res.Add([pscustomobject]@{ Item = 'Secure Boot'; Valor = $(if ($sb) { 'Suportado e ativo' } else { 'Suportado, mas DESLIGADO (ative na BIOS)' }); Ok = $true })
    } catch { $res.Add([pscustomobject]@{ Item = 'Secure Boot'; Valor = 'Não suportado / modo BIOS legado'; Ok = $false }) }
    $tpmOk = $false; $tpmTxt = 'Não encontrado (verifique se fTPM/PTT está desativado na BIOS)'
    try {
        $t = Get-CimInstance -Namespace 'root\cimv2\security\microsofttpm' -ClassName Win32_Tpm -ErrorAction Stop | Select-Object -First 1
        if ($t) {
            $ver = ($t.SpecVersion -split ',')[0].Trim()
            $tpmTxt = "TPM $ver (ativo: $($t.IsEnabled_InitialValue))"
            $tpmOk = ([double]$ver -ge 2.0)
        }
    } catch {}
    $res.Add([pscustomobject]@{ Item = 'TPM 2.0'; Valor = $tpmTxt; Ok = $tpmOk })
    return $res.ToArray()
}

function Show-Win11Readiness {
    Write-Step 'Requisitos do Windows 11'
    $r = @(Get-Win11Readiness)
    foreach ($x in $r) {
        if ($x.Ok -eq $true) { Write-Host ("  [ OK ] {0,-30} {1}" -f $x.Item, $x.Valor) -ForegroundColor Green }
        elseif ($x.Ok -eq $false) { Write-Host ("  [FALHA] {0,-29} {1}" -f $x.Item, $x.Valor) -ForegroundColor Red }
        else { Write-Host ("  [ ?? ] {0,-30} {1}" -f $x.Item, $x.Valor) -ForegroundColor Yellow }
    }
    Write-Line
    $bad = @($r | Where-Object { $_.Ok -eq $false })
    $unk = @($r | Where-Object { $null -eq $_.Ok })
    if ($bad.Count -eq 0 -and $unk.Count -eq 0) { Write-Ok 'Este PC atende aos requisitos do Windows 11.' }
    elseif ($bad.Count -eq 0) { Write-Warn 'Provavelmente compatível; confirme os itens marcados com ??.' }
    else { Write-Fail 'Este PC NÃO atende a todos os requisitos oficiais do Windows 11.' }
    if ($Script:Sys.OS -match 'Windows 10') { Write-Info 'O Windows 10 não recebe mais atualizações gratuitas de segurança desde 14/10/2025.' }
}

function Show-Temperatures {
    Write-Step 'Temperaturas disponíveis pelo Windows'
    $any = $false
    try {
        foreach ($z in @(Get-CimInstance -Namespace 'root/wmi' -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop)) {
            $c = [math]::Round(($z.CurrentTemperature / 10) - 273.15, 1)
            if ($c -gt 0 -and $c -lt 130) { $any = $true; Write-Host ("  Zona térmica (placa/CPU) {0}: {1} °C" -f ($z.InstanceName -replace '.*\\', ''), $c) }
        }
    } catch {}
    try {
        foreach ($pd in Get-PhysicalDisk -ErrorAction Stop) {
            $rel = $null
            try { $rel = $pd | Get-StorageReliabilityCounter -ErrorAction Stop } catch {}
            if ($rel -and $rel.Temperature) { $any = $true; Write-Host ("  Disco {0}: {1} °C (máxima registrada: {2} °C)" -f $pd.FriendlyName, $rel.Temperature, $rel.TemperatureMax) }
        }
    } catch {}
    $smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
    if ($smi) {
        $o = & $smi.Source --query-gpu=name,temperature.gpu --format=csv,noheader 2>$null
        if ($o) { $any = $true; foreach ($l in @($o)) { Write-Host "  GPU NVIDIA: $l °C" } }
    }
    if (-not $any) { Write-Warn 'Este PC não informa temperaturas pelo Windows.' }
    Write-Info 'Para leituras precisas de CPU, GPU e placa-mãe use o HWiNFO (modo "Sensors-only").'
    if (Confirm-Action 'Abrir o HWiNFO agora (instala se necessário)?' $false) {
        $exe = @("$env:ProgramFiles\HWiNFO64\HWiNFO64.exe", "${env:ProgramFiles(x86)}\HWiNFO32\HWiNFO32.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $exe -and (Install-HwTool $Script:HwTools[0])) {
            $exe = @("$env:ProgramFiles\HWiNFO64\HWiNFO64.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
        }
        if ($exe) { Start-Process $exe }
    }
}

function Get-BatteryHealth {
    $out = @()
    try {
        $static = @(Get-CimInstance -Namespace 'root/wmi' -ClassName BatteryStaticData -ErrorAction Stop)
        $full   = @(Get-CimInstance -Namespace 'root/wmi' -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue)
        $cyc    = @(Get-CimInstance -Namespace 'root/wmi' -ClassName BatteryCycleCount -ErrorAction SilentlyContinue)
        for ($n = 0; $n -lt $static.Count; $n++) {
            $d = [int64]$static[$n].DesignedCapacity
            $f = if ($n -lt $full.Count) { [int64]$full[$n].FullChargedCapacity } else { 0 }
            $h = if ($d -gt 0) { [math]::Round($f / $d * 100, 0) } else { $null }
            $out += [pscustomobject]@{
                Bateria         = "$($static[$n].DeviceName)".Trim()
                Fabricante      = "$($static[$n].ManufactureName)".Trim()
                'Projetada mWh' = $d
                'Atual mWh'     = $f
                'Saúde %'       = $h
                Ciclos          = $(if ($n -lt $cyc.Count -and $cyc[$n].CycleCount) { $cyc[$n].CycleCount } else { '-' })
            }
        }
    } catch {}
    return $out
}

function Show-BatteryHealth {
    Write-Step 'Saúde da bateria'
    $b = @(Get-BatteryHealth)
    if ($b.Count -eq 0) { Write-Info 'Nenhuma bateria encontrada (desktop?).'; return }
    foreach ($x in $b) {
        $h = $x.'Saúde %'
        $verdict = if ($null -eq $h) { 'indeterminada' } elseif ($h -ge 80) { 'BOA' } elseif ($h -ge 60) { 'DESGASTADA' } else { 'SUBSTITUIR' }
        $col = if ($null -eq $h) { 'Gray' } elseif ($h -ge 80) { 'Green' } elseif ($h -ge 60) { 'Yellow' } else { 'Red' }
        Write-Host ("  {0} ({1})  capacidade {2}/{3} mWh  ciclos: {4}" -f $x.Bateria, $x.Fabricante, $x.'Atual mWh', $x.'Projetada mWh', $x.Ciclos)
        Write-Host ("  Saúde: {0}% - {1}" -f $h, $verdict) -ForegroundColor $col
    }
    if (Confirm-Action 'Gerar também o relatório detalhado do Windows (powercfg)?' $false) {
        $f = Join-Path $Script:Desktop 'RelatorioBateria.html'
        [void](Invoke-Exe 'powercfg.exe' "/batteryreport /output `"$f`"")
        if (Test-Path $f) { Start-Process $f }
    }
}

function Get-EventHealthChecks {
    param([int]$Days = 30)
    $checks = @(
        @{ N = 'Desligamentos inesperados';  Ids = @(41, 6008);                 P = 'Kernel-Power|EventLog' }
        @{ N = 'Telas azuis (BSOD)';         Ids = @(1001);                     P = 'BugCheck|WER-SystemErrorReporting' }
        @{ N = 'Erros de disco';             Ids = @(7, 11, 51, 153, 157, 129); P = 'disk|stor|iaStor|nvme' }
        @{ N = 'Sistema de arquivos (NTFS)'; Ids = @(55, 98);                   P = 'Ntfs' }
        @{ N = 'Erros de hardware (WHEA)';   Ids = @(17, 18, 19, 47);           P = 'WHEA' }
        @{ N = 'Driver de vídeo travando';   Ids = @(4101);                     P = 'Display' }
        @{ N = 'Falhas do Windows Update';   Ids = @(20);                       P = 'WindowsUpdateClient' }
    )
    foreach ($c in $checks) {
        $n = @(Get-ProblemEvents -Days $Days -Ids $c.Ids | Where-Object { $_.ProviderName -match $c.P }).Count
        [pscustomobject]@{ 'Verificação' = $c.N; 'Ocorrências' = $n }
    }
}

function ConvertTo-HtmlSafe { param($Text) return [Net.WebUtility]::HtmlEncode([string]$Text) }

function New-HtmlKV {
    # Recebe [ordered]@{ Rótulo = valor }  ou  Rótulo = @(valor, 'ok'|'warn'|'bad')
    param($Data)
    $s = '<table class="kv">'
    foreach ($k in $Data.Keys) {
        $v = $Data[$k]; $cls = ''
        if ($v -is [array] -and $v.Count -eq 2 -and @('ok', 'warn', 'bad') -contains $v[1]) { $cls = " class=`"$($v[1])`""; $v = $v[0] }
        $s += "<tr><th>$(ConvertTo-HtmlSafe $k)</th><td$cls>$(ConvertTo-HtmlSafe $v)</td></tr>"
    }
    return $s + '</table>'
}

function New-HtmlGrid {
    param($Objects)
    $o = @($Objects)
    if ($o.Count -eq 0) { return '<p class="muted">Nada a exibir.</p>' }
    return (($o | ConvertTo-Html -Fragment) -join "`n")
}

function New-ClientReport {
    Get-SystemInfo
    Show-Header
    Write-Step 'RELATÓRIO DE DIAGNÓSTICO PARA O CLIENTE'
    $cliente = (Read-Host '  Nome do cliente (opcional)').Trim()
    $ordem   = (Read-Host '  Nº da ordem de serviço (opcional)').Trim()
    $tecnico = (Read-Host '  Técnico responsável (opcional)').Trim()
    $obs     = (Read-Host '  Serviços realizados / observações (opcional)').Trim()
    Write-Info 'Coletando informações (cerca de 1 minuto)...'

    $i    = $Script:Sys
    $bios = Get-CimInstance Win32_BIOS
    $bb   = Get-CimInstance Win32_BaseBoard
    $osi  = Get-CimInstance Win32_OperatingSystem
    $act  = Get-ActivationInfo
    $reco = New-Object System.Collections.Generic.List[string]

    # ---- Memória ----
    $mods  = @(Get-CimInstance Win32_PhysicalMemory)
    $slots = (Get-CimInstance Win32_PhysicalMemoryArray | Measure-Object -Property MemoryDevices -Sum).Sum
    $memRows = $mods | ForEach-Object { [pscustomobject]@{ Slot = $_.DeviceLocator; 'Capacidade (GB)' = [math]::Round($_.Capacity / 1GB, 1); 'Velocidade (MHz)' = $_.Speed; Fabricante = "$($_.Manufacturer)".Trim(); Modelo = "$($_.PartNumber)".Trim() } }
    if ($i.RAMGB -lt 7.5) { $reco.Add("Memória RAM de $($i.RAMGB) GB é baixa para uso atual: recomenda-se 8 GB ou mais.") }

    # ---- Discos ----
    $sysDiskNum = $null
    try { $sysDiskNum = (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction Stop).DiskNumber } catch {}
    $diskRows = @()
    try {
        foreach ($pd in Get-PhysicalDisk -ErrorAction Stop) {
            $rel = $null
            try { $rel = $pd | Get-StorageReliabilityCounter -ErrorAction Stop } catch {}
            $health = switch ([string]$pd.HealthStatus) { 'Healthy' { 'Saudável' } 'Warning' { 'ATENÇÃO' } 'Unhealthy' { 'COM DEFEITO' } default { [string]$pd.HealthStatus } }
            $diskRows += [pscustomobject]@{
                Disco          = $pd.FriendlyName
                Tipo           = "$($pd.MediaType) $($pd.BusType)"
                'Tamanho (GB)' = [math]::Round($pd.Size / 1GB)
                'Saúde'          = $health
                Temperatura    = $(if ($rel -and $rel.Temperature) { "$($rel.Temperature) °C" } else { '-' })
                Desgaste       = $(if ($rel -and $null -ne $rel.Wear) { "$($rel.Wear) %" } else { '-' })
                'Horas ligado' = $(if ($rel -and $rel.PowerOnHours) { $rel.PowerOnHours } else { '-' })
            }
            if ([string]$pd.HealthStatus -ne 'Healthy') { $reco.Add("Disco '$($pd.FriendlyName)' com saúde '$health': fazer backup e substituir.") }
            if ($rel -and $rel.Wear -ge 80) { $reco.Add("SSD '$($pd.FriendlyName)' com $($rel.Wear)% de desgaste: planejar substituição.") }
            if ([string]$pd.DeviceId -eq [string]$sysDiskNum -and [string]$pd.MediaType -eq 'HDD') { $reco.Add('O Windows está em um HD mecânico: a troca por SSD deixa o computador muito mais rápido.') }
        }
    } catch {}
    try {
        if (@(Get-CimInstance -Namespace 'root\wmi' -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction Stop | Where-Object { $_.PredictFailure }).Count -gt 0) {
            $reco.Add('O S.M.A.R.T. prevê FALHA DE DISCO: backup imediato e substituição.')
        }
    } catch {}
    $volRows = @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.Size -gt 0 } | Sort-Object DriveLetter | ForEach-Object {
        $pct = [math]::Round($_.SizeRemaining / $_.Size * 100)
        if ($pct -lt 15 -and [string]$_.DriveLetter -eq $env:SystemDrive.TrimEnd(':')) { $reco.Add("Pouco espaço livre no disco do sistema ($pct%): liberar espaço ou ampliar armazenamento.") }
        [pscustomobject]@{ Unidade = "$($_.DriveLetter):"; Nome = $_.FileSystemLabel; 'Total (GB)' = [math]::Round($_.Size / 1GB, 1); 'Livre (GB)' = [math]::Round($_.SizeRemaining / 1GB, 1); 'Livre %' = $pct }
    })

    # ---- Vídeo, rede, bateria ----
    $gpuRows = Get-CimInstance Win32_VideoController | ForEach-Object { [pscustomobject]@{ Placa = $_.Name; 'Versão do driver' = $_.DriverVersion; 'Data do driver' = $(if ($_.DriverDate) { $_.DriverDate.ToString('dd/MM/yyyy') } else { '' }); 'Resolução' = "$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution)" } }
    $netRows = @()
    try {
        $netRows = Get-NetAdapter -ErrorAction Stop | Where-Object { $_.HardwareInterface } | ForEach-Object {
            [pscustomobject]@{ Adaptador = $_.Name; 'Descrição' = $_.InterfaceDescription; MAC = $_.MacAddress; Status = [string]$_.Status; Velocidade = $_.LinkSpeed
                               IP = ((Get-NetIPAddress -InterfaceIndex $_.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty IPAddress) -join ', ') }
        }
    } catch {}
    $bat = @(Get-BatteryHealth)
    foreach ($b in $bat) { if ($b.'Saúde %' -and $b.'Saúde %' -lt 60) { $reco.Add("Bateria com $($b.'Saúde %')% da capacidade original: recomenda-se substituição.") } }

    # ---- Segurança ----
    $sec = [ordered]@{}
    $sec['Windows'] = if ($act.Ativado) { @('Ativado', 'ok') } else { @($act.Status, 'bad') }
    if (-not $act.Ativado) { $reco.Add('Windows não está ativado.') }
    try {
        $av = (Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop | Select-Object -ExpandProperty displayName) -join ', '
        $sec['Antivírus'] = $av
    } catch {}
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $sec['Proteção em tempo real (Defender)'] = if ($mp.RealTimeProtectionEnabled) { @('Ligada', 'ok') } else { @('Desligada / outro antivírus', 'warn') }
        $sec['Assinaturas do Defender'] = $mp.AntivirusSignatureLastUpdated.ToString('dd/MM/yyyy HH:mm')
    } catch {}
    try {
        $fwOff = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { -not $_.Enabled })
        $sec['Firewall'] = if ($fwOff.Count -eq 0) { @('Ativo em todos os perfis', 'ok') } else { @("Desativado em: $(($fwOff | Select-Object -ExpandProperty Name) -join ', ')", 'bad') }
        if ($fwOff.Count -gt 0) { $reco.Add('Firewall do Windows desativado em algum perfil.') }
    } catch {}
    try { $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop; $sec['BitLocker (disco do sistema)'] = [string]$bl.ProtectionStatus } catch {}
    $pend = Test-PendingReboot
    if ($pend) { $sec['Reinicialização pendente'] = @('Sim', 'warn') }

    # ---- Windows 11 e eventos ----
    $w11 = @(Get-Win11Readiness)
    $w11Rows = $w11 | ForEach-Object { [pscustomobject]@{ Requisito = $_.Item; 'Situação' = $_.Valor; Resultado = $(if ($_.Ok -eq $true) { 'OK' } elseif ($_.Ok -eq $false) { 'NÃO ATENDE' } else { 'Verificar' }) } }
    $w11Fail = @($w11 | Where-Object { $_.Ok -eq $false }).Count
    if ($i.OS -match 'Windows 10') {
        if ($w11Fail -eq 0) { $reco.Add('Windows 10 está sem suporte de segurança: o hardware é compatível, recomenda-se atualizar para o Windows 11.') }
        else { $reco.Add('Windows 10 está sem suporte de segurança e o hardware NÃO atende ao Windows 11: avaliar upgrade de hardware ou troca do equipamento.') }
    }
    Write-Info 'Analisando eventos dos últimos 30 dias...'
    $evRows = @(Get-EventHealthChecks -Days 30)
    foreach ($e in $evRows) {
        if ($e.Ocorrências -gt 0) {
            switch -Wildcard ($e.Verificação) {
                'Telas azuis*'       { $reco.Add("$($e.Ocorrências) tela(s) azul(is) no último mês: investigar drivers, memória e disco.") }
                'Desligamentos*'     { if ($e.Ocorrências -ge 3) { $reco.Add("$($e.Ocorrências) desligamentos inesperados: verificar fonte, energia/nobreak e temperatura.") } }
                'Erros de disco*'    { $reco.Add('Erros de leitura/gravação no disco registrados: verificar cabos e saúde do disco.') }
                'Erros de hardware*' { $reco.Add('Erros de hardware (WHEA) registrados: verificar BIOS, memória e temperaturas.') }
            }
        }
    }
    $badDev = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 -and $_.ConfigManagerErrorCode -ne 45 -and $_.ConfigManagerErrorCode -ne 22 } |
                ForEach-Object { [pscustomobject]@{ Dispositivo = $(if ($_.Name) { $_.Name } else { $_.DeviceID }); 'Código' = $_.ConfigManagerErrorCode } })
    if ($badDev.Count -gt 0) { $reco.Add("$($badDev.Count) dispositivo(s) sem driver ou com erro no Gerenciador de Dispositivos.") }
    $up = (Get-Date) - $i.LastBoot

    # ---- Montagem do HTML ----
    $ident = [ordered]@{
        'Nome do computador' = $env:COMPUTERNAME
        'Fabricante / Modelo' = "$($i.Manufacturer) $($i.Model)"
        'Nº de série' = $bios.SerialNumber
        'Placa-mãe' = "$($bb.Manufacturer) $($bb.Product)"
        'BIOS' = "$($bios.SMBIOSBIOSVersion) $(if ($bios.ReleaseDate) { '(' + $bios.ReleaseDate.ToString('dd/MM/yyyy') + ')' })"
        'Processador' = $i.CPU
        'Memória RAM' = "$($i.RAMGB) GB ($($mods.Count) de $slots slots ocupados)"
    }
    $sys = [ordered]@{
        'Sistema operacional' = "$($i.OS) $($i.DisplayVer)"
        'Build / Arquitetura' = "$($i.Build).$($i.UBR) / $($i.Arch)"
        'Instalado em' = $osi.InstallDate.ToString('dd/MM/yyyy')
        'Ligado há' = ('{0} dia(s) {1}h{2:00}' -f $up.Days, $up.Hours, $up.Minutes)
        'Ativação' = $(if ($act.Ativado) { @("Ativado ($($act.Canal))", 'ok') } else { @($act.Status, 'bad') })
        'Office' = Get-OfficeInfo
        'Domínio / Grupo' = $i.Domain
    }
    $batHtml = if ($bat.Count -gt 0) { '<h2>Bateria</h2>' + (New-HtmlGrid $bat) } else { '' }
    $recoHtml = if ($reco.Count -gt 0) { '<ul class="reco">' + (($reco | Select-Object -Unique | ForEach-Object { "<li>$(ConvertTo-HtmlSafe $_)</li>" }) -join '') + '</ul>' } else { '<p class="ok">Nenhum problema relevante encontrado. Equipamento em bom estado.</p>' }
    $obsHtml = if ($obs) { "<h2>Serviços realizados / observações</h2><p>$(ConvertTo-HtmlSafe $obs)</p>" } else { '' }
    $devHtml = if ($badDev.Count -gt 0) { '<h2>Dispositivos com problema</h2>' + (New-HtmlGrid $badDev) } else { '' }
    $hdr = @()
    if ($cliente) { $hdr += "<b>Cliente:</b> $(ConvertTo-HtmlSafe $cliente)" }
    if ($ordem)   { $hdr += "<b>OS nº:</b> $(ConvertTo-HtmlSafe $ordem)" }
    if ($tecnico) { $hdr += "<b>Técnico:</b> $(ConvertTo-HtmlSafe $tecnico)" }
    $hdr += "<b>Data:</b> $(Get-Date -Format 'dd/MM/yyyy HH:mm')"

    $css = @'
body{font-family:'Segoe UI',Arial,sans-serif;color:#1f2933;margin:0;background:#eef1f5}
.page{max-width:1000px;margin:24px auto;background:#fff;padding:32px 40px;box-shadow:0 1px 4px rgba(0,0,0,.1)}
h1{margin:0 0 4px;font-size:24px;color:#1f4e79}
h2{font-size:15px;color:#1f4e79;border-bottom:2px solid #1f4e79;padding-bottom:4px;margin:28px 0 8px;text-transform:uppercase;letter-spacing:.5px}
.meta{font-size:13px;color:#3e4c59;line-height:1.7}
table{border-collapse:collapse;width:100%;font-size:13px}
th,td{border:1px solid #d9e2ec;padding:6px 8px;text-align:left;vertical-align:top}
table.kv th{width:32%;background:#f0f4f8;font-weight:600}
table:not(.kv) th{background:#1f4e79;color:#fff}
.ok{color:#127a3a;font-weight:600}.warn{color:#b7791f;font-weight:600}.bad{color:#c53030;font-weight:700}
.reco{background:#fff8e6;border-left:4px solid #e0a100;padding:12px 12px 12px 32px;margin:0}.reco li{margin:4px 0}
.muted{color:#7b8794}
.sign{display:flex;gap:60px;margin-top:70px}.sign div{flex:1;border-top:1px solid #333;text-align:center;padding-top:6px;font-size:12px}
.foot{margin-top:30px;font-size:11px;color:#9aa5b1;text-align:center}
@media print{body{background:#fff}.page{box-shadow:none;margin:0;padding:0 10px}h2{break-after:avoid}table,.reco{break-inside:avoid}}
'@
    $html = @"
<!DOCTYPE html>
<html lang="pt-BR"><head><meta charset="utf-8"><title>Relatório técnico - $env:COMPUTERNAME</title><style>$css</style></head>
<body><div class="page">
<h1>Relatório Técnico do Computador</h1>
<div class="meta">$($hdr -join ' &nbsp;|&nbsp; ')</div>
<h2>Recomendações</h2>
$recoHtml
$obsHtml
<h2>Identificação do equipamento</h2>
$(New-HtmlKV $ident)
<h2>Sistema</h2>
$(New-HtmlKV $sys)
<h2>Memória</h2>
$(New-HtmlGrid $memRows)
<h2>Armazenamento</h2>
$(New-HtmlGrid $diskRows)
<br>
$(New-HtmlGrid $volRows)
<h2>Vídeo</h2>
$(New-HtmlGrid $gpuRows)
$batHtml
<h2>Segurança</h2>
$(New-HtmlKV $sec)
<h2>Compatibilidade com o Windows 11</h2>
$(New-HtmlGrid $w11Rows)
<h2>Eventos dos últimos 30 dias</h2>
$(New-HtmlGrid $evRows)
$devHtml
<h2>Rede</h2>
$(New-HtmlGrid $netRows)
<div class="sign"><div>Técnico responsável</div><div>Cliente</div></div>
<div class="foot">Gerado por Canivete Suíço Odistinto v$Script:Version</div>
</div></body></html>
"@
    $safeOrdem = ($ordem -replace '[^\w-]', '')
    $file = Join-Path $Script:Desktop ("Relatorio_{0}{1}_{2:yyyyMMdd_HHmm}.html" -f $env:COMPUTERNAME, $(if ($safeOrdem) { "_OS$safeOrdem" } else { '' }), (Get-Date))
    [IO.File]::WriteAllText($file, $html, (New-Object Text.UTF8Encoding($true)))
    Write-Ok "Relatório salvo em: $file"
    Write-Info 'Para gerar PDF: no navegador, Ctrl+P > Salvar como PDF.'
    Start-Process $file
}

function Menu-Hardware {
    while ($true) {
        $c = Show-Menu 'HARDWARE - TESTES, RELATÓRIOS E WINDOWS 11' @(
            'RELATÓRIO COMPLETO PARA O CLIENTE (HTML / PDF para a ordem de serviço)',
            'Resumo do hardware e sistema',
            'Verificar requisitos do Windows 11',
            'Temperaturas e sensores',
            'Saúde dos discos (SMART, desgaste, espaço)',
            'Saúde da bateria',
            'Teste de memória RAM do Windows (reinicia)',
            '-',
            'Instalar ferramentas de teste (AIDA64, OCCT, HWiNFO, CPU-Z, FurMark, CrystalDisk...)',
            '-',
            'Exportar lista de programas instalados (CSV na Área de Trabalho)',
            'Abrir Informações do Sistema (msinfo32)',
            'Abrir Gerenciador de Dispositivos'
        )
        switch ($c) {
            '1'  { New-ClientReport; Wait-Key }
            '2'  { Show-SystemSummary; Wait-Key }
            '3'  { Show-Win11Readiness; Wait-Key }
            '4'  { Show-Temperatures; Wait-Key }
            '5'  { Show-DiskHealth; Wait-Key }
            '6'  { Show-BatteryHealth; Wait-Key }
            '7'  { Start-Process 'mdsched.exe' }
            '9'  { Menu-HwTools }
            '11' { Export-InstalledPrograms; Wait-Key }
            '12' { Start-Process 'msinfo32.exe' }
            '13' { Start-Process 'devmgmt.msc' }
            '0'  { return }
        }
    }
}

# =====================================================================
#  PREPARAÇÃO DO AMBIENTE (energia, console, relógio, verificações)
#  Tudo que é alterado aqui é salvo e restaurado ao sair do script.
# =====================================================================
$Script:EnvStateFile = Join-Path $Script:RootDir 'estado_original.json'
$Script:AUKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
$Script:PowerItems = @(
    @{ Nome = 'Suspender';                Sub = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; Set = '29f6c1db-86da-48c5-9fdb-f2b67b1f44da' }
    @{ Nome = 'Hibernar';                 Sub = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; Set = '9d7815a6-7ee4-497e-8888-515a05f02364' }
    @{ Nome = 'Suspensão sem supervisão'; Sub = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; Set = '7bc4a2f9-d8fc-4469-b07b-33eb785aaca0' }
    @{ Nome = 'Desligar o disco';         Sub = '0012ee47-9041-4b5d-9b77-535fba8b1442'; Set = '6738e2c4-e8a5-4a42-b16a-e040e769756e' }
    @{ Nome = 'Fechar a tampa';           Sub = '4f971e89-eebd-4455-a8de-9e59040e7347'; Set = '5ca83367-6e45-459f-a27b-476b1d01c936'; Lid = $true }
    @{ Nome = 'Desligar a tela';          Sub = '7516b95f-f776-4464-8c53-06167f40cc99'; Set = '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e'; Video = $true }
)

function Initialize-Native {
    if ($null -ne $Script:NativeOk) { return $Script:NativeOk }
    try {
        Add-Type -Namespace CanivetePC -Name Native -ErrorAction Stop -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int nStdHandle);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
'@
        $Script:NativeOk = $true
    } catch { $Script:NativeOk = $false }
    return $Script:NativeOk
}

function Set-KeepAwake {
    # Impede suspensão enquanto o script estiver aberto (efeito some sozinho ao fechar)
    param([bool]$On)
    if (-not (Initialize-Native)) { return $false }
    try {
        if ($On) {
            $f = 0x80000000L -bor 1                                   # ES_CONTINUOUS | ES_SYSTEM_REQUIRED
            if ($Script:Config.ManterTelaLigada) { $f = $f -bor 2 }   # ES_DISPLAY_REQUIRED
        } else { $f = 0x80000000L }                                   # ES_CONTINUOUS (libera)
        [void][CanivetePC.Native]::SetThreadExecutionState([uint32]$f)
        return $true
    } catch { return $false }
}

function Disable-QuickEdit {
    # Sem isso, um clique na janela "congela" o script até apertar uma tecla
    if (-not (Initialize-Native)) { return $false }
    try {
        $h = [CanivetePC.Native]::GetStdHandle(-10)
        $mode = [uint32]0
        if (-not [CanivetePC.Native]::GetConsoleMode($h, [ref]$mode)) { return $false }
        $new = [uint32]((($mode -bor 0x40) -bxor 0x40) -bor 0x80)
        return [CanivetePC.Native]::SetConsoleMode($h, $new)
    } catch { return $false }
}

function Get-ActiveSchemeGuid {
    $o = (& powercfg.exe /getactivescheme) -join ' '
    if ($o -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { return $Matches[1] }
    return $null
}

function Get-PowerValue {
    param([string]$Scheme, [string]$Sub, [string]$Set)
    $o = (& powercfg.exe /q $Scheme $Sub $Set 2>$null) -join "`n"
    $m = [regex]::Matches($o, '0x([0-9a-fA-F]{8})')
    if ($m.Count -lt 2) { return $null }
    return @{ AC = [Convert]::ToInt32($m[$m.Count - 2].Groups[1].Value, 16); DC = [Convert]::ToInt32($m[$m.Count - 1].Groups[1].Value, 16) }
}

function Format-PowerValue {
    param($Item, [int]$Value)
    if ($Item.Lid) { $n = @('não fazer nada', 'suspender', 'hibernar', 'desligar'); if ($Value -ge 0 -and $Value -lt 4) { return $n[$Value] }; return "$Value" }
    if ($Value -eq 0) { return 'nunca' }
    return ('{0} min' -f [math]::Round($Value / 60))
}

function Enable-WorkMode {
    $state = $null
    if (Test-Path $Script:EnvStateFile) {
        # Sobrou de uma execução fechada no "X": mantém os valores ORIGINAIS que já estão salvos
        try { $state = Get-Content $Script:EnvStateFile -Raw | ConvertFrom-Json } catch {}
    }
    if (-not $state) {
        $scheme = Get-ActiveSchemeGuid
        if (-not $scheme) { Write-Warn 'Não foi possível ler o plano de energia.'; return }
        $vals = @()
        foreach ($p in $Script:PowerItems) {
            if ($p.Video -and -not $Script:Config.ManterTelaLigada) { continue }
            if ($p.Lid -and -not $Script:Config.TampaNaoSuspende) { continue }
            $v = Get-PowerValue $scheme $p.Sub $p.Set
            if ($v) { $vals += [pscustomobject]@{ Nome = $p.Nome; Sub = $p.Sub; Set = $p.Set; AC = $v.AC; DC = $v.DC; Lid = [bool]$p.Lid } }
        }
        $wuOld = (Get-ItemProperty $Script:AUKey -Name NoAutoRebootWithLoggedOnUsers -ErrorAction SilentlyContinue).NoAutoRebootWithLoggedOnUsers
        $state = [pscustomobject]@{
            Scheme     = $scheme
            Power      = $vals
            WUApplied  = [bool]$Script:Config.BloquearReinicioWU
            WUOldValue = $wuOld
        }
        $state | ConvertTo-Json -Depth 4 | Set-Content -Path $Script:EnvStateFile -Encoding UTF8
    }
    foreach ($v in @($state.Power)) {
        [void](& powercfg.exe /setacvalueindex $state.Scheme $v.Sub $v.Set 0)
        [void](& powercfg.exe /setdcvalueindex $state.Scheme $v.Sub $v.Set 0)
        $orig = "tomada: $(Format-PowerValue $v $v.AC) | bateria: $(Format-PowerValue $v $v.DC)"
        $now  = if ($v.Lid) { 'não fazer nada' } else { 'nunca' }
        Write-Host ("  [OK] {0,-26} -> {1,-15} (era {2})" -f $v.Nome, $now, $orig) -ForegroundColor Green
    }
    [void](& powercfg.exe /setactive $state.Scheme)
    if ($state.WUApplied) {
        try {
            if (-not (Test-Path $Script:AUKey)) { New-Item -Path $Script:AUKey -Force | Out-Null }
            New-ItemProperty -Path $Script:AUKey -Name NoAutoRebootWithLoggedOnUsers -Value 1 -PropertyType DWord -Force | Out-Null
            Write-Ok 'Windows Update não vai reiniciar o PC sozinho enquanto o script estiver aberto.'
        } catch {}
    }
}

function Restore-WorkMode {
    param([switch]$Show)
    [void](Set-KeepAwake $false)
    if (-not (Test-Path $Script:EnvStateFile)) { return }
    try { $state = Get-Content $Script:EnvStateFile -Raw | ConvertFrom-Json } catch { Remove-Item $Script:EnvStateFile -Force -ErrorAction SilentlyContinue; return }
    foreach ($v in @($state.Power)) {
        [void](& powercfg.exe /setacvalueindex $state.Scheme $v.Sub $v.Set $v.AC)
        [void](& powercfg.exe /setdcvalueindex $state.Scheme $v.Sub $v.Set $v.DC)
    }
    [void](& powercfg.exe /setactive $state.Scheme)
    if ($state.WUApplied) {
        if ($null -eq $state.WUOldValue) { Remove-ItemProperty -Path $Script:AUKey -Name NoAutoRebootWithLoggedOnUsers -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -Path $Script:AUKey -Name NoAutoRebootWithLoggedOnUsers -Value $state.WUOldValue -ErrorAction SilentlyContinue }
    }
    Remove-Item $Script:EnvStateFile -Force -ErrorAction SilentlyContinue
    if ($Show) { Write-Ok 'Plano de energia e Windows Update voltaram às configurações originais.' }
}

function Test-ClockSync {
    param([switch]$Force)
    $net = $null
    try {
        $r = Invoke-WebRequest -Uri 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 6 -ErrorAction Stop
        $net = [datetime]::SpecifyKind([datetime]::ParseExact($r.Headers['Date'], 'r', [Globalization.CultureInfo]::InvariantCulture), 'Utc')
    } catch {}
    $tz = ''
    try { $tz = (Get-TimeZone).DisplayName } catch {}
    if (-not $net) { Write-Warn 'Não foi possível conferir o relógio pela internet.'; return }
    $diff = [math]::Abs(((Get-Date).ToUniversalTime() - $net).TotalMinutes)
    if ($diff -le 3 -and -not $Force) { Write-Ok "Data e hora corretas  $tz"; return }
    if ($diff -gt 3) { Write-Warn ("Relógio do Windows está {0:N0} minuto(s) errado - isso quebra HTTPS, winget, Windows Update e ativação." -f $diff) }
    Write-Info 'Sincronizando o relógio...'
    Set-Service -Name w32time -StartupType Automatic -ErrorAction SilentlyContinue
    Start-Service -Name w32time -ErrorAction SilentlyContinue
    if (-not $Script:Sys.PartOfDomain) {
        [void](Invoke-Exe 'w32tm.exe' '/config /manualpeerlist:"a.ntp.br,0x9 time.windows.com,0x9" /syncfromflags:manual /update')
    }
    [void](Invoke-Exe 'w32tm.exe' '/resync /rediscover')
    Start-Sleep -Seconds 2
    $diff = [math]::Abs(((Get-Date).ToUniversalTime() - $net).TotalMinutes)
    if ($diff -gt 3) {
        try { Set-Date -Date $net.ToLocalTime() -ErrorAction Stop | Out-Null; Write-Ok 'Relógio ajustado manualmente pela hora da internet.' }
        catch { Write-Fail 'Não foi possível ajustar o relógio. Corrija a data/hora (e a bateria da BIOS) manualmente.' }
    } else { Write-Ok 'Relógio sincronizado.' }
    if ($tz) { Write-Info "Fuso horário: $tz" }
}

function Test-PowerSource {
    try {
        $b = @(Get-CimInstance Win32_Battery -ErrorAction Stop)
        if ($b.Count -eq 0) { return $true }
        $charge = $b[0].EstimatedChargeRemaining
        if ([int]$b[0].BatteryStatus -eq 1) {
            Write-Warn "Notebook na BATERIA ($charge%). Conecte o carregador antes de instalações, atualizações e reparos."
            return $false
        }
        Write-Ok "Notebook ligado na tomada (bateria em $charge%)."
    } catch {}
    return $true
}

function Invoke-Preparation {
    Show-Header
    Write-Step 'PREPARANDO O AMBIENTE'
    $warn = 0
    if ($Script:Config.DesativarQuickEdit -and (Disable-QuickEdit)) {
        Write-Ok 'Clique na janela não pausa mais o script (QuickEdit desativado nesta janela).'
    }
    try {
        $raw = $Host.UI.RawUI; $bs = $raw.BufferSize
        if ($bs.Height -lt 5000) { $bs.Height = 5000; $raw.BufferSize = $bs }
    } catch {}
    if ($Script:Config.ManterAcordado) {
        if (Set-KeepAwake $true) { Write-Ok 'PC não vai suspender enquanto o script estiver aberto.' }
        Enable-WorkMode
    }
    if (-not (Test-PowerSource)) { $warn++ }
    if ($Script:HasInternet) {
        Write-Ok 'Internet OK.'
        if ($Script:Config.SincronizarRelogio) { Test-ClockSync }
    } else {
        Write-Fail 'Sem acesso à internet: a maioria das opções não vai funcionar (veja o menu Rede).'; $warn++
    }
    $free = (Get-PSDrive ($env:SystemDrive.TrimEnd(':'))).Free / 1GB
    if ($free -lt $Script:Config.EspacoMinimoGB) {
        Write-Warn ("Apenas {0:N1} GB livres em {1}. Instalações e atualizações podem falhar (use Reparar > Limpar temporários)." -f $free, $env:SystemDrive); $warn++
    } else { Write-Ok ("Espaço livre em {0}: {1:N1} GB" -f $env:SystemDrive, $free) }
    if ((Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) {
        Write-Warn 'Há uma REINICIALIZAÇÃO PENDENTE. Reinicie antes de instalar atualizações, .NET 3.5 ou rodar DISM.'; $warn++
    }
    if ($Script:Config.PontoRestauracaoAoIniciar) { [void](New-RestorePoint) }
    Write-Line
    Write-Info 'Tudo o que foi alterado aqui volta ao normal quando você sair pelo menu (opção 0).'
    if ($warn -gt 0) { Wait-Key } else { Start-Sleep -Seconds 3 }
}

function Menu-Preparation {
    while ($true) {
        $c = Show-Menu 'PREPARAÇÃO DO AMBIENTE' @(
            'Executar as verificações novamente (energia, bateria, relógio, espaço)',
            'Restaurar AGORA as configurações de energia originais',
            'Reaplicar: não suspender / não desligar disco / tampa não suspende',
            'Sincronizar o relógio',
            'Criar ponto de restauração',
            'Abrir Opções de Energia'
        )
        switch ($c) {
            '1' { Invoke-Preparation; Wait-Key }
            '2' { Restore-WorkMode -Show; Wait-Key }
            '3' { [void](Set-KeepAwake $true); Enable-WorkMode; Wait-Key }
            '4' { Test-ClockSync -Force; Wait-Key }
            '5' { [void](New-RestorePoint); Wait-Key }
            '6' { Start-Process 'powercfg.cpl' }
            '0' { return }
        }
    }
}

# =====================================================================
#  MENU: INSTALAR PROGRAMAS
# =====================================================================
function Menu-Install {
    while ($true) {
        $c = Show-Menu 'INSTALAR PROGRAMAS' @(
            'Perfil BÁSICO  (navegadores, Java, .NET, VC++, PDF, Office, codecs, TeamViewer, WinRAR)',
            'Perfil DESENVOLVEDOR  (Básico + VS Code, Cursor, Claude, ChatGPT, Git, Termius, WSL, Docker)',
            'Escolher programas individualmente',
            '-',
            'Somente .NET Framework 3.5',
            'Instalar / reparar o winget',
            'Instalar o Chocolatey'
        )
        switch ($c) {
            '1' { Install-AppList -Keys $Script:ProfileBasic -Title 'PERFIL BÁSICO'; Wait-Key }
            '2' { Install-AppList -Keys $Script:ProfileDev -Title 'PERFIL DESENVOLVEDOR'; Wait-Key }
            '3' { Select-AppsManually; Wait-Key }
            '5' { [void](Install-NetFx35); Wait-Key }
            '6' {
                $wg = Find-Winget
                if ($wg) { [void](Invoke-Exe $wg 'source reset --force'); [void](Invoke-Exe $wg 'source update') }
                [void](Install-Winget -Force:([bool]$wg)); $Script:WingetPath = $null; Wait-Key
            }
            '7' { if (Initialize-Choco) { Write-Ok 'Chocolatey pronto.' }; Wait-Key }
            '0' { return }
        }
    }
}

# =====================================================================
#  MENU PRINCIPAL
# =====================================================================
if ($SoFuncoes) { return }

Write-Host '  Carregando informações do sistema...' -ForegroundColor DarkGray
Get-SystemInfo
$Script:HasInternet = Test-Internet
if (-not $SemPreparacao) { Invoke-Preparation }

# Aberto pela janela com um menu específico: mostra só ele e fecha ao voltar.
if ($Menu) {
    $permitidos = @('Menu-Install', 'Menu-Activation', 'Install-PowerShell7', 'Menu-Languages', 'Menu-Updates', 'Menu-Drivers',
                    'Menu-Security', 'Menu-Repair', 'Menu-Events', 'Menu-Hardware', 'Menu-Printers', 'Menu-Network',
                    'Menu-Computer', 'Menu-Backup', 'Menu-Preparation')
    try {
        if ($permitidos -contains $Menu) {
            & $Menu
            if ($Menu -eq 'Install-PowerShell7') { Wait-Key }
        } else {
            Write-Fail "Menu desconhecido: $Menu"; Wait-Key
        }
    } catch {
        Write-Fail "Erro inesperado: $($_.Exception.Message)"; Wait-Key
    } finally {
        if (-not $SemPreparacao) { Restore-WorkMode }
        try { Stop-Transcript | Out-Null } catch {}
    }
    return
}

try {
while ($true) {
    $choice = Show-Menu 'MENU PRINCIPAL' @(
        'Instalar programas (Básico / Desenvolvedor / Individual)',
        'Ativação do Windows (licença original)',
        'Instalar / atualizar PowerShell 7',
        'Python / Node.js',
        'Atualizações (Windows, drivers, programas)',
        'Drivers e BIOS: estão na versão mais nova? (BuscaDriverOD)',
        'Segurança (antivírus, antimalware, debloat)',
        'Reparar o Windows (DISM, SFC, CHKDSK...)',
        'Diagnóstico: eventos preocupantes',
        'Hardware: relatório p/ cliente, testes, Windows 11, temperaturas',
        'Impressoras',
        'Ajustes de rede',
        'Nome do computador / Domínio',
        'Backup / Formatação / Troca de PC',
        'Preparação do ambiente (energia, relógio, verificações)',
        'Reiniciar o computador'
    ) -BackLabel 'Sair'
    try {
        switch ($choice) {
            '1'  { Menu-Install }
            '2'  { Menu-Activation }
            '3'  { Install-PowerShell7; Wait-Key }
            '4'  { Menu-Languages }
            '5'  { Menu-Updates }
            '6'  { Start-BuscaDriverOD; Wait-Key }
            '7'  { Menu-Security }
            '8'  { Menu-Repair }
            '9'  { Menu-Events }
            '10' { Menu-Hardware }
            '11' { Menu-Printers }
            '12' { Menu-Network }
            '13' { Menu-Computer }
            '14' { Menu-Backup }
            '15' { Menu-Preparation }
            '16' { if (Confirm-Action 'Reiniciar agora?' $false) { Restore-WorkMode; try { Stop-Transcript | Out-Null } catch {}; Restart-Computer -Force } }
            '0'  {
                Restore-WorkMode -Show
                Request-Restart
                try { Stop-Transcript | Out-Null } catch {}
                Write-Host "`n  Até mais! Log salvo em $Script:LogFile`n" -ForegroundColor Green
                return
            }
        }
    } catch {
        Write-Fail "Erro inesperado: $($_.Exception.Message)"
        Wait-Key
    }
}
} finally {
    # Garante que energia/Windows Update voltem ao normal mesmo com Ctrl+C
    Restore-WorkMode
}
