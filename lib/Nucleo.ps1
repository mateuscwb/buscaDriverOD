# BuscaDriverOD - núcleo: inventário do hardware, Windows Update e comparação de versões.
# Carregado por BuscaDriverOD.ps1 (direto ou numa runspace separada, para a janela não travar).


$OrdemCategorias = @{
    'Sem driver'      = 0
    'BIOS / Firmware' = 1
    'Chipset'         = 2
    'Vídeo'           = 3
    'Áudio'           = 4
    'Rede Ethernet'   = 5
    'Wi-Fi'           = 6
    'Bluetooth'       = 7
    'Armazenamento'   = 8
    'USB'             = 9
    'Outros'          = 10
}

$LinkIntel  = 'https://www.intel.com.br/content/www/br/pt/support/detect.html'
$LinkAmd    = 'https://www.amd.com/pt/support/download/drivers.html'
$LinkNvidia = 'https://www.nvidia.com/pt-br/drivers/'

function Set-Progresso {
    param([string]$Texto)
    $s = Get-Variable -Name SyncBD -Scope Global -ValueOnly -ErrorAction SilentlyContinue
    if ($s) { $s.Status = $Texto } else { Write-Host "  > $Texto" -ForegroundColor Cyan }
}

function Get-InfoSistema {
    $cs   = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
    $bb   = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
    $os   = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $cpu  = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $reg  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $gab  = Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue | Select-Object -First 1
    # Tipos de gabinete de notebook/portátil (SMBIOS): 8,9,10,11,12,14,18,21,30,31,32
    $portatil = [bool](@($gab.ChassisTypes) | Where-Object { $_ -in 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32 })

    $info = [pscustomobject]@{
        Computador      = $env:COMPUTERNAME
        Fabricante      = ("" + $cs.Manufacturer).Trim()
        Modelo          = ("" + $cs.Model).Trim()
        PlacaFabricante = ("" + $bb.Manufacturer).Trim()
        PlacaModelo     = ("" + $bb.Product).Trim()
        PlacaVersao     = ("" + $bb.Version).Trim()
        Serial          = ("" + $bios.SerialNumber).Trim()
        BiosFabricante  = ("" + $bios.Manufacturer).Trim()
        BiosVersao      = ("" + $bios.SMBIOSBIOSVersion).Trim()
        BiosData        = $bios.ReleaseDate
        Windows         = ("{0} {1} (build {2})" -f $os.Caption, $reg.DisplayVersion, $os.BuildNumber).Trim()
        Processador     = ("" + $cpu.Name).Trim()
        MemoriaGB       = if ($cs.TotalPhysicalMemory) { [math]::Round($cs.TotalPhysicalMemory / 1GB) } else { 0 }
        Sku             = ("" + $cs.SystemSKUNumber).Trim()
        Portatil        = $portatil
        Build           = [int]$os.BuildNumber
        VersaoWindows   = ("" + $reg.DisplayVersion).Trim()
        Marca           = ''
        LinkSuporte     = ''
    }
    $info.Marca       = Get-MarcaPC -Sistema $info
    $info.LinkSuporte = Get-LinkSuporte -Sistema $info
    return $info
}

# Fabricante "de verdade" do PC (em PCs montados o campo vem como "To Be Filled By O.E.M.").
function Get-FabricanteModelo {
    param($Sistema)
    $fab = $Sistema.Fabricante; $mod = $Sistema.Modelo
    if ($fab -match 'To Be Filled|System manufacturer|System Product|Default string|O\.E\.M|^\s*$') {
        $fab = $Sistema.PlacaFabricante; $mod = $Sistema.PlacaModelo
    }
    return @($fab, $mod)
}

# Marca normalizada do PC (notebook/desktop de marca) ou da placa-mãe (PC montado).
function Get-MarcaPC {
    param($Sistema)
    $fab, $mod = Get-FabricanteModelo -Sistema $Sistema
    switch -Regex ($fab) {
        'Dell'                      { return 'Dell' }
        'Lenovo'                    { return 'Lenovo' }
        '^HP|Hewlett'               { return 'HP' }
        'ASUSTeK|^ASUS'             { return 'ASUS' }
        'Micro-Star|^MSI'           { return 'MSI' }
        'Gigabyte'                  { return 'Gigabyte' }
        'ASRock'                    { return 'ASRock' }
        'Acer'                      { return 'Acer' }
        'Samsung'                   { return 'Samsung' }
        'Positivo'                  { return 'Positivo' }
        'Microsoft'                 { return 'Microsoft' }
    }
    return $fab
}

function Get-LinkSuporte {
    param($Sistema)
    $fab, $mod = Get-FabricanteModelo -Sistema $Sistema
    $mod = ($mod -replace '\(MS-\w+\)', '').Trim()
    switch ($Sistema.Marca) {
        'MSI' {
            if (-not $Sistema.Portatil -and $mod) { return 'https://www.msi.com/Motherboard/' + (($mod -replace '[^A-Za-z0-9]+', '-').Trim('-')) + '/support' }
            return 'https://www.msi.com/search/' + [uri]::EscapeDataString($mod)
        }
        'Gigabyte' { return 'https://www.gigabyte.com/Search?kw=' + [uri]::EscapeDataString($mod) }
        'ASUS'     { return 'https://www.asus.com/br/searchresult?searchType=support&searchKey=' + [uri]::EscapeDataString($Sistema.PlacaModelo) }
        'Acer'     { return 'https://www.acer.com/br-pt/support/drivers-and-manuals' }
        'Samsung'  { return 'https://www.samsung.com/br/support/' }
        'Positivo' { return 'https://www.meupositivo.com.br/suporte/' }
    }
    $serialOk = $Sistema.Serial -and $Sistema.Serial -notmatch 'To Be Filled|Default|O\.E\.M|^0+$|System Serial'
    if ($fab -match 'Dell' -and $serialOk) {
        return "https://www.dell.com/support/home/pt-br/product-support/servicetag/$($Sistema.Serial)/drivers"
    }
    if ($fab -match 'Lenovo') { return 'https://pcsupport.lenovo.com/br/pt/' }
    if ($fab -match 'HP|Hewlett') { return 'https://support.hp.com/br-pt/drivers' }
    $busca = [uri]::EscapeDataString(("{0} {1} drivers download" -f $fab, $mod).Trim())
    return "https://www.google.com/search?q=$busca"
}

# Encurta o Hardware ID para a busca no catálogo (ex.: PCI\VEN_8086&DEV_A0F0).
function Get-IdCurto {
    param([string]$HardwareId)
    if (-not $HardwareId) { return '' }
    $padroes = @(
        '^(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4})',
        '^(USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})',
        '^(HDAUDIO\\FUNC_[0-9A-F]{2}&VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4})',
        '^(INTELAUDIO\\FUNC_[0-9A-F]{2}&VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4})'
    )
    foreach ($p in $padroes) {
        $m = [regex]::Match($HardwareId, $p, 'IgnoreCase')
        if ($m.Success) { return $m.Groups[1].Value }
    }
    return $HardwareId
}

function Get-LinkCatalogo {
    param([string]$HardwareId)
    $id = Get-IdCurto -HardwareId $HardwareId
    if (-not $id) { return '' }
    return 'https://www.catalog.update.microsoft.com/Search.aspx?q=' + [uri]::EscapeDataString($id)
}

function Get-Marca {
    param([string[]]$Ids, [string]$Fabricante)
    $texto = (@($Ids) -join ' ') + ' ' + $Fabricante
    if ($texto -match 'VEN_8086|VID_8087|VID_8086|Intel') { return 'Intel' }
    if ($texto -match 'VEN_10DE|NVIDIA') { return 'NVIDIA' }
    if ($texto -match 'VEN_1002|VEN_1022|Advanced Micro Devices|\bAMD\b|\bATI\b') { return 'AMD' }
    if ($texto -match 'VEN_10EC|VID_0BDA|Realtek') { return 'Realtek' }
    if ($texto -match 'VEN_14C3|VID_0E8D|MediaTek') { return 'MediaTek' }
    if ($texto -match 'VEN_168C|VEN_17CB|Qualcomm|Atheros|Killer') { return 'Qualcomm' }
    if ($texto -match 'VEN_14E4|Broadcom') { return 'Broadcom' }
    return $Fabricante
}

function Get-LinkFabricante {
    param($Item, $Sistema)
    if ($Item.Categoria -eq 'BIOS / Firmware') { return $Sistema.LinkSuporte }
    switch ($Item.Marca) {
        'Intel'  { return $LinkIntel }
        'AMD'    { return $LinkAmd }
        'NVIDIA' { return $LinkNvidia }
    }
    # Realtek, MediaTek, Qualcomm etc.: o pacote certo costuma ser o do fabricante do PC.
    return $Sistema.LinkSuporte
}

function Get-Categoria {
    param($Driver, $Nic)
    $classe   = ("" + $Driver.DeviceClass).ToUpperInvariant()
    $id       = "" + $Driver.DeviceID
    $nome     = "" + $Driver.DeviceName
    $provedor = "" + $Driver.DriverProviderName

    switch ($classe) {
        'DISPLAY' {
            if ($id -match '^(PCI|ACPI)\\') { return 'Vídeo' }
            return $null
        }
        'MEDIA' {
            if ($id -match '^(HDAUDIO|INTELAUDIO|PCI|ACPI|USB)\\') { return 'Áudio' }
            return $null
        }
        'NET' {
            if ($id -notmatch '^(PCI|USB|SDIO|ACPI)\\') { return $null }   # adaptadores virtuais
            if ($nome -match 'Bluetooth') { return $null }                   # rede pessoal BT
            if ($Nic -and (($Nic.NdisPhysicalMedium -eq 9) -or ("" + $Nic.PhysicalMediaType -match '802\.11'))) { return 'Wi-Fi' }
            if ($nome -match 'Wi-?Fi|Wireless|WLAN|802\.11') { return 'Wi-Fi' }
            return 'Rede Ethernet'
        }
        'BLUETOOTH' {
            if ($id -match '^(USB|PCI|SDIO|ACPI)\\') { return 'Bluetooth' }  # só o rádio, não os periféricos
            return $null
        }
        'FIRMWARE' { return 'BIOS / Firmware' }
        'SYSTEM' {
            if ($id -match '^PCI\\') { return 'Chipset' }
            if ($id -match '^ACPI\\' -and $provedor -notmatch '^Microsoft') { return 'Chipset' }
            return $null
        }
        'HDC'         { if ($id -match '^PCI\\') { return 'Armazenamento' }; return $null }
        'SCSIADAPTER' { if ($id -match '^PCI\\') { return 'Armazenamento' }; return $null }
        'USB'         { if ($id -match '^PCI\\') { return 'USB' }; return $null }
    }
    return $null
}

function New-Linha {
    param([string]$Categoria, [string]$Dispositivo)
    [pscustomobject]@{
        Ordem             = $(if ($OrdemCategorias.ContainsKey($Categoria)) { $OrdemCategorias[$Categoria] } else { 10 })
        Categoria         = $Categoria
        Dispositivo       = $Dispositivo
        Fabricante        = ''
        Marca             = ''
        Provedor          = ''
        VersaoInstalada   = ''
        DataInstalada     = $null
        VersaoDisponivel  = ''
        DataDisponivel    = $null
        Status            = ''
        Nivel             = ''
        Observacao        = ''
        HardwareId        = ''
        Ids               = @()
        Inf               = ''
        CodigoErro        = 0
        Tipo              = 'driver'
        UpdateId          = ''
        TituloAtualizacao = ''
        TamanhoMB         = ''
        LinkCatalogo      = ''
        LinkFabricante    = ''
        Fonte             = ''
        VersaoFabricante  = ''
        DataFabricante    = $null
        FonteFabricante   = ''
        LinkDownload      = ''
    }
}

function Get-Inventario {
    param($Sistema)

    $entidades = @{}
    foreach ($e in @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue)) {
        if ($e.PNPDeviceID) { $entidades[$e.PNPDeviceID] = $e }
    }
    $nics = @{}
    try {
        foreach ($n in @(Get-NetAdapter -Physical -ErrorAction Stop)) {
            if ($n.PnPDeviceID) { $nics[$n.PnPDeviceID] = $n }
        }
    } catch { }

    $itens  = New-Object System.Collections.Generic.List[object]
    $vistos = @{}

    # --- BIOS ---------------------------------------------------------------
    $bios = New-Linha -Categoria 'BIOS / Firmware' -Dispositivo ("BIOS / UEFI ({0})" -f $Sistema.BiosFabricante)
    $bios.Tipo            = 'bios'
    $bios.Fabricante      = $Sistema.BiosFabricante
    $bios.Marca           = $Sistema.BiosFabricante
    $bios.VersaoInstalada = $Sistema.BiosVersao
    $bios.DataInstalada   = $Sistema.BiosData
    $fab, $mod = Get-FabricanteModelo -Sistema $Sistema
    $bios.Observacao      = "Placa: $($Sistema.PlacaFabricante) $($Sistema.PlacaModelo). PC: $fab $mod."
    $itens.Add($bios)

    # --- Drivers instalados ---------------------------------------------------
    foreach ($d in @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue)) {
        if (-not $d.DeviceID) { continue }
        $nic = $null; if ($nics.ContainsKey($d.DeviceID)) { $nic = $nics[$d.DeviceID] }
        $cat = Get-Categoria -Driver $d -Nic $nic
        if (-not $cat) { continue }
        if ($vistos.ContainsKey($d.DeviceID)) { continue }
        $vistos[$d.DeviceID] = $true

        $ent = $null; if ($entidades.ContainsKey($d.DeviceID)) { $ent = $entidades[$d.DeviceID] }
        $ids = @()
        if ($ent) { $ids += @($ent.HardwareID); $ids += @($ent.CompatibleID) }
        if ($d.HardWareID) { $ids += $d.HardWareID }
        $ids = @($ids | Where-Object { $_ } | Select-Object -Unique)

        $nome = if ($d.DeviceName) { $d.DeviceName } elseif ($ent) { $ent.Name } else { $d.DeviceID }
        $l = New-Linha -Categoria $cat -Dispositivo $nome
        $l.Fabricante      = "" + $d.Manufacturer
        $l.Provedor        = "" + $d.DriverProviderName
        $l.VersaoInstalada = "" + $d.DriverVersion
        $l.DataInstalada   = $d.DriverDate
        $l.Ids             = $ids
        $l.HardwareId      = $(if ($ids.Count) { $ids[0] } else { $d.DeviceID })
        $l.Inf             = "" + $d.InfName
        if ($ent) { $l.CodigoErro = [int]$ent.ConfigManagerErrorCode }
        $l.Marca           = Get-Marca -Ids $ids -Fabricante $l.Fabricante
        $itens.Add($l)
    }

    # --- Dispositivos sem driver (código 28) ou com erro --------------------------
    foreach ($e in $entidades.Values) {
        if ($vistos.ContainsKey($e.PNPDeviceID)) { continue }
        if ($e.PNPDeviceID -match '^(ROOT|SWD|SW)\\') { continue }
        $codigo = [int]$e.ConfigManagerErrorCode
        if ($codigo -notin 1, 28) { continue }
        $vistos[$e.PNPDeviceID] = $true
        $ids = @(@($e.HardwareID) + @($e.CompatibleID) | Where-Object { $_ } | Select-Object -Unique)
        $nome = if ($e.Name) { $e.Name } else { 'Dispositivo desconhecido' }
        $l = New-Linha -Categoria 'Sem driver' -Dispositivo $nome
        $l.Fabricante = "" + $e.Manufacturer
        $l.Ids        = $ids
        $l.HardwareId = $(if ($ids.Count) { $ids[0] } else { $e.PNPDeviceID })
        $l.CodigoErro = $codigo
        $l.Marca      = Get-Marca -Ids $ids -Fabricante $l.Fabricante
        $itens.Add($l)
    }

    return $itens
}

function Get-AtualizacoesWU {
    $sessao = New-Object -ComObject Microsoft.Update.Session
    $sessao.ClientApplicationID = 'BuscaDriverOD'
    $busca = $sessao.CreateUpdateSearcher()
    $busca.ServerSelection = 2      # ssWindowsUpdate: consulta a Microsoft mesmo com WSUS configurado
    $busca.Online = $true
    $resultado = $busca.Search("IsInstalled=0 and Type='Driver'")

    $lista = New-Object System.Collections.Generic.List[object]
    foreach ($u in $resultado.Updates) {
        $versao = ''
        $ms = [regex]::Matches("" + $u.Title, '\d+(\.\d+){1,}')
        if ($ms.Count) { $versao = $ms[$ms.Count - 1].Value }
        $lista.Add([pscustomobject]@{
            UpdateId   = "" + $u.Identity.UpdateID
            Titulo     = "" + $u.Title
            Classe     = "" + $u.DriverClass
            HardwareId = "" + $u.DriverHardwareID
            Modelo     = "" + $u.DriverModel
            Fabricante = "" + $u.DriverManufacturer
            Provedor   = "" + $u.DriverProvider
            Data       = $u.DriverVerDate
            Versao     = $versao
            TamanhoMB  = [math]::Round(($u.MaxDownloadSize / 1MB), 1)
            Opcional   = [bool]$u.BrowseOnly
            Link       = "" + $u.SupportUrl
        })
    }
    return $lista
}

function Get-CategoriaPorClasse {
    param([string]$Classe, [string]$Modelo)
    switch -Regex ($Classe) {
        '^Display$'                       { return 'Vídeo' }
        '^(Media|AudioProcessingObject)$' { return 'Áudio' }
        '^Net$' { if ($Modelo -match 'Wi-?Fi|Wireless|WLAN|802\.11') { return 'Wi-Fi' }; return 'Rede Ethernet' }
        '^Bluetooth$'                     { return 'Bluetooth' }
        '^System$'                        { return 'Chipset' }
        '^Firmware$'                      { return 'BIOS / Firmware' }
        '^(HDC|SCSIAdapter)$'             { return 'Armazenamento' }
        '^USB$'                           { return 'USB' }
    }
    return 'Outros'
}

function Merge-Atualizacoes {
    param($Itens, $Atualizacoes, [bool]$Verificado, $Sistema)

    # Índice Hardware ID -> atualizações
    $indice = @{}
    foreach ($u in $Atualizacoes) {
        if (-not $u.HardwareId) { continue }
        $k = $u.HardwareId.ToUpperInvariant()
        if (-not $indice.ContainsKey($k)) { $indice[$k] = New-Object System.Collections.Generic.List[object] }
        $indice[$k].Add($u)
    }
    $usadas = @{}
    $limiteAntigo = (Get-Date).AddYears(-3)

    foreach ($i in $Itens) {
        # Procura do ID mais específico para o mais genérico (mesma ordem que o Windows usa).
        $melhor = $null
        foreach ($h in $i.Ids) {
            $k = ("" + $h).ToUpperInvariant()
            if ($indice.ContainsKey($k)) {
                $melhor = $indice[$k] |
                    Sort-Object @{ Expression = { $_.Classe -notmatch '^(Extension|SoftwareComponent)$' }; Descending = $true },
                                @{ Expression = { $_.Data }; Descending = $true } |
                    Select-Object -First 1
                break
            }
        }

        $i.LinkCatalogo   = Get-LinkCatalogo -HardwareId $i.HardwareId
        $i.LinkFabricante = Get-LinkFabricante -Item $i -Sistema $Sistema
        $obs = New-Object System.Collections.Generic.List[string]

        if ($melhor) {
            $usadas[$melhor.UpdateId] = $true
            $i.Status            = 'Atualização disponível'
            $i.Nivel             = 'update'
            $i.VersaoDisponivel  = $melhor.Versao
            $i.DataDisponivel    = $melhor.Data
            $i.UpdateId          = $melhor.UpdateId
            $i.TituloAtualizacao = $melhor.Titulo
            $i.TamanhoMB         = "$($melhor.TamanhoMB) MB"
            $i.Fonte             = 'Windows Update'
            $obs.Add("Windows Update: $($melhor.Titulo)")
            if ($melhor.Opcional) { $obs.Add('Atualização opcional.') }
            if ($melhor.Data -and $i.DataInstalada -and ([datetime]$melhor.Data -le [datetime]$i.DataInstalada)) {
                $obs.Add('A data não é mais nova que a instalada, mas o Windows classifica este driver como mais adequado.')
            }
            if ($i.Categoria -eq 'Sem driver') { $obs.Insert(0, 'Dispositivo sem driver: o Windows Update tem um.') }
        }
        elseif ($i.Categoria -eq 'Sem driver') {
            $i.Status = 'Sem driver'
            $i.Nivel  = 'falta'
            $obs.Add("Código de erro $($i.CodigoErro). Procure pelo Hardware ID no catálogo ou no site do fabricante.")
        }
        elseif ($i.Tipo -eq 'bios') {
            $i.Status = 'Confira no fabricante'
            $i.Nivel  = 'info'
            $obs.Add('O Windows Update raramente traz BIOS. Clique em "BIOS no site" (ou dê dois cliques nesta linha) para conferir na página do fabricante.')
        }
        elseif ($i.CodigoErro -ne 0) {
            $i.Status = 'Com erro'
            $i.Nivel  = 'falta'
            $obs.Add("O dispositivo está com o código de erro $($i.CodigoErro) no Gerenciador de Dispositivos.")
        }
        elseif (-not $Verificado) {
            $i.Status = 'Não verificado'
            $i.Nivel  = 'info'
        }
        elseif ($i.Provedor -match '^Microsoft' -and $i.Categoria -in 'Vídeo', 'Áudio', 'Wi-Fi', 'Bluetooth', 'Rede Ethernet') {
            $i.Status = 'Driver genérico'
            $i.Nivel  = 'generico'
            $obs.Add('Driver padrão da Microsoft. O driver do fabricante costuma ser mais completo e mais novo.')
        }
        else {
            $i.Status = 'Em dia'
            $i.Nivel  = 'ok'
            $obs.Add('Nenhuma versão mais nova no Windows Update.')
        }

        if ($i.Nivel -eq 'ok' -and $i.DataInstalada -and ([datetime]$i.DataInstalada -lt $limiteAntigo)) {
            $obs.Add('Driver com mais de 3 anos: vale conferir o site do fabricante.')
        }
        $i.Observacao = (@($i.Observacao) + $obs | Where-Object { $_ }) -join ' '
    }

    # Atualizações que não casaram com nenhum dispositivo listado (ex.: classes que o inventário ignora).
    $extras = New-Object System.Collections.Generic.List[object]
    foreach ($u in $Atualizacoes) {
        if ($usadas.ContainsKey($u.UpdateId)) { continue }
        $cat = Get-CategoriaPorClasse -Classe $u.Classe -Modelo $u.Modelo
        $l = New-Linha -Categoria $cat -Dispositivo $(if ($u.Modelo) { $u.Modelo } else { $u.Titulo })
        $l.Fabricante        = $u.Fabricante
        $l.Provedor          = $u.Provedor
        $l.Marca             = Get-Marca -Ids @($u.HardwareId) -Fabricante $u.Fabricante
        $l.HardwareId        = $u.HardwareId
        $l.Ids               = @($u.HardwareId)
        $l.Status            = 'Atualização disponível'
        $l.Nivel             = 'update'
        $l.VersaoDisponivel  = $u.Versao
        $l.DataDisponivel    = $u.Data
        $l.UpdateId          = $u.UpdateId
        $l.TituloAtualizacao = $u.Titulo
        $l.TamanhoMB         = "$($u.TamanhoMB) MB"
        $l.Fonte             = 'Windows Update'
        $l.LinkCatalogo      = Get-LinkCatalogo -HardwareId $u.HardwareId
        $l.LinkFabricante    = Get-LinkFabricante -Item $l -Sistema $Sistema
        $l.Observacao        = "Windows Update: $($u.Titulo)" + $(if ($u.Opcional) { ' Atualização opcional.' } else { '' })
        $extras.Add($l)
    }
    return $extras
}

function Invoke-Varredura {
    param([bool]$Online = $true)

    Set-Progresso 'Lendo as informações do sistema...'
    $sistema = Get-InfoSistema

    Set-Progresso 'Identificando o hardware e os drivers instalados...'
    $itens = New-Object System.Collections.Generic.List[object]
    foreach ($x in @(Get-Inventario -Sistema $sistema)) { $itens.Add($x) }

    $erro = $null
    $atualizacoes = @()
    if ($Online) {
        Set-Progresso 'Consultando o Windows Update (pode levar alguns minutos)...'
        try {
            $atualizacoes = @(Get-AtualizacoesWU)
        } catch {
            $erro = "Não foi possível consultar o Windows Update: $($_.Exception.Message)"
        }
    }

    Set-Progresso 'Comparando versões...'
    $extras = Merge-Atualizacoes -Itens $itens -Atualizacoes $atualizacoes -Verificado ($Online -and -not $erro) -Sistema $sistema
    foreach ($x in @($extras | Where-Object { $_ })) { $itens.Add($x) }

    # Sites e catálogos dos fabricantes (lib\Fontes.ps1)
    $fontes = @()
    if ($Online) {
        $consulta = Get-AchadosFabricantes -Sistema $sistema -Itens $itens
        $fontes = @($consulta.Fontes)
        Merge-Fabricantes -Itens $itens -Achados @($consulta.Achados) -Sistema $sistema
    }

    $ordenados = @($itens | Sort-Object Ordem, Categoria, Dispositivo)
    return [pscustomobject]@{
        Sistema      = $sistema
        Itens        = $ordenados
        ErroWU       = $erro
        Online       = $Online
        Data         = Get-Date
        TotalWU      = $atualizacoes.Count
        Fontes       = $fontes
        VersaoScript = $Script:Versao
    }
}

function Install-AtualizacoesWU {
    param([string[]]$Ids)
    Set-Progresso 'Localizando as atualizações no Windows Update...'
    $sessao = New-Object -ComObject Microsoft.Update.Session
    $sessao.ClientApplicationID = 'BuscaDriverOD'
    $busca = $sessao.CreateUpdateSearcher()
    $busca.ServerSelection = 2
    $resultado = $busca.Search("IsInstalled=0 and Type='Driver'")

    $colecao = New-Object -ComObject Microsoft.Update.UpdateColl
    $saida = New-Object System.Collections.Generic.List[object]
    foreach ($u in $resultado.Updates) {
        if ($Ids -notcontains $u.Identity.UpdateID) { continue }
        if (-not $u.EulaAccepted) {
            $saida.Add([pscustomobject]@{ Titulo = $u.Title; Resultado = 'Ignorada: exige aceitar termos de licença (instale pelo Windows Update)' })
            continue
        }
        [void]$colecao.Add($u)
    }
    if ($colecao.Count -eq 0) { return [pscustomobject]@{ Itens = $saida; Reiniciar = $false } }

    Set-Progresso ("Baixando {0} driver(s)..." -f $colecao.Count)
    $baixador = $sessao.CreateUpdateDownloader()
    $baixador.Updates = $colecao
    [void]$baixador.Download()

    Set-Progresso ("Instalando {0} driver(s)..." -f $colecao.Count)
    $instalador = $sessao.CreateUpdateInstaller()
    $instalador.Updates = $colecao
    $r = $instalador.Install()

    $textos = @{ 0 = 'Não iniciada'; 1 = 'Em andamento'; 2 = 'Instalada'; 3 = 'Instalada com avisos'; 4 = 'Falhou'; 5 = 'Cancelada' }
    for ($n = 0; $n -lt $colecao.Count; $n++) {
        $codigo = $r.GetUpdateResult($n).ResultCode
        $saida.Add([pscustomobject]@{ Titulo = $colecao.Item($n).Title; Resultado = $textos[[int]$codigo] })
    }
    return [pscustomobject]@{ Itens = $saida; Reiniciar = [bool]$r.RebootRequired }
}
