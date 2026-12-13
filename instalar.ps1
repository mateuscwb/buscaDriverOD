# Canivete Suíço Odistinto - entrada rápida.
#
# Uso (PowerShell no Windows):
#   irm https://raw.githubusercontent.com/mateuscwb/buscaDriverOD/main/instalar.ps1 | iex
#
# Baixa a versão mais recente do GitHub para %LOCALAPPDATA%\BuscaDriverOD\app,
# pede permissão de administrador e abre a janela do Canivete Suíço Odistinto.
# Antes do comando, para mudar o que abre:
#   $env:BUSCADRIVER_MODO = 'drivers'    abre direto a janela de drivers e BIOS (BuscaDriverOD)
#   $env:BUSCADRIVER_MODO = 'console'    abre o canivete no modo console (menus numerados)
#   $env:BUSCADRIVER_RELATORIO = '1'     só gera o relatório HTML de drivers

& {
    $ErrorActionPreference = 'Stop'
    $repositorio = 'mateuscwb/buscaDriverOD'
    $ramo        = 'main'
    $urlEntrada  = "https://raw.githubusercontent.com/$repositorio/$ramo/instalar.ps1"
    $urlZip      = "https://github.com/$repositorio/archive/refs/heads/$ramo.zip"
    $relatorio   = $env:BUSCADRIVER_RELATORIO -eq '1'
    $soDrivers   = $env:BUSCADRIVER_MODO -eq 'drivers'
    $console     = $env:BUSCADRIVER_MODO -eq 'console'

    if ($env:OS -ne 'Windows_NT') { Write-Host 'Este programa roda só no Windows.' -ForegroundColor Red; return }

    # 1) Administrador: se não for, reabre o mesmo comando elevado (mantendo o modo escolhido).
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host 'Pedindo permissão de administrador...' -ForegroundColor Cyan
        $prefixo = ''
        if ($relatorio) { $prefixo += "`$env:BUSCADRIVER_RELATORIO='1'; " }
        if ($soDrivers) { $prefixo += "`$env:BUSCADRIVER_MODO='drivers'; " }
        if ($console)   { $prefixo += "`$env:BUSCADRIVER_MODO='console'; " }
        $comando = "$prefixo[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; irm '$urlEntrada' | iex"
        try {
            Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $comando)
        } catch {
            if (-not ($relatorio -or $soDrivers)) {
                Write-Host 'O Canivete Suíço precisa de administrador. Rode de novo e aceite o pedido de permissão.' -ForegroundColor Red
                return
            }
            Write-Host 'Permissão negada. Rodando sem administrador (dá para verificar, mas não para instalar drivers).' -ForegroundColor Yellow
            $principal = $null
        }
        if ($principal) { return }
    }

    # 2) Baixa e extrai a versão mais recente.
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $base    = Join-Path $env:LOCALAPPDATA 'BuscaDriverOD'
    $destino = Join-Path $base 'app'
    $zip     = Join-Path $env:TEMP "BuscaDriverOD-$([guid]::NewGuid().ToString('N')).zip"
    $temp    = Join-Path $env:TEMP "BuscaDriverOD-$([guid]::NewGuid().ToString('N'))"

    Write-Host 'Baixando a versão mais recente...' -ForegroundColor Cyan
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $urlZip -OutFile $zip -UseBasicParsing
    Expand-Archive -Path $zip -DestinationPath $temp -Force
    $pastaProjeto = Get-ChildItem -Path $temp -Directory | Select-Object -First 1
    if (-not $pastaProjeto -or -not (Test-Path (Join-Path $pastaProjeto.FullName 'BuscaDriverOD.ps1'))) {
        throw 'O pacote baixado está incompleto.'
    }
    if (Test-Path $destino) { Remove-Item -Path $destino -Recurse -Force }
    New-Item -ItemType Directory -Path $base -Force | Out-Null
    Move-Item -Path $pastaProjeto.FullName -Destination $destino
    Remove-Item -Path $zip, $temp -Recurse -Force -ErrorAction SilentlyContinue

    # 3) Abre no Windows PowerShell 5.1.
    $buscaDriver = Join-Path $destino 'BuscaDriverOD.ps1'
    $canivete    = Join-Path $destino 'CanivetePC.ps1'
    $janela      = Join-Path $destino 'CaniveteOD.ps1'
    if ($relatorio) {
        Write-Host 'Gerando o relatório de drivers (pode levar alguns minutos)...' -ForegroundColor Cyan
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $buscaDriver -SemInterface
    } elseif ($soDrivers -or -not (Test-Path $janela)) {
        # A janela WPF precisa de modo STA.
        Write-Host 'Abrindo o BuscaDriverOD...' -ForegroundColor Green
        Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$buscaDriver`"")
    } elseif ($console) {
        # Modo console: roda nesta mesma janela.
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $canivete
    } else {
        Write-Host 'Abrindo o Canivete Suíço Odistinto...' -ForegroundColor Green
        Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$janela`"")
    }
}
