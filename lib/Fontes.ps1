# BuscaDriverOD - conectores dos fabricantes.
#
# Cada conector devolve "achados": a versão mais nova que o fabricante publica para um
# dispositivo (casando pelo Hardware ID) ou para a BIOS. Merge-Fabricantes compara com o
# que está instalado.
#
#   NVIDIA  API do GeForce Experience, por ID do dispositivo         (placas NVIDIA)
#   AMD     página oficial de drivers (versão do Adrenalin)           (placas/APUs AMD)
#   Dell    catálogo do Dell Command Update (downloads.dell.com)      (Dell)
#   HP      referência do HP Image Assistant (hpia.hpcloud.hp.com)    (HP)
#   Lenovo  catálogo do Lenovo System Update (download.lenovo.com)    (ThinkPad/ThinkCentre/ThinkStation)
#   ASUS    API do site de suporte (asus.com/support/api)             (placas-mãe e notebooks ASUS)
#
# MSI, Gigabyte e ASRock bloqueiam consultas automáticas (proteção anti-robô): para eles o
# programa só monta o link da página de suporte.

$Script:PastaCache = Join-Path $env:LOCALAPPDATA 'BuscaDriverOD\cache'

# ------------------------------------------------------------------------------------
#  Utilitários: rede, cache, cab, XML, versões e datas
# ------------------------------------------------------------------------------------
function Initialize-Rede {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { }
    if (-not (Test-Path $Script:PastaCache)) { New-Item -ItemType Directory -Path $Script:PastaCache -Force | Out-Null }
}

function Get-Json {
    param([string]$Url, [int]$Timeout = 30)
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $Timeout -ErrorAction Stop
    $texto = $r.Content
    if ($texto -is [byte[]]) { $texto = [Text.Encoding]::UTF8.GetString($texto) }
    return ($texto | ConvertFrom-Json)
}

function Get-Texto {
    param([string]$Url, [int]$Timeout = 30)
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $Timeout -ErrorAction Stop
    $texto = $r.Content
    if ($texto -is [byte[]]) { $texto = [Text.Encoding]::UTF8.GetString($texto) }
    return $texto
}

# Baixa para o cache (reaproveita se tiver menos de $Horas).
function Get-ArquivoCache {
    param([string]$Url, [string]$Nome, [double]$Horas = 24)
    $destino = Join-Path $Script:PastaCache $Nome
    if ((Test-Path $destino) -and (((Get-Date) - (Get-Item $destino).LastWriteTime).TotalHours -lt $Horas)) { return $destino }
    $tmp = "$destino.tmp"
    Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 90 -OutFile $tmp -ErrorAction Stop
    Move-Item -Path $tmp -Destination $destino -Force
    return $destino
}

# Extrai um .cab com o expand.exe do Windows e devolve o primeiro XML.
function Expand-Cab {
    param([string]$Cab)
    $pasta = Join-Path $Script:PastaCache ([IO.Path]::GetFileNameWithoutExtension($Cab) + '_xml')
    $xml = Get-ChildItem -Path $pasta -Filter *.xml -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($xml -and $xml.LastWriteTime -ge (Get-Item $Cab).LastWriteTime) { return $xml.FullName }
    if (Test-Path $pasta) { Remove-Item $pasta -Recurse -Force }
    New-Item -ItemType Directory -Path $pasta -Force | Out-Null
    & "$env:SystemRoot\System32\expand.exe" $Cab "-F:*" $pasta | Out-Null
    $xml = Get-ChildItem -Path $pasta -Filter *.xml | Select-Object -First 1
    if (-not $xml) { throw "Não consegui extrair $([IO.Path]::GetFileName($Cab))." }
    return $xml.FullName
}

function Read-Xml {
    param([string]$Caminho)
    $doc = New-Object System.Xml.XmlDocument
    $doc.XmlResolver = $null
    $doc.Load($Caminho)
    return , $doc   # a vírgula impede o PowerShell de "desenrolar" o documento
}

function Get-Txt {
    param($No, [string]$Caminho)
    if (-not $No) { return '' }
    $e = $No.SelectSingleNode($Caminho)
    if ($e) { return $e.InnerText.Trim() }
    return ''
}

function Add-Https {
    param([string]$Url)
    if (-not $Url) { return '' }
    if ($Url -match '^https?://') { return $Url }
    return 'https://' + $Url
}

function Get-PartesVersao {
    param([string]$Versao)
    $partes = New-Object System.Collections.Generic.List[long]
    foreach ($m in [regex]::Matches("$Versao", '\d+')) {
        $n = 0L
        if ([long]::TryParse($m.Value, [ref]$n)) { $partes.Add($n) }
    }
    return , $partes.ToArray()
}

# 1 se A > B, -1 se A < B, 0 se iguais.
function Compare-Versao {
    param([string]$A, [string]$B)
    $pa = Get-PartesVersao $A; $pb = Get-PartesVersao $B
    $n = [math]::Max($pa.Count, $pb.Count)
    for ($k = 0; $k -lt $n; $k++) {
        $x = 0L; if ($k -lt $pa.Count) { $x = $pa[$k] }
        $y = 0L; if ($k -lt $pb.Count) { $y = $pb[$k] }
        if ($x -gt $y) { return 1 }
        if ($x -lt $y) { return -1 }
    }
    return 0
}

# Duas versões só são comparáveis se seguem a mesma numeração
# (mesma quantidade de partes e, havendo mais de uma, mesmo primeiro número).
function Test-Comparavel {
    param([string]$A, [string]$B)
    $pa = Get-PartesVersao $A; $pb = Get-PartesVersao $B
    if ($pa.Count -eq 0 -or $pb.Count -eq 0) { return $false }
    if ($pa.Count -ne $pb.Count) { return $false }
    if ($pa.Count -eq 1) { return $true }
    return ($pa[0] -eq $pb[0])
}

function ConvertTo-Data {
    param($Texto)
    if (-not $Texto) { return $null }
    if ($Texto -is [datetime]) { return $Texto }
    $t = ("" + $Texto).Trim()
    if ($t -match '^(\d{4}-\d{2}-\d{2})T') { $t = $Matches[1] }
    $cultura = [Globalization.CultureInfo]::InvariantCulture
    $formatos = [string[]]@('yyyy-MM-dd', 'yyyy/MM/dd', 'MM/dd/yyyy', 'M/d/yyyy', 'MMMM d, yyyy', 'MMMM dd, yyyy', 'MMMM d,yyyy', 'MMMM dd,yyyy', 'yyyyMMdd', 'yyMMdd')
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact($t, $formatos, $cultura, [Globalization.DateTimeStyles]::AssumeLocal, [ref]$d)) { return $d }
    if ([datetime]::TryParse($t, $cultura, [Globalization.DateTimeStyles]::AssumeLocal, [ref]$d)) { return $d }
    return $null
}

function New-Achado {
    param(
        [string]$Fonte,
        [string]$Tipo = 'driver',
        [string[]]$Ids = @(),
        [string]$Categoria = '',
        [string]$Marca = '',
        [string]$Nome = '',
        [string]$Versao = '',
        $Data = $null,
        [string]$Link = '',
        [string]$Pagina = '',
        [string]$VersaoComparavel = '',      # quando a versão exibida não é a usada na comparação
        [string]$InstaladaComparavel = '',   # versão instalada já convertida para a numeração do fabricante
        [string]$Comparador = ''             # 'bios' = compara letras também (F20a, AH1...)
    )
    [pscustomobject]@{
        Fonte               = $Fonte
        Tipo                = $Tipo
        Ids                 = @($Ids | Where-Object { $_ } | ForEach-Object { $_.Trim().TrimEnd('*').ToUpperInvariant() })
        Categoria           = $Categoria
        Marca               = $Marca
        Nome                = $Nome
        Versao              = $Versao
        Data                = ConvertTo-Data $Data
        Link                = $Link
        Pagina              = $Pagina
        VersaoComparavel    = $VersaoComparavel
        InstaladaComparavel = $InstaladaComparavel
        Comparador          = $Comparador
    }
}

# Categoria a partir de um nome de pacote/grupo ("Realtek Audio Driver", "LAN", "Wireless"...).
function Get-CategoriaPorNome {
    param([string]$Texto)
    switch -Regex ($Texto) {
        'Bluetooth'                                  { return 'Bluetooth' }
        'Wireless|WLAN|Wi-?Fi|802\.11'               { return 'Wi-Fi' }
        'LAN|Ethernet|Network'                       { return 'Rede Ethernet' }
        'Audio|Sound|Áudio'                          { return 'Áudio' }
        'VGA|Graphic|Video|Display'                  { return 'Vídeo' }
        'Chipset|Serial IO|Management Engine|\bME\b' { return 'Chipset' }
        'SATA|RAID|Storage|NVMe|Rapid Storage'       { return 'Armazenamento' }
        'USB|Thunderbolt'                            { return 'USB' }
    }
    return ''
}

# ------------------------------------------------------------------------------------
#  NVIDIA
# ------------------------------------------------------------------------------------
# Versão do Windows (ex.: 32.0.15.6636) -> versão NVIDIA (566.36).
function ConvertTo-VersaoNvidia {
    param([string]$Versao)
    $p = "$Versao".Split('.')
    if ($p.Count -lt 4) { return '' }
    $digitos = ($p[2] + $p[3].PadLeft(4, '0'))
    if ($digitos.Length -lt 5) { return '' }
    $digitos = $digitos.Substring($digitos.Length - 5)
    return ('{0}.{1}' -f [int]$digitos.Substring(0, 3), $digitos.Substring(3))
}

function Get-AchadosNVIDIA {
    param($Sistema, $Itens)
    $vistos = @{}
    foreach ($g in @($Itens | Where-Object { $_.Categoria -eq 'Vídeo' -and $_.Marca -eq 'NVIDIA' })) {
        $m = [regex]::Match(($g.Ids -join ' '), 'VEN_10DE&DEV_([0-9A-F]{4})', 'IgnoreCase')
        if (-not $m.Success) { continue }
        $dev = $m.Groups[1].Value.ToUpperInvariant()
        if ($vistos.ContainsKey($dev)) { continue }
        $vistos[$dev] = $true

        $notebook = if ($Sistema.Portatil) { '1' } else { '0' }
        $consulta = '{"dIDa":["' + $dev + '_10DE"],"osC":"10.0","osB":"' + $Sistema.Build + '","is6":"1","lg":"1033","iLp":"' + $notebook +
                    '","prvMd":"0","gcV":"3.28.0.417","gIsB":"0","dch":"1","upCRD":"0","isCRD":"0"}'
        $url = 'https://gfwsl.geforce.com/nvidia_web_services/controller.gfeclientcontent.NG.php/com.nvidia.services.GFEClientContent_NG.getDispDrvrByDevid/' +
               [uri]::EscapeDataString($consulta)
        $r = Get-Json $url
        $a = $r.DriverAttributes
        if (-not $a -or -not $a.Version) { continue }
        $link = if ($a.DownloadURLAdmin) { $a.DownloadURLAdmin } else { $a.DownloadURL }
        New-Achado -Fonte 'NVIDIA' -Ids @("PCI\VEN_10DE&DEV_$dev") -Categoria 'Vídeo' -Marca 'NVIDIA' `
            -Nome ("{0} {1}" -f $a.Name, $a.Version) -Versao $a.Version -Data $a.ReleaseDateTime `
            -Link $link -Pagina $a.DetailsURL -InstaladaComparavel (ConvertTo-VersaoNvidia $g.VersaoInstalada)
    }
}

# ------------------------------------------------------------------------------------
#  AMD
# ------------------------------------------------------------------------------------
function Get-AchadosAMD {
    param($Sistema, $Itens)
    $html = Get-Texto 'https://www.amd.com/en/support/download/drivers.html'
    $m = [regex]::Match($html, 'https://[^"''\s<>]*amd-software-adrenalin-edition-(\d+\.\d+\.\d+)-minimalsetup-(\d{6})[^"''\s<>]*\.exe', 'IgnoreCase')
    if (-not $m.Success) { throw 'Não encontrei a versão do Adrenalin na página da AMD.' }
    $versao = $m.Groups[1].Value

    # O Adrenalin grava a própria versão no registro; o driver no Windows usa outra numeração.
    $instalada = ''
    $reg = Get-ItemProperty 'HKLM:\SOFTWARE\AMD\CN' -ErrorAction SilentlyContinue
    foreach ($campo in 'RadeonSoftwareVersion', 'DriverVersion') {
        if ($reg -and $reg.$campo -and ("" + $reg.$campo) -match '^\d{2}\.\d+\.\d+') { $instalada = $Matches[0]; break }
    }
    New-Achado -Fonte 'AMD' -Categoria 'Vídeo' -Marca 'AMD' -Nome "AMD Software: Adrenalin Edition $versao" -Versao $versao `
        -Data $m.Groups[2].Value -Link 'https://www.amd.com/pt/support/download/drivers.html' `
        -Pagina 'https://www.amd.com/pt/support/download/drivers.html' -InstaladaComparavel $instalada
}

# ------------------------------------------------------------------------------------
#  Dell (catálogo do Dell Command Update)
# ------------------------------------------------------------------------------------
function Get-CategoriaDell {
    param([string]$Codigo, [string]$Nome)
    switch ($Codigo) {
        'AU' { return 'Áudio' }
        'VI' { return 'Vídeo' }
        'CS' { return 'Chipset' }
        'NI' { $c = Get-CategoriaPorNome $Nome; if ($c -in 'Wi-Fi', 'Bluetooth') { return $c }; return 'Rede Ethernet' }
        'SF' { return 'Armazenamento' }
    }
    return (Get-CategoriaPorNome $Nome)
}

function Get-AchadosDell {
    param($Sistema, $Itens)
    $sku = $Sistema.Sku
    if (-not $sku -or $sku -notmatch '^[0-9A-Fa-f]{4}$') { throw "System ID da Dell não encontrado (SKU: '$sku')." }
    $sku = $sku.ToUpperInvariant()

    $indice = Read-Xml (Expand-Cab (Get-ArquivoCache 'https://downloads.dell.com/catalog/CatalogIndexPC.cab' 'dell-indice.cab' 24))
    $grupo = $indice.SelectSingleNode("//*[local-name()='GroupManifest'][.//*[local-name()='Model'][@systemID='$sku']]")
    if (-not $grupo) { throw "O modelo (System ID $sku) não está no catálogo da Dell." }
    $caminho = $grupo.SelectSingleNode("*[local-name()='ManifestInformation']").GetAttribute('path')
    $catalogo = Read-Xml (Expand-Cab (Get-ArquivoCache ("https://downloads.dell.com/" + $caminho) "dell-$sku.cab" 24))

    foreach ($c in $catalogo.SelectNodes("//*[local-name()='SoftwareComponent']")) {
        $tipoNo = $c.SelectSingleNode("*[local-name()='ComponentType']")
        $tipo = if ($tipoNo) { $tipoNo.GetAttribute('value') } else { '' }
        if ($tipo -notin 'DRVR', 'BIOS', 'FRMW') { continue }
        $arqs = @($c.SelectNodes(".//*[local-name()='OperatingSystem']") | ForEach-Object { $_.GetAttribute('osArch') })
        if ($arqs.Count -and ($arqs -notcontains 'x64')) { continue }

        $nome   = Get-Txt $c "*[local-name()='Name']"
        $catNo  = $c.SelectSingleNode("*[local-name()='Category']")
        $catCod = if ($catNo) { $catNo.GetAttribute('value') } else { '' }
        $link   = 'https://downloads.dell.com/' + $c.GetAttribute('path')
        $infoNo = $c.SelectSingleNode("*[local-name()='ImportantInfo']")
        $pagina = if ($infoNo) { $infoNo.GetAttribute('URL') } else { '' }
        $data   = $c.GetAttribute('releaseDate')
        $versao = $c.GetAttribute('vendorVersion')

        if ($tipo -eq 'BIOS') {
            New-Achado -Fonte 'Dell' -Tipo 'bios' -Nome $nome -Versao $versao -Data $data -Link $link -Pagina $pagina
            continue
        }

        $categoria = Get-CategoriaDell -Codigo $catCod -Nome $nome
        $comIds = $false
        foreach ($d in $c.SelectNodes(".//*[local-name()='Device']")) {
            $ids = @()
            foreach ($p in $d.SelectNodes("*[local-name()='PCIInfo']")) {
                $id = "PCI\VEN_{0}&DEV_{1}" -f $p.GetAttribute('vendorID'), $p.GetAttribute('deviceID')
                if ($p.GetAttribute('subDeviceID') -and $p.GetAttribute('subVendorID')) {
                    $id += "&SUBSYS_{0}{1}" -f $p.GetAttribute('subDeviceID'), $p.GetAttribute('subVendorID')
                }
                $ids += $id
            }
            if (-not $ids.Count) { continue }
            $comIds = $true
            $v = $d.GetAttribute('version'); if (-not $v) { $v = $versao }
            New-Achado -Fonte 'Dell' -Ids $ids -Categoria $categoria -Marca (Get-Marca -Ids $ids -Fabricante $nome) `
                -Nome $nome -Versao $v -Data $data -Link $link -Pagina $pagina
        }
        if (-not $comIds -and $categoria) {
            New-Achado -Fonte 'Dell' -Categoria $categoria -Marca (Get-Marca -Ids @() -Fabricante $nome) `
                -Nome $nome -Versao $versao -Data $data -Link $link -Pagina $pagina
        }
    }
}

# ------------------------------------------------------------------------------------
#  HP (arquivos de referência do HP Image Assistant)
# ------------------------------------------------------------------------------------
function Get-AchadosHP {
    param($Sistema, $Itens)
    $plataforma = ("" + $Sistema.PlacaModelo).ToLowerInvariant()
    if ($plataforma -notmatch '^[0-9a-f]{4}$') { throw "ID de plataforma HP não reconhecido ('$($Sistema.PlacaModelo)')." }
    $so = if ($Sistema.Build -ge 22000) { '11.0' } else { '10.0' }
    $versoes = @(@($Sistema.VersaoWindows) + @('25h2', '24h2', '23h2', '22h2', '21h2', '2009', '2004') |
                 Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() } | Select-Object -Unique)

    $xmlRef = $null
    foreach ($v in $versoes) {
        try {
            $cab = Get-ArquivoCache "https://hpia.hpcloud.hp.com/ref/$plataforma/${plataforma}_64_$so.$v.cab" "hp-$plataforma-$so-$v.cab" 24
            $xmlRef = Expand-Cab $cab
            break
        } catch { }
    }
    if (-not $xmlRef) { throw "Não há catálogo da HP para a plataforma $plataforma no Windows $so." }
    $x = Read-Xml $xmlRef

    $solucoes = @{}
    foreach ($u in $x.SelectNodes('/ImagePal/Solutions/UpdateInfo')) { $solucoes[(Get-Txt $u 'Id')] = $u }

    foreach ($d in $x.SelectNodes('/ImagePal/Devices/Device')) {
        $id = Get-Txt $d 'DeviceId'
        $versao = Get-Txt $d 'DriverVersion'
        if (-not $id -or -not $versao) { continue }
        $ref = $d.SelectSingleNode('Solutions/UpdateInfo')
        $s = $null; if ($ref) { $s = $solucoes[$ref.GetAttribute('IdRef')] }
        $nome = if ($s) { Get-Txt $s 'Name' } else { Get-Txt $d 'FriendlyName' }
        New-Achado -Fonte 'HP' -Ids @($id) -Categoria (Get-CategoriaPorNome $nome) -Nome $nome -Versao $versao `
            -Data (Get-Txt $d 'DriverDate') -Link (Add-Https (Get-Txt $s 'Url')) -Pagina (Add-Https (Get-Txt $s 'ReleaseNotesUrl'))
    }

    # BIOS: casa pela família da ROM (ex.: "T76 Ver. 01.25.00" -> família T76, versão 01.25.00).
    $familia = ("" + $Sistema.BiosVersao -split '\s+')[0]
    $instalada = ''
    if ($Sistema.BiosVersao -match 'Ver\.?\s*([\d.]+)') { $instalada = $Matches[1] }
    foreach ($b in $x.SelectNodes('/ImagePal/Solutions/UpdateInfo/DetailFileInformation/BiosDetail')) {
        if ((Get-Txt $b 'BiosFamily') -ne $familia) { continue }
        $s = $b.ParentNode.ParentNode
        New-Achado -Fonte 'HP' -Tipo 'bios' -Nome (Get-Txt $s 'Name') -Versao (Get-Txt $b 'BiosVersion') `
            -Data (Get-Txt $s 'DateReleased') -Link (Add-Https (Get-Txt $s 'Url')) -Pagina (Add-Https (Get-Txt $s 'ReleaseNotesUrl')) `
            -InstaladaComparavel $instalada
    }
}

# ------------------------------------------------------------------------------------
#  Lenovo (catálogo do Lenovo System Update / Update Retriever)
# ------------------------------------------------------------------------------------
function Get-AchadosLenovo {
    param($Sistema, $Itens)
    $mtm = ("" + $Sistema.Modelo).Trim()
    if ($mtm.Length -lt 4) { throw "Tipo de máquina (MTM) da Lenovo não reconhecido ('$mtm')." }
    $mtm = $mtm.Substring(0, 4).ToUpperInvariant()

    $catalogo = $null
    $sistemas = if ($Sistema.Build -ge 22000) { @('Win11', 'Win10') } else { @('Win10') }
    foreach ($so in $sistemas) {
        try { $catalogo = Read-Xml (Get-ArquivoCache "https://download.lenovo.com/catalog/${mtm}_$so.xml" "lenovo-$mtm-$so.xml" 24); break } catch { }
    }
    if (-not $catalogo) { throw "O modelo $mtm não tem catálogo na Lenovo (a Lenovo publica catálogo só para as linhas Think)." }

    $ignorar = 'Software and Utilities|Fingerprint|Mouse|Camera|Power Management|Keyboard'
    foreach ($p in $catalogo.SelectNodes('/packages/package')) {
        $categoria = Get-Txt $p 'category'
        if ($categoria -match $ignorar) { continue }
        $local = Get-Txt $p 'location'
        if (-not $local) { continue }
        $pacote = $null
        try { $pacote = Read-Xml (Get-ArquivoCache $local ('lenovo-pkg-' + [IO.Path]::GetFileName($local)) 72) } catch { continue }
        $pk = $pacote.DocumentElement

        $titulo  = Get-Txt $pk 'Title/Desc'
        $data    = Get-Txt $pk 'ReleaseDate'
        $base    = $local.Substring(0, $local.LastIndexOf('/') + 1)
        $inst    = Get-Txt $pk 'Files/Installer/File/Name'
        $leiame  = Get-Txt $pk 'Files/Readme/File/Name'
        $link    = if ($inst) { $base + $inst } else { '' }
        $pagina  = if ($leiame) { $base + $leiame } else { '' }

        if ($categoria -match 'BIOS') {
            # Os níveis de BIOS que o pacote considera "já atualizado" ficam em DetectInstall (ex.: N34ET72*).
            if ($Sistema.BiosVersao -notmatch '^([A-Z0-9]{3}ET)(\d+)') { continue }
            $prefixo = $Matches[1]; $atual = $Matches[2]
            $maior = -1
            foreach ($nivel in $pk.SelectNodes('DetectInstall//_Bios/Level')) {
                if ($nivel.InnerText -match ('^' + [regex]::Escape($prefixo) + '(\d+)')) { $maior = [math]::Max($maior, [int]$Matches[1]) }
            }
            if ($maior -lt 0) { continue }
            New-Achado -Fonte 'Lenovo' -Tipo 'bios' -Nome $titulo -Versao ("{0}{1}W" -f $prefixo, $maior) -VersaoComparavel "$maior" `
                -InstaladaComparavel "$([int]$atual)" -Data $data -Link $link -Pagina $pagina
            continue
        }

        foreach ($drv in $pk.SelectNodes('DetectInstall//_Driver')) {
            $ids = @($drv.SelectNodes('HardwareID') | ForEach-Object { $_.InnerText.Trim() })
            $v = ((Get-Txt $drv 'Version') -split '\^')[0]
            if (-not $ids.Count -or -not $v) { continue }
            New-Achado -Fonte 'Lenovo' -Ids $ids -Categoria (Get-CategoriaPorNome "$categoria $titulo") -Nome $titulo `
                -Versao $v -Data $data -Link $link -Pagina $pagina
        }
    }
}

# ------------------------------------------------------------------------------------
#  ASUS (API do site de suporte; serve para placas-mãe e notebooks)
# ------------------------------------------------------------------------------------
function Get-AchadosASUS {
    param($Sistema, $Itens)
    $modelo = ("" + $Sistema.PlacaModelo).Trim()
    if (-not $modelo) { throw 'Modelo da placa-mãe ASUS não encontrado.' }
    $m = [uri]::EscapeDataString($modelo)
    $osid = if ($Sistema.Build -ge 22000) { 52 } else { 45 }   # 52 = Windows 11 64 bits, 45 = Windows 10 64 bits
    $pagina = 'https://www.asus.com/br/searchresult?searchType=support&searchKey=' + $m

    $bios = $null; $cpu = ''
    foreach ($c in @($modelo, '')) {
        $r = Get-Json ("https://www.asus.com/support/api/product.asmx/GetPDBIOS?website=global&model=$m&cpu=" + [uri]::EscapeDataString($c))
        if ($r.Status -ne 'FAIL' -and $r.Result) { $bios = $r; $cpu = $c; break }
    }
    if (-not $bios) { throw "O modelo '$modelo' não foi encontrado no site da ASUS." }

    # BIOS
    $instalada = ''
    if ($Sistema.BiosVersao -match '(\d+)\s*$') { $instalada = $Matches[1] }
    $arquivosBios = @($bios.Result.Obj | Where-Object { $_.Name -match 'BIOS' -and $_.Name -notmatch 'Utilit|Tool' } |
                      ForEach-Object { $_.Files } | Where-Object { $_.Version })
    $ultimaBios = $arquivosBios | Sort-Object { ConvertTo-Data $_.ReleaseDate } -Descending | Select-Object -First 1
    if ($ultimaBios) {
        New-Achado -Fonte 'ASUS' -Tipo 'bios' -Nome ("BIOS {0}" -f $ultimaBios.Version) -Versao $ultimaBios.Version `
            -Data $ultimaBios.ReleaseDate -Link $ultimaBios.DownloadUrl.Global -Pagina $pagina -InstaladaComparavel $instalada
    }

    # Drivers: o mais novo de cada marca em cada grupo (LAN, Audio, Chipset...)
    $r = Get-Json ("https://www.asus.com/support/api/product.asmx/GetPDDrivers?website=global&model=$m&cpu=" + [uri]::EscapeDataString($cpu) + "&osid=$osid")
    if ($r.Status -eq 'FAIL' -or -not $r.Result) { return }
    foreach ($grupo in $r.Result.Obj) {
        $catGrupo = Get-CategoriaPorNome $grupo.Name
        $porMarca = @{}
        foreach ($f in $grupo.Files) {
            if (-not $f.Version) { continue }
            $cat = Get-CategoriaPorNome $f.Title
            if (-not $cat) { $cat = $catGrupo }
            if (-not $cat) { continue }
            $marca = Get-Marca -Ids @() -Fabricante $f.Title
            if (-not $marca -or $marca -eq $f.Title) { continue }
            $chave = "$cat|$marca"
            $data = ConvertTo-Data $f.ReleaseDate
            if ($porMarca.ContainsKey($chave) -and $porMarca[$chave].Data -ge $data) { continue }
            $porMarca[$chave] = [pscustomobject]@{ Arquivo = $f; Data = $data; Categoria = $cat; Marca = $marca }
        }
        foreach ($e in $porMarca.Values) {
            New-Achado -Fonte 'ASUS' -Categoria $e.Categoria -Marca $e.Marca -Nome $e.Arquivo.Title -Versao $e.Arquivo.Version `
                -Data $e.Data -Link $e.Arquivo.DownloadUrl.Global -Pagina $pagina
        }
    }
}

# ------------------------------------------------------------------------------------
#  Orquestração
# ------------------------------------------------------------------------------------
function Get-AchadosFabricantes {
    param($Sistema, $Itens)
    Initialize-Rede
    $achados = New-Object System.Collections.Generic.List[object]
    $fontes  = New-Object System.Collections.Generic.List[object]

    $conectores = New-Object System.Collections.Generic.List[string]
    switch ($Sistema.Marca) {
        'Dell'   { $conectores.Add('Dell') }
        'HP'     { $conectores.Add('HP') }
        'Lenovo' { $conectores.Add('Lenovo') }
        'ASUS'   { $conectores.Add('ASUS') }
        { $_ -in 'MSI', 'Gigabyte', 'ASRock' } {
            $fontes.Add([pscustomobject]@{ Nome = $Sistema.Marca; Status = 'link'
                Mensagem = 'O site não tem API e bloqueia consultas automáticas: use o botão "BIOS no site".' })
        }
    }
    if (@($Itens | Where-Object { $_.Categoria -eq 'Vídeo' -and $_.Marca -eq 'NVIDIA' }).Count) { $conectores.Add('NVIDIA') }
    if (@($Itens | Where-Object { $_.Categoria -eq 'Vídeo' -and $_.Marca -eq 'AMD' }).Count)    { $conectores.Add('AMD') }

    foreach ($nome in $conectores) {
        Set-Progresso "Consultando o site da $nome..."
        try {
            $lista = @(& "Get-Achados$nome" -Sistema $Sistema -Itens $Itens | Where-Object { $_ })
            foreach ($a in $lista) { $achados.Add($a) }
            $fontes.Add([pscustomobject]@{ Nome = $nome; Status = 'ok'; Mensagem = "$($lista.Count) item(ns) no catálogo" })
        } catch {
            $fontes.Add([pscustomobject]@{ Nome = $nome; Status = 'erro'; Mensagem = $_.Exception.Message })
        }
    }
    # BIOS que o usuário já conferiu no navegador embutido (marcas sem API).
    if (-not @($achados | Where-Object { $_.Tipo -eq 'bios' }).Count) {
        $lida = Get-BiosLida -Sistema $Sistema
        if ($lida) {
            $achados.Add((New-AchadoBiosLida -Sistema $Sistema -Lida $lida))
            $fontes.Add([pscustomobject]@{ Nome = "BIOS lida no site"; Status = 'ok'; Mensagem = "Versão $($lida.Versao), conferida em $($lida.LidoEm)" })
        }
    }
    return [pscustomobject]@{ Achados = $achados; Fontes = $fontes }
}

# Avalia um achado contra o item instalado: novo | igual | antigo | possivel | desconhecido
function Get-Comparacao {
    param($Item, $Achado)
    $instalada = if ($Achado.InstaladaComparavel) { $Achado.InstaladaComparavel } else { $Item.VersaoInstalada }
    $oferta    = if ($Achado.VersaoComparavel) { $Achado.VersaoComparavel } else { $Achado.Versao }
    $forcado   = [bool]$Achado.InstaladaComparavel
    if ($instalada -and $oferta -and ($forcado -or (Test-Comparavel $oferta $instalada))) {
        $c = if ($Achado.Comparador -eq 'bios') { Compare-VersaoBios $oferta $instalada } else { Compare-Versao $oferta $instalada }
        if ($c -gt 0) { return 'novo' }
        if ($c -eq 0) { return 'igual' }
        return 'antigo'
    }
    # Numerações diferentes: usa a data (mais de 60 dias depois do driver instalado = provável atualização).
    if ($Achado.Data -and $Item.DataInstalada) {
        try {
            if ([datetime]$Achado.Data -gt ([datetime]$Item.DataInstalada).AddDays(60)) { return 'possivel' }
        } catch { }
    }
    return 'desconhecido'
}

function Merge-Fabricantes {
    param($Itens, $Achados, $Sistema)
    if (-not $Achados -or -not @($Achados).Count) { return }

    # Índice pelo ID curto (PCI\VEN_xxxx&DEV_xxxx) para não comparar tudo com tudo.
    $indice = @{}
    $semId  = New-Object System.Collections.Generic.List[object]
    $bios   = New-Object System.Collections.Generic.List[object]
    foreach ($a in $Achados) {
        if ($a.Tipo -eq 'bios') { $bios.Add($a); continue }
        if (-not $a.Ids.Count) { $semId.Add($a); continue }
        foreach ($id in $a.Ids) {
            $k = (Get-IdCurto -HardwareId $id).ToUpperInvariant()
            if (-not $indice.ContainsKey($k)) { $indice[$k] = New-Object System.Collections.Generic.List[object] }
            $indice[$k].Add($a)
        }
    }

    # Pacotes sem Hardware ID (casados por categoria + marca) de chipset valem para o conjunto:
    # mostra só no primeiro dispositivo, para não repetir o mesmo aviso em 20 linhas.
    $pacoteUsado = @{}

    foreach ($i in $Itens) {
        $candidatos = New-Object System.Collections.Generic.List[object]
        if ($i.Tipo -eq 'bios') {
            foreach ($a in $bios) { $candidatos.Add($a) }
        } else {
            $hw = @($i.Ids | ForEach-Object { ("" + $_).ToUpperInvariant() })
            $vistos = @{}
            foreach ($h in $hw) {
                $k = (Get-IdCurto -HardwareId $h).ToUpperInvariant()
                if (-not $indice.ContainsKey($k)) { continue }
                foreach ($a in $indice[$k]) {
                    if ($vistos.ContainsKey($a)) { continue }
                    $casa = $false
                    foreach ($p in $a.Ids) { foreach ($x in $hw) { if ($x.StartsWith($p)) { $casa = $true; break } }; if ($casa) { break } }
                    if ($casa) { $vistos[$a] = $true; $candidatos.Add($a) }
                }
            }
            if (-not $candidatos.Count -and $i.Marca) {
                foreach ($a in $semId) {
                    if ($a.Categoria -ne $i.Categoria -or $a.Marca -ne $i.Marca) { continue }
                    if ($a.Categoria -eq 'Chipset') {
                        if ($pacoteUsado.ContainsKey($a)) { continue }
                        $pacoteUsado[$a] = $true
                    }
                    $candidatos.Add($a)
                }
            }
        }
        if (-not $candidatos.Count) { continue }

        # Avalia todos e fica com o melhor: primeiro os mais novos, depois os iguais; desempate pela data.
        $peso = @{ novo = 4; possivel = 3; igual = 2; antigo = 1; desconhecido = 0 }
        $avaliados = foreach ($a in $candidatos) {
            [pscustomobject]@{ Achado = $a; Resultado = (Get-Comparacao -Item $i -Achado $a) }
        }
        $melhor = $avaliados | Sort-Object @{ Expression = { $peso[$_.Resultado] }; Descending = $true },
                                           @{ Expression = { $_.Achado.Data }; Descending = $true } | Select-Object -First 1
        $a = $melhor.Achado
        $data = if ($a.Data) { ([datetime]$a.Data).ToString('dd/MM/yyyy') } else { 's/ data' }

        $i.VersaoFabricante = $a.Versao
        $i.DataFabricante   = $a.Data
        $i.FonteFabricante  = $a.Fonte
        $i.LinkDownload     = $a.Link
        if ($a.Pagina) { $i.LinkFabricante = $a.Pagina }

        $obs = ''
        switch ($melhor.Resultado) {
            'novo' {
                if ($i.Nivel -eq 'update' -and $i.Fonte -eq 'Windows Update') {
                    $obs = "O site da $($a.Fonte) também tem uma versão mais nova que a instalada: $($a.Versao) ($data)."
                } else {
                    $i.Status = 'Atualização no fabricante'; $i.Nivel = 'update'
                    $i.VersaoDisponivel = $a.Versao; $i.DataDisponivel = $a.Data; $i.Fonte = $a.Fonte
                    $obs = "Mais nova no site da $($a.Fonte): $($a.Nome) ($data). Use o botão Baixar."
                }
            }
            'possivel' {
                if ($i.Nivel -in 'ok', 'info', 'generico') {
                    $i.Status = 'Possível atualização'; $i.Nivel = 'possivel'
                    $i.VersaoDisponivel = $a.Versao; $i.DataDisponivel = $a.Data; $i.Fonte = $a.Fonte
                }
                $obs = "A $($a.Fonte) publicou '$($a.Nome)' ($($a.Versao), $data) depois do driver instalado. As numerações são diferentes: confira."
            }
            { $_ -in 'igual', 'antigo' } {
                if ($i.Nivel -in 'ok', 'info') { $i.Status = 'Em dia'; $i.Nivel = 'ok'; if (-not $i.Fonte) { $i.Fonte = $a.Fonte } }
                $obs = "Confere com o site da $($a.Fonte) (versão $($a.Versao), $data)."
            }
            default {
                $obs = "Site da $($a.Fonte): $($a.Nome), versão $($a.Versao) ($data)."
            }
        }
        $i.Observacao = ("$($i.Observacao) $obs").Trim()
    }
}

# ------------------------------------------------------------------------------------
#  BIOS lida no navegador embutido (MSI, Gigabyte, ASRock, Acer e qualquer outra marca)
# ------------------------------------------------------------------------------------
$Script:ArquivoBiosLida = Join-Path $env:LOCALAPPDATA 'BuscaDriverOD\bios-lida.json'

function Get-Slug { param([string]$Texto) return (($Texto -replace '[^A-Za-z0-9]+', '-').Trim('-')) }

# Página de suporte/BIOS da placa ou do notebook. Se o endereço montado não for o certo,
# o usuário navega na própria janela: a leitura vale para a página que estiver aberta.
function Get-UrlBiosSite {
    param($Sistema)
    $fab, $mod = Get-FabricanteModelo -Sistema $Sistema
    $placa = ("" + $Sistema.PlacaModelo -replace '\(MS-\w+\)', '').Trim()
    switch ($Sistema.Marca) {
        'Gigabyte' {
            if (-not $Sistema.Portatil -and $placa) {
                $rev = ''
                if ($Sistema.PlacaVersao -match '^(\d)\.(\d{1,2})$') { $rev = "-rev-$($Matches[1])$($Matches[2])" }
                return "https://www.gigabyte.com/Motherboard/$(Get-Slug $placa)$rev/support#support-dl-bios"
            }
            return 'https://www.gigabyte.com/Search?kw=' + [uri]::EscapeDataString($mod)
        }
        'MSI' {
            if (-not $Sistema.Portatil -and $placa) { return "https://www.msi.com/Motherboard/$(Get-Slug $placa)/support#bios" }
            return 'https://www.msi.com/search/' + [uri]::EscapeDataString($mod)
        }
        'ASRock' {
            $plataforma = if ($Sistema.Processador -match 'AMD') { 'AMD' } else { 'Intel' }
            return "https://www.asrock.com/mb/$plataforma/$([uri]::EscapeDataString($placa))/index.asp#BIOS"
        }
        'Acer' {
            $m = ("" + $mod -split '\s+')[-1]
            return "https://www.acer.com/br-pt/support/product-support/$([uri]::EscapeDataString($m))/downloads"
        }
        'ASUS' { return 'https://www.asus.com/br/searchresult?searchType=support&searchKey=' + [uri]::EscapeDataString($placa) }
    }
    if ($Sistema.LinkSuporte -and $Sistema.LinkSuporte -notmatch 'google\.') { return $Sistema.LinkSuporte }
    return 'https://www.google.com/search?q=' + [uri]::EscapeDataString("$fab $mod BIOS download")
}

# Põe a versão de BIOS na mesma forma que a página mostra.
#   MSI:    instalada "A.H0" / arquivo "7C91vAH"  -> "AH";  "A.H1" / "7C91vAH1" -> "AH1"
#   ASRock: "P3.20" / "L1.94" -> "3.20" / "1.94"
#   outras: tira "V", "Ver.", "Version" do começo
function ConvertTo-VersaoBiosNormalizada {
    param([string]$Versao, [string]$Marca)
    $v = ("" + $Versao).Trim()
    switch ($Marca) {
        'MSI' {
            if ($v -match '^[0-9A-Z]{4}v([0-9A-Z])([0-9A-Z])([0-9A-Z]?)') { return ($Matches[1] + $Matches[2] + $Matches[3]).ToUpperInvariant() }
            if ($v -match '^([0-9A-Z])\.([0-9A-Z])([0-9A-Z])$') {
                $r = $Matches[1] + $Matches[2]
                if ($Matches[3] -ne '0') { $r += $Matches[3] }
                return $r.ToUpperInvariant()
            }
            return $v
        }
        'ASRock' { return ($v -replace '^[A-Za-z]+\s*', '') }
    }
    return ($v -replace '^(?i)(version|ver\.?|v)\s*', '')
}

# Partes da versão: números valem o próprio número; letras valem 1000 + código (F20a > F20 > F19).
function Get-PartesBios {
    param([string]$Versao)
    $p = New-Object System.Collections.Generic.List[long]
    foreach ($m in [regex]::Matches("$Versao", '\d+|[A-Za-z]')) {
        $n = 0L
        if ([long]::TryParse($m.Value, [ref]$n)) { $p.Add($n) } else { $p.Add(1000 + [int][char]$m.Value) }
    }
    return , $p.ToArray()
}

function Compare-VersaoBios {
    param([string]$A, [string]$B)
    $pa = Get-PartesBios $A; $pb = Get-PartesBios $B
    $n = [math]::Max($pa.Count, $pb.Count)
    for ($k = 0; $k -lt $n; $k++) {
        $x = -1L; if ($k -lt $pa.Count) { $x = $pa[$k] }
        $y = -1L; if ($k -lt $pb.Count) { $y = $pb[$k] }
        if ($x -gt $y) { return 1 }
        if ($x -lt $y) { return -1 }
    }
    return 0
}

# Expressão que reconhece versões "parecidas" com a instalada (para marcas sem regra própria).
function Get-PadraoPelaVersao {
    param([string]$Versao)
    $v = ConvertTo-VersaoBiosNormalizada $Versao ''
    if (-not $v -or $v -notmatch '\d') { return '(?<![\w.])\d+\.\d+(\.\d+)?(?![\w.])' }
    $p = ''
    foreach ($m in [regex]::Matches($v, '\d+|[A-Za-z]+|.')) {
        if ($m.Value -match '^\d') { $p += '\d+' }
        elseif ($m.Value -match '^[A-Za-z]') { $p += [regex]::Escape($m.Value) }
        else { $p += [regex]::Escape($m.Value) }
    }
    return '(?i)(?<![\w.])(v|ver\.?\s*)?' + $p + '(?![\w.])'
}

# Procura versões de BIOS no texto da página. Só conta versões com uma data por perto
# (é assim que as tabelas de download mostram), para não pegar "F12" de "aperte F12".
function Find-VersoesBios {
    param([string]$Texto, $Sistema)
    if (-not $Texto) { return @() }
    $marca = $Sistema.Marca
    $padrao = switch ($marca) {
        'Gigabyte' { '(?<![A-Za-z0-9])F\d{1,3}[a-z]?(?![A-Za-z0-9])' }
        'MSI' {
            $id = '[0-9A-F]{4}'
            if ($Sistema.PlacaModelo -match 'MS-([0-9A-Z]{4})') { $id = $Matches[1] }
            "(?<![A-Za-z0-9])$($id)v[0-9A-Z]{2,3}(?![A-Za-z0-9])"
        }
        'ASRock' { '(?<![\w.])[LP]?\d{1,2}\.\d{2}(?![\w.])(?!\s*[KMG]i?B)' }
        default  { (Get-PadraoPelaVersao $Sistema.BiosVersao) + '(?!\s*[KMG]i?B)' }
    }
    $exigeBios = $marca -notin 'Gigabyte', 'MSI', 'ASRock'
    $datas = @([regex]::Matches($Texto, '(?<!\d)(20\d{2})[/.-](\d{1,2})[/.-](\d{1,2})(?!\d)|(?<!\d)(\d{1,2})[/.-](\d{1,2})[/.-](20\d{2})(?!\d)'))

    # Cada data fica com a versão mais próxima; versão sem data nenhuma é descartada.
    $versoes = @([regex]::Matches($Texto, $padrao))
    if (-not $versoes.Count) { return @() }
    $dataDe = @{}
    foreach ($d in $datas) {
        $melhorK = -1; $distancia = 251
        for ($k = 0; $k -lt $versoes.Count; $k++) {
            $dist = [math]::Abs($d.Index - $versoes[$k].Index)
            if ($dist -lt $distancia) { $distancia = $dist; $melhorK = $k }
        }
        if ($melhorK -ge 0 -and -not $dataDe.ContainsKey($melhorK)) { $dataDe[$melhorK] = $d }
    }

    $achadas = @{}
    for ($k = 0; $k -lt $versoes.Count; $k++) {
        if (-not $dataDe.ContainsKey($k)) { continue }
        $m = $versoes[$k]
        if ($exigeBios) {
            $ini = [math]::Max(0, $m.Index - 250)
            $fim = [math]::Min($Texto.Length, $m.Index + $m.Length + 250)
            if ($Texto.Substring($ini, $fim - $ini) -notmatch '(?i)BIOS|UEFI|firmware') { continue }
        }
        $d = $dataDe[$k]
        $data = $null
        try {
            if ($d.Groups[1].Success) { $data = (Get-Date -Year ([int]$d.Groups[1].Value) -Month ([int]$d.Groups[2].Value) -Day ([int]$d.Groups[3].Value)).Date }
            else { $data = (Get-Date -Year ([int]$d.Groups[6].Value) -Month ([int]$d.Groups[5].Value) -Day ([int]$d.Groups[4].Value)).Date }
        } catch { }

        # "Beta" só conta se estiver na própria linha da versão (até a próxima versão, no máximo 150 caracteres).
        $fimLinha = [math]::Min($Texto.Length, $m.Index + 150)
        if ($k + 1 -lt $versoes.Count) { $fimLinha = [math]::Min($fimLinha, $versoes[$k + 1].Index) }
        $trecho = $Texto.Substring($m.Index, $fimLinha - $m.Index)

        $versao = $m.Value.Trim()
        $normal = ConvertTo-VersaoBiosNormalizada $versao $marca
        if ($achadas.ContainsKey($normal)) { continue }
        $achadas[$normal] = [pscustomobject]@{
            Versao      = $versao
            Normalizada = $normal
            Data        = $data
            Beta        = [bool]($trecho -match '(?i)beta')
        }
    }
    return @($achadas.Values)
}

# A mais nova de uma lista (opcionalmente só as estáveis).
function Select-BiosMaisNova {
    param($Versoes, [switch]$SoEstaveis)
    $melhor = $null
    foreach ($v in @($Versoes)) {
        if ($SoEstaveis -and $v.Beta) { continue }
        if (-not $melhor -or (Compare-VersaoBios $v.Normalizada $melhor.Normalizada) -gt 0) { $melhor = $v }
    }
    return $melhor
}

function Get-ChaveBios {
    param($Sistema)
    $fab, $mod = Get-FabricanteModelo -Sistema $Sistema
    return ("$fab|$mod|$($Sistema.PlacaModelo)").ToUpperInvariant()
}

function Get-ListaBiosLida {
    if (-not (Test-Path $Script:ArquivoBiosLida)) { return @() }
    try { $lista = ConvertFrom-Json ([IO.File]::ReadAllText($Script:ArquivoBiosLida, [Text.Encoding]::UTF8)) } catch { return @() }
    return @($lista | Where-Object { $_ })
}

function Get-BiosLida {
    param($Sistema)
    $chave = Get-ChaveBios -Sistema $Sistema
    return (Get-ListaBiosLida | Where-Object { $_.Chave -eq $chave } | Select-Object -First 1)
}

function Save-BiosLida {
    param($Sistema, [string]$Versao, $Data, [string]$Url)
    $chave = Get-ChaveBios -Sistema $Sistema
    $lista = @(Get-ListaBiosLida | Where-Object { $_.Chave -ne $chave })
    $lista += [pscustomobject]@{
        Chave  = $chave
        Marca  = $Sistema.Marca
        Placa  = $Sistema.PlacaModelo
        Versao = $Versao
        Data   = $(if ($Data) { ([datetime]$Data).ToString('yyyy-MM-dd') } else { '' })
        Url    = $Url
        LidoEm = (Get-Date).ToString('dd/MM/yyyy HH:mm')
    }
    $pasta = Split-Path $Script:ArquivoBiosLida
    if (-not (Test-Path $pasta)) { New-Item -ItemType Directory -Path $pasta -Force | Out-Null }
    [IO.File]::WriteAllText($Script:ArquivoBiosLida, (ConvertTo-Json -InputObject @($lista) -Depth 3), (New-Object Text.UTF8Encoding($false)))
}

function New-AchadoBiosLida {
    param($Sistema, $Lida)
    New-Achado -Fonte "$($Sistema.Marca) (site)" -Tipo 'bios' -Nome "BIOS $($Lida.Versao), lida na página do fabricante em $($Lida.LidoEm)" `
        -Versao $Lida.Versao -VersaoComparavel (ConvertTo-VersaoBiosNormalizada $Lida.Versao $Sistema.Marca) `
        -InstaladaComparavel (ConvertTo-VersaoBiosNormalizada $Sistema.BiosVersao $Sistema.Marca) `
        -Comparador 'bios' -Data $Lida.Data -Pagina $Lida.Url
}
