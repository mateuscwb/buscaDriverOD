# Canivete Suíço Odistinto - análise do sistema e melhorias de desempenho.
#
# Get-AnaliseSistema   mede o PC (inicialização, memória, disco, serviços, efeitos, apps de fábrica)
# Get-Projecao         calcula como fica depois das melhorias escolhidas (sem mexer em nada)
# Invoke-Melhorias     aplica as melhorias escolhidas e guarda como desfazer
# Undo-UltimasMelhorias desfaz o último lote que dá para desfazer
#
# Os números de "depois" são estimativas: memória e espaço vêm de medidas reais,
# o tempo de inicialização usa uma média por item (o Windows não informa o custo de cada programa).

$Script:ArquivoHistorico = Join-Path (Join-Path $env:ProgramData 'CanivetePC') 'melhorias.json'
$Script:SegundosPorItemInicio = 1.5
$Script:SegundosPorServico    = 0.3
$Script:MBPorServico          = 15

# Serviços que raramente fazem falta num PC de uso comum.
$Script:ServicosOpcionais = @(
    @{ Nome = 'Fax';              Desc = 'Fax do Windows' }
    @{ Nome = 'DiagTrack';        Desc = 'Telemetria (experiências do usuário conectado)' }
    @{ Nome = 'dmwappushservice'; Desc = 'Roteamento de mensagens de telemetria' }
    @{ Nome = 'MapsBroker';       Desc = 'Mapas offline' }
    @{ Nome = 'RetailDemo';       Desc = 'Modo de demonstração de loja' }
    @{ Nome = 'WMPNetworkSvc';    Desc = 'Compartilhamento do Windows Media Player' }
    @{ Nome = 'RemoteRegistry';   Desc = 'Registro remoto (melhor desligado por segurança)' }
    @{ Nome = 'XblAuthManager';   Desc = 'Xbox Live (só para jogos da Store)' }
    @{ Nome = 'XblGameSave';      Desc = 'Xbox: salvamento de jogos' }
    @{ Nome = 'XboxNetApiSvc';    Desc = 'Xbox: rede' }
)

# Apps da Store que costumam vir de fábrica e quase ninguém usa.
$Script:AppsDispensaveis = @(
    @{ Padrao = 'king.com.*';                          Nome = 'Jogos King (Candy Crush e outros)' }
    @{ Padrao = '*BubbleWitch*';                       Nome = 'Bubble Witch' }
    @{ Padrao = '*MarchofEmpires*';                    Nome = 'March of Empires' }
    @{ Padrao = '*Booking*';                           Nome = 'Booking.com' }
    @{ Padrao = 'Disney.*';                            Nome = 'Disney+' }
    @{ Padrao = 'Clipchamp.Clipchamp';                 Nome = 'Clipchamp' }
    @{ Padrao = 'Microsoft.MicrosoftSolitaireCollection'; Nome = 'Paciência (Solitaire Collection)' }
    @{ Padrao = 'Microsoft.BingNews';                  Nome = 'Notícias (Bing)' }
    @{ Padrao = 'Microsoft.People';                    Nome = 'Pessoas' }
    @{ Padrao = 'Microsoft.WindowsFeedbackHub';        Nome = 'Hub de Feedback' }
    @{ Padrao = 'Microsoft.MixedReality.Portal';       Nome = 'Portal de Realidade Misturada' }
    @{ Padrao = 'Microsoft.SkypeApp';                  Nome = 'Skype (app da Store)' }
    @{ Padrao = 'Microsoft.ZuneVideo';                 Nome = 'Filmes e TV' }
)

# Itens de inicialização que é melhor manter (segurança, drivers, sincronização de arquivos).
$Script:InicioEssencial = 'SecurityHealth|Defender|antivir|avast|avg|kaspersky|eset|norton|bitdefender|mcafee|sophos|' +
    'igfx|nvidia|amd|radeon|realtek|rtkaud|waves|synaptics|elan|alps|touchpad|dolby|' +
    'onedrive|googledrive|dropbox|vpn|forti|globalprotect|anyconnect|teamviewer|anydesk'

function Write-ProgressoAnalise {
    param([string]$Texto)
    if ($null -ne $Sync) { $Sync.Etapa = $Texto; [void]$Sync.Log.Add("$(Get-Date -Format 'HH:mm:ss')  $Texto") }
}

function Get-TamanhoPasta {
    param([string]$Caminho)
    if (-not $Caminho -or -not (Test-Path -LiteralPath $Caminho)) { return 0 }
    $soma = (Get-ChildItem -LiteralPath $Caminho -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    if ($soma) { return [double]$soma } else { return 0 }
}

function Get-TempoBoot {
    # Tempo total de inicialização registrado pelo próprio Windows (evento 100), em segundos.
    try {
        $evs = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 3 -ErrorAction Stop)
        $vals = @()
        foreach ($e in $evs) {
            $x = [xml]$e.ToXml()
            $ms = ($x.Event.EventData.Data | Where-Object { $_.Name -eq 'BootTime' }).'#text'
            if ($ms) { $vals += [double]$ms / 1000 }
        }
        if ($vals.Count -gt 0) {
            return [pscustomobject]@{ Segundos = [math]::Round(($vals | Measure-Object -Average).Average, 0); Data = $evs[0].TimeCreated }
        }
    } catch {}
    return $null
}

function Get-CaminhoExe {
    param([string]$Comando)
    if (-not $Comando) { return $null }
    $c = [Environment]::ExpandEnvironmentVariables($Comando.Trim())
    if ($c -match '^"([^"]+)"') { return $Matches[1] }
    if ($c -match '^(.+?\.exe)\b') { return $Matches[1] }
    return ($c -split ' ')[0]
}

function Get-ItensInicializacao {
    $fontes = @(
        @{ Local = 'Usuário (registro)';   Chave = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run';             Aprov = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }
        @{ Local = 'Todos (registro)';     Chave = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run';             Aprov = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }
        @{ Local = 'Todos (registro 32)';  Chave = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Aprov = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32' }
    )
    $itens = New-Object System.Collections.Generic.List[object]
    $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path })

    $adicionar = {
        param($Nome, $Comando, $Local, $Aprov)
        $ativo = $true
        $orig = $null
        try {
            $v = (Get-ItemProperty -Path $Aprov -Name $Nome -ErrorAction Stop).$Nome
            if ($v -is [byte[]] -and $v.Length -gt 0) { $orig = $v; $ativo = (($v[0] % 2) -eq 0) }
        } catch {}
        $exe = Get-CaminhoExe $Comando
        $mb = 0
        if ($exe) {
            $mb = ($procs | Where-Object { $_.Path -eq $exe } | Measure-Object -Property WorkingSet64 -Sum).Sum
            $mb = if ($mb) { [math]::Round($mb / 1MB, 0) } else { 0 }
        }
        $texto = "$Nome $Comando"
        $itens.Add([pscustomobject]@{
            Id         = "$Aprov|$Nome"
            Nome       = $Nome
            Comando    = $Comando
            Local      = $Local
            Aprovacao  = $Aprov
            Ativo      = $ativo
            ValorOrig  = $orig
            MemoriaMB  = $mb
            Essencial  = ($texto -match $Script:InicioEssencial)
        })
    }

    foreach ($f in $fontes) {
        if (-not (Test-Path $f.Chave)) { continue }
        $props = (Get-ItemProperty -Path $f.Chave -ErrorAction SilentlyContinue).PSObject.Properties |
            Where-Object { $_.Name -notmatch '^PS(Path|ParentPath|ChildName|Drive|Provider)$' }
        foreach ($p in $props) { & $adicionar $p.Name ([string]$p.Value) $f.Local $f.Aprov }
    }
    $pastas = @(
        @{ Local = 'Usuário (pasta Inicializar)'; Pasta = [Environment]::GetFolderPath('Startup');       Aprov = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder' }
        @{ Local = 'Todos (pasta Inicializar)';   Pasta = [Environment]::GetFolderPath('CommonStartup'); Aprov = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder' }
    )
    foreach ($p in $pastas) {
        if (-not $p.Pasta -or -not (Test-Path $p.Pasta)) { continue }
        foreach ($arq in Get-ChildItem -Path $p.Pasta -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' }) {
            $cmd = $arq.FullName
            if ($arq.Extension -eq '.lnk') {
                try { $cmd = (New-Object -ComObject WScript.Shell).CreateShortcut($arq.FullName).TargetPath } catch {}
            }
            & $adicionar $arq.Name $cmd $p.Local $p.Aprov
        }
    }
    return $itens.ToArray()
}

function Get-DiscoSistema {
    $letra = $env:SystemDrive.TrimEnd(':')
    $r = [pscustomobject]@{ Letra = $letra; TotalGB = 0; LivreGB = 0; Tipo = 'Desconhecido' }
    try {
        $v = Get-Volume -DriveLetter $letra -ErrorAction Stop
        $r.TotalGB = [math]::Round($v.Size / 1GB, 1)
        $r.LivreGB = [math]::Round($v.SizeRemaining / 1GB, 1)
    } catch {
        $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"
        $r.TotalGB = [math]::Round($d.Size / 1GB, 1); $r.LivreGB = [math]::Round($d.FreeSpace / 1GB, 1)
    }
    try {
        $num = (Get-Partition -DriveLetter $letra -ErrorAction Stop).DiskNumber
        $pd = Get-PhysicalDisk -ErrorAction Stop | Where-Object { [string]$_.DeviceId -eq [string]$num } | Select-Object -First 1
        if ($pd) {
            $r.Tipo = switch ([string]$pd.MediaType) { 'SSD' { 'SSD' } 'HDD' { 'HD' } default { if ([string]$pd.BusType -eq 'NVMe') { 'SSD' } else { 'Desconhecido' } } }
        }
    } catch {}
    return $r
}

function Get-PastasLimpeza {
    $lista = New-Object System.Collections.Generic.List[object]
    $temps = @()
    foreach ($u in Get-ChildItem -Path (Join-Path $env:SystemDrive 'Users') -Directory -Force -ErrorAction SilentlyContinue) {
        $t = Join-Path $u.FullName 'AppData\Local\Temp'
        if (Test-Path -LiteralPath $t) { $temps += $t }
    }
    $lista.Add([pscustomobject]@{ Grupo = 'Temporários'; Pastas = @($temps + (Join-Path $env:windir 'Temp')) })
    $lista.Add([pscustomobject]@{ Grupo = 'Cache do Windows Update'; Pastas = @(Join-Path $env:windir 'SoftwareDistribution\Download') })
    $lista.Add([pscustomobject]@{ Grupo = 'Lixeira'; Pastas = @(Join-Path $env:SystemDrive '$Recycle.Bin') })
    return $lista.ToArray()
}

function Get-EspacoLimpavel {
    $r = @{}
    foreach ($g in Get-PastasLimpeza) {
        $soma = 0
        foreach ($p in $g.Pastas) { $soma += Get-TamanhoPasta $p }
        $r[$g.Grupo] = [math]::Round($soma / 1GB, 2)
    }
    return $r
}

function Get-ServicosCandidatos {
    $out = @()
    foreach ($s in $Script:ServicosOpcionais) {
        $svc = Get-Service -Name $s.Nome -ErrorAction SilentlyContinue
        if (-not $svc) { continue }
        $tipo = [string]$svc.StartType
        if ($svc.Status -eq 'Running' -or $tipo -eq 'Automatic') {
            $out += [pscustomobject]@{ Nome = $s.Nome; Desc = $s.Desc; Status = [string]$svc.Status; TipoInicio = $tipo }
        }
    }
    return $out
}

function Get-EfeitosVisuais {
    $t = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name EnableTransparency -ErrorAction SilentlyContinue).EnableTransparency
    $a = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name TaskbarAnimations -ErrorAction SilentlyContinue).TaskbarAnimations
    $m = (Get-ItemProperty 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name MinAnimate -ErrorAction SilentlyContinue).MinAnimate
    return [pscustomobject]@{
        Transparencia = ($t -ne 0)
        Animacoes     = (($a -ne 0) -or ([string]$m -ne '0'))
        Orig          = [pscustomobject]@{ EnableTransparency = $t; TaskbarAnimations = $a; MinAnimate = $m }
    }
}

function Get-AppsCandidatos {
    $out = @()
    $todos = @(Get-AppxPackage -ErrorAction SilentlyContinue)
    foreach ($a in $Script:AppsDispensaveis) {
        $achados = @($todos | Where-Object { $_.Name -like $a.Padrao -and -not $_.IsFramework -and -not $_.NonRemovable })
        if ($achados.Count -gt 0) {
            $out += [pscustomobject]@{ Id = $a.Padrao; Nome = $a.Nome; Pacotes = @($achados | ForEach-Object { $_.PackageFullName }) }
        }
    }
    return $out
}

function Get-NotaSistema {
    # Nota de 0 a 100. Cada item tira pontos até um limite, para nenhum dominar a conta.
    param($BootS, [double]$RamPct, [int]$Itens, [double]$LivrePct, [bool]$Hd, [int]$Servicos, [bool]$Transparencia, [bool]$Animacoes, [int]$Apps)
    $n = 100.0
    if ($null -ne $BootS) { $n -= [math]::Min(25, [math]::Max(0, ($BootS - 30) / 2)) }
    $n -= [math]::Min(20, [math]::Max(0, ($RamPct - 50) / 1.5))
    $n -= [math]::Min(15, [math]::Max(0, ($Itens - 5) * 1.5))
    $n -= [math]::Min(20, [math]::Max(0, (20 - $LivrePct) * 1.5))
    if ($Hd) { $n -= 10 }
    $n -= [math]::Min(5, $Servicos)
    if ($Transparencia) { $n -= 1 }
    if ($Animacoes) { $n -= 1 }
    $n -= [math]::Min(3, $Apps * 0.5)
    return [int][math]::Round([math]::Max(0, [math]::Min(100, $n)))
}

function Get-AnaliseSistema {
    Write-ProgressoAnalise 'Lendo memória e sistema...'
    $os = Get-CimInstance Win32_OperatingSystem
    $ramTotal = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    $ramUso   = [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1MB, 1)

    Write-ProgressoAnalise 'Lendo o tempo de inicialização...'
    $boot = Get-TempoBoot

    Write-ProgressoAnalise 'Listando programas que abrem com o Windows...'
    $inicio = @(Get-ItensInicializacao)

    Write-ProgressoAnalise 'Medindo o disco e o que dá para limpar...'
    $disco = Get-DiscoSistema
    $limpavel = Get-EspacoLimpavel

    Write-ProgressoAnalise 'Verificando serviços, efeitos visuais e apps de fábrica...'
    $servicos = @(Get-ServicosCandidatos)
    $visual = Get-EfeitosVisuais
    $apps = @(Get-AppsCandidatos)

    $bateria = $null
    if (Get-Command Get-BatteryHealth -ErrorAction SilentlyContinue) {
        $b = @(Get-BatteryHealth)
        if ($b.Count -gt 0 -and $null -ne $b[0].'Saúde %') { $bateria = [int]$b[0].'Saúde %' }
    }

    $a = [pscustomobject]@{
        Data       = Get-Date
        BootS      = $(if ($boot) { $boot.Segundos } else { $null })
        RamTotalGB = $ramTotal
        RamUsoGB   = $ramUso
        Inicio     = $inicio
        Disco      = $disco
        Limpavel   = $limpavel
        Servicos   = $servicos
        Visual     = $visual
        Apps       = $apps
        BateriaPct = $bateria
        Nota       = 0
    }
    $a.Nota = (Get-Projecao -Analise $a -Selecao @{}).Nota
    Write-ProgressoAnalise 'Análise concluída.'
    return $a
}

function Get-Projecao {
    # Selecao: Inicio = ids; Limpeza = $true; Servicos = nomes; Visual = $true; Apps = ids
    param($Analise, [hashtable]$Selecao)
    $sel = @{ Inicio = @(); Limpeza = $false; Servicos = @(); Visual = $false; Apps = @() }
    foreach ($k in @($Selecao.Keys)) { $sel[$k] = $Selecao[$k] }

    $ativos = @($Analise.Inicio | Where-Object { $_.Ativo })
    $desl = @($ativos | Where-Object { $sel.Inicio -contains $_.Id })
    $servDesl = @($Analise.Servicos | Where-Object { $sel.Servicos -contains $_.Nome })

    $boot = $Analise.BootS
    if ($null -ne $boot) {
        $menos = $desl.Count * $Script:SegundosPorItemInicio + $servDesl.Count * $Script:SegundosPorServico
        $boot = [math]::Round([math]::Max($boot * 0.4, $boot - $menos), 0)
    }
    $ramMenos = (($desl | Measure-Object -Property MemoriaMB -Sum).Sum + $servDesl.Count * $Script:MBPorServico) / 1024
    $ram = [math]::Round([math]::Max(0.5, $Analise.RamUsoGB - $ramMenos), 1)
    $livre = $Analise.Disco.LivreGB
    if ($sel.Limpeza) { foreach ($v in $Analise.Limpavel.Values) { $livre += $v } }
    $livre = [math]::Round($livre, 1)
    $livrePct = if ($Analise.Disco.TotalGB -gt 0) { $livre / $Analise.Disco.TotalGB * 100 } else { 100 }
    $itens = $ativos.Count - $desl.Count
    $servRest = @($Analise.Servicos).Count - $servDesl.Count
    $appsRest = @($Analise.Apps).Count - @($Analise.Apps | Where-Object { $sel.Apps -contains $_.Id }).Count
    $transp = $Analise.Visual.Transparencia -and -not $sel.Visual
    $anim = $Analise.Visual.Animacoes -and -not $sel.Visual

    $nota = Get-NotaSistema -BootS $boot -RamPct ($ram / [math]::Max(0.1, $Analise.RamTotalGB) * 100) -Itens $itens -LivrePct $livrePct `
        -Hd ($Analise.Disco.Tipo -eq 'HD') -Servicos $servRest -Transparencia $transp -Animacoes $anim -Apps $appsRest
    return [pscustomobject]@{ Nota = $nota; BootS = $boot; RamUsoGB = $ram; Itens = $itens; LivreGB = $livre }
}

function Get-HistoricoMelhorias {
    if (-not (Test-Path $Script:ArquivoHistorico)) { return @() }
    try {
        # No PowerShell 5.1 o ConvertFrom-Json devolve a lista inteira como um objeto só: o pipe a desmonta.
        $j = Get-Content $Script:ArquivoHistorico -Raw -Encoding UTF8 | ConvertFrom-Json
        return @($j | ForEach-Object { $_ })
    } catch { return @() }
}

function Save-HistoricoMelhorias {
    param($Lotes)
    $pasta = Split-Path $Script:ArquivoHistorico
    if (-not (Test-Path $pasta)) { New-Item -ItemType Directory -Path $pasta -Force | Out-Null }
    ConvertTo-Json -InputObject @($Lotes) -Depth 6 | Set-Content -Path $Script:ArquivoHistorico -Encoding UTF8
}

function Invoke-Melhorias {
    # Aplica o que foi escolhido. Devolve o lote gravado no histórico.
    param($Analise, [hashtable]$Selecao, [bool]$PontoRestauracao = $true, [bool]$OtimizarDisco = $false)
    $desfazer = New-Object System.Collections.Generic.List[object]
    $livreAntes = (Get-DiscoSistema).LivreGB

    if ($PontoRestauracao -and (Get-Command New-RestorePoint -ErrorAction SilentlyContinue)) {
        Write-ProgressoAnalise 'Criando ponto de restauração...'
        if (New-RestorePoint) { Write-ProgressoAnalise 'Ponto de restauração criado.' } else { Write-ProgressoAnalise 'Não deu para criar o ponto de restauração (seguindo assim mesmo).' }
    }

    foreach ($id in @($Selecao.Inicio)) {
        $it = $Analise.Inicio | Where-Object { $_.Id -eq $id } | Select-Object -First 1
        if (-not $it) { continue }
        try {
            if (-not (Test-Path $it.Aprovacao)) { New-Item -Path $it.Aprovacao -Force | Out-Null }
            $bytes = [byte[]](@(3, 0, 0, 0) + [BitConverter]::GetBytes([DateTime]::Now.ToFileTime()))
            New-ItemProperty -Path $it.Aprovacao -Name $it.Nome -Value $bytes -PropertyType Binary -Force | Out-Null
            $orig = if ($it.ValorOrig) { [Convert]::ToBase64String([byte[]]$it.ValorOrig) } else { $null }
            $desfazer.Add([pscustomobject]@{ Tipo = 'inicio'; Chave = $it.Aprovacao; Nome = $it.Nome; Orig = $orig })
            Write-ProgressoAnalise "Não abre mais com o Windows: $($it.Nome)"
        } catch { Write-ProgressoAnalise "Falhou em $($it.Nome): $($_.Exception.Message)" }
    }

    foreach ($nome in @($Selecao.Servicos)) {
        $s = Get-Service -Name $nome -ErrorAction SilentlyContinue
        if (-not $s) { continue }
        try {
            $tipo = [string]$s.StartType; $estava = [string]$s.Status
            if ($s.Status -eq 'Running') { Stop-Service -Name $nome -Force -ErrorAction SilentlyContinue }
            Set-Service -Name $nome -StartupType Disabled -ErrorAction Stop
            $desfazer.Add([pscustomobject]@{ Tipo = 'servico'; Nome = $nome; TipoInicio = $tipo; Status = $estava })
            Write-ProgressoAnalise "Serviço desligado: $nome"
        } catch { Write-ProgressoAnalise "Falhou no serviço ${nome}: $($_.Exception.Message)" }
    }

    if ($Selecao.Visual) {
        $o = $Analise.Visual.Orig
        try {
            Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name EnableTransparency -Value 0 -Type DWord -ErrorAction Stop
            Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name TaskbarAnimations -Value 0 -Type DWord -ErrorAction SilentlyContinue
            Set-ItemProperty 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name MinAnimate -Value '0' -ErrorAction SilentlyContinue
            $desfazer.Add([pscustomobject]@{ Tipo = 'visual'; EnableTransparency = $o.EnableTransparency; TaskbarAnimations = $o.TaskbarAnimations; MinAnimate = $o.MinAnimate })
            Write-ProgressoAnalise 'Transparência e animações desligadas (as animações mudam depois de sair e entrar de novo).'
        } catch { Write-ProgressoAnalise "Falhou nos efeitos visuais: $($_.Exception.Message)" }
    }

    foreach ($id in @($Selecao.Apps)) {
        $ap = $Analise.Apps | Where-Object { $_.Id -eq $id } | Select-Object -First 1
        if (-not $ap) { continue }
        foreach ($pk in @($ap.Pacotes)) {
            try { Remove-AppxPackage -Package $pk -ErrorAction Stop; Write-ProgressoAnalise "Removido: $($ap.Nome)" }
            catch { Write-ProgressoAnalise "Não deu para remover $($ap.Nome): $($_.Exception.Message)" }
        }
    }

    if ($Selecao.Limpeza) {
        foreach ($g in Get-PastasLimpeza) {
            Write-ProgressoAnalise "Limpando: $($g.Grupo)..."
            if ($g.Grupo -eq 'Lixeira') {
                try { Clear-RecycleBin -DriveLetter $env:SystemDrive.TrimEnd(':') -Force -ErrorAction Stop } catch {}
                continue
            }
            $paradas = @()
            if ($g.Grupo -eq 'Cache do Windows Update') {
                foreach ($sv in 'wuauserv', 'bits') {
                    if ((Get-Service $sv -ErrorAction SilentlyContinue).Status -eq 'Running') { Stop-Service $sv -Force -ErrorAction SilentlyContinue; $paradas += $sv }
                }
            }
            foreach ($p in $g.Pastas) {
                if (Test-Path -LiteralPath $p) {
                    Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
            foreach ($sv in $paradas) { Start-Service $sv -ErrorAction SilentlyContinue }
        }
        $ganho = [math]::Round((Get-DiscoSistema).LivreGB - $livreAntes, 1)
        Write-ProgressoAnalise "Limpeza concluída: $ganho GB liberados (arquivos em uso ficaram)."
    }

    if ($OtimizarDisco) {
        $d = Get-DiscoSistema
        Write-ProgressoAnalise "Otimizando a unidade $($d.Letra): ..."
        try {
            if ($d.Tipo -eq 'HD') { Optimize-Volume -DriveLetter $d.Letra -Defrag -ErrorAction Stop }
            else { Optimize-Volume -DriveLetter $d.Letra -ReTrim -ErrorAction Stop }
            Write-ProgressoAnalise 'Unidade otimizada.'
        } catch { Write-ProgressoAnalise "Não deu para otimizar: $($_.Exception.Message)" }
    }

    $lote = [pscustomobject]@{ Data = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Desfeito = $false; Itens = $desfazer.ToArray() }
    if ($desfazer.Count -gt 0) {
        $hist = @(Get-HistoricoMelhorias) + $lote
        Save-HistoricoMelhorias $hist
    }
    Write-ProgressoAnalise 'Pronto. Rode a análise de novo para ver o resultado (o tempo de inicialização muda depois de reiniciar).'
    return $lote
}

function Undo-UltimasMelhorias {
    $hist = @(Get-HistoricoMelhorias)
    $idx = -1
    for ($n = $hist.Count - 1; $n -ge 0; $n--) { if (-not $hist[$n].Desfeito) { $idx = $n; break } }
    if ($idx -lt 0) { Write-ProgressoAnalise 'Não há melhorias para desfazer.'; return $false }
    foreach ($it in @($hist[$idx].Itens)) {
        try {
            switch ($it.Tipo) {
                'inicio' {
                    if ($it.Orig) { New-ItemProperty -Path $it.Chave -Name $it.Nome -Value ([Convert]::FromBase64String($it.Orig)) -PropertyType Binary -Force | Out-Null }
                    else { Remove-ItemProperty -Path $it.Chave -Name $it.Nome -ErrorAction SilentlyContinue }
                    Write-ProgressoAnalise "Volta a abrir com o Windows: $($it.Nome)"
                }
                'servico' {
                    $t = if ($it.TipoInicio -in @('Automatic', 'Manual', 'Disabled')) { $it.TipoInicio } else { 'Manual' }
                    Set-Service -Name $it.Nome -StartupType $t -ErrorAction Stop
                    if ($it.Status -eq 'Running') { Start-Service -Name $it.Nome -ErrorAction SilentlyContinue }
                    Write-ProgressoAnalise "Serviço religado: $($it.Nome)"
                }
                'visual' {
                    $tv = if ($null -eq $it.EnableTransparency) { 1 } else { $it.EnableTransparency }
                    $av = if ($null -eq $it.TaskbarAnimations) { 1 } else { $it.TaskbarAnimations }
                    $mv = if ($null -eq $it.MinAnimate) { '1' } else { [string]$it.MinAnimate }
                    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name EnableTransparency -Value $tv -Type DWord
                    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name TaskbarAnimations -Value $av -Type DWord
                    Set-ItemProperty 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name MinAnimate -Value $mv
                    Write-ProgressoAnalise 'Transparência e animações voltaram como estavam.'
                }
            }
        } catch { Write-ProgressoAnalise "Falhou ao desfazer $($it.Tipo) $($it.Nome): $($_.Exception.Message)" }
    }
    $hist[$idx].Desfeito = $true
    Save-HistoricoMelhorias $hist
    Write-ProgressoAnalise "Desfeito o lote de $($hist[$idx].Data). Limpeza e apps removidos não voltam (reinstale pela Microsoft Store se precisar)."
    return $true
}
