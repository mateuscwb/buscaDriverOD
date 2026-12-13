# BuscaDriverOD - entrada rápida.
#
# Uso (PowerShell no Windows):
#   irm https://raw.githubusercontent.com/mateuscwb/buscaDriverOD/main/instalar.ps1 | iex
#
# Baixa a versão mais recente do programa do GitHub para %LOCALAPPDATA%\BuscaDriverOD\app,
# pede permissão de administrador (necessária para instalar drivers) e abre a janela.
# Para só gerar o relatório HTML, antes do comando rode:  $env:BUSCADRIVER_RELATORIO = '1'

& {
    $ErrorActionPreference = 'Stop'
    $repositorio = 'mateuscwb/buscaDriverOD'
    $ramo        = 'main'
    $urlEntrada  = "https://raw.githubusercontent.com/$repositorio/$ramo/instalar.ps1"
    $urlZip      = "https://github.com/$repositorio/archive/refs/heads/$ramo.zip"
    $relatorio   = $env:BUSCADRIVER_RELATORIO -eq '1'

    if ($env:OS -ne 'Windows_NT') { Write-Host 'O BuscaDriverOD roda só no Windows.' -ForegroundColor Red; return }

    # 1) Administrador: se não for, reabre o mesmo comando elevado.
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host 'Pedindo permissão de administrador...' -ForegroundColor Cyan
        $prefixo = if ($relatorio) { "`$env:BUSCADRIVER_RELATORIO='1'; " } else { '' }
        $comando = "$prefixo[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; irm '$urlEntrada' | iex"
        try {
            Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $comando)
        } catch {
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

    Write-Host 'Baixando o BuscaDriverOD...' -ForegroundColor Cyan
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $urlZip -OutFile $zip -UseBasicParsing
    Expand-Archive -Path $zip -DestinationPath $temp -Force
    $pastaProjeto = Get-ChildItem -Path $temp -Directory | Select-Object -First 1
    if (-not $pastaProjeto -or -not (Test-Path (Join-Path $pastaProjeto.FullName 'BuscaDriverOD.ps1'))) {
        throw 'O pacote baixado não tem o BuscaDriverOD.ps1.'
    }
    if (Test-Path $destino) { Remove-Item -Path $destino -Recurse -Force }
    New-Item -ItemType Directory -Path $base -Force | Out-Null
    Move-Item -Path $pastaProjeto.FullName -Destination $destino
    Remove-Item -Path $zip, $temp -Recurse -Force -ErrorAction SilentlyContinue

    # 3) Abre no Windows PowerShell 5.1 em modo STA (necessário para a janela WPF).
    $script = Join-Path $destino 'BuscaDriverOD.ps1'
    if ($relatorio) {
        Write-Host 'Gerando o relatório (pode levar alguns minutos)...' -ForegroundColor Cyan
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script -SemInterface
    } else {
        Write-Host 'Abrindo o BuscaDriverOD...' -ForegroundColor Green
        Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$script`"")
    }
}
