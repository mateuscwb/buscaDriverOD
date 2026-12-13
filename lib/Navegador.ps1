# BuscaDriverOD - navegador embutido (WebView2) para conferir a BIOS no site do fabricante.
#
# Usado para as marcas sem API pública (Gigabyte, MSI, ASRock, Acer e qualquer outra).
# A página abre dentro do programa, visível, como numa aba do Edge: o usuário navega,
# resolve CAPTCHA se aparecer, e o programa lê as versões de BIOS do texto da página aberta.
# Carregado só pela janela principal (precisa de WPF e de thread STA).

$Script:VersaoWebView2 = '1.0.4370.26'
# SHA-512 do pacote oficial no NuGet (api.nuget.org), para conferir o download.
$Script:HashWebView2   = 'EB2FAF9A00433FFD5879266242DF494528F7C397DF7622FFBAEFD2C08437852832BEA727446BA784EBF01861B958EAC3A75E741BA30FF098D11BC02D5B9159E7'
$Script:Bios = @{}

function Test-RuntimeWebView2 {
    $guid = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    foreach ($chave in "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$guid",
                       "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\$guid",
                       "HKCU:\Software\Microsoft\EdgeUpdate\Clients\$guid") {
        $pv = (Get-ItemProperty -Path $chave -ErrorAction SilentlyContinue).pv
        if ($pv -and $pv -ne '0.0.0.0') { return $true }
    }
    return $false
}

# Baixa (uma vez) as DLLs do WebView2 do pacote oficial no NuGet e carrega.
function Initialize-WebView2 {
    if ('Microsoft.Web.WebView2.Wpf.WebView2' -as [type]) { return }
    if (-not (Test-RuntimeWebView2)) {
        throw "O Microsoft Edge WebView2 Runtime não está instalado. Ele já vem no Windows 11; no Windows 10, instale em https://developer.microsoft.com/microsoft-edge/webview2/ e tente de novo."
    }
    $arquitetura = if ([Environment]::Is64BitProcess) { 'win-x64' } else { 'win-x86' }
    $pasta  = Join-Path $env:LOCALAPPDATA "BuscaDriverOD\webview2\$Script:VersaoWebView2"
    $pastaLoader = Join-Path $pasta $arquitetura
    $core   = Join-Path $pasta 'Microsoft.Web.WebView2.Core.dll'
    $wpf    = Join-Path $pasta 'Microsoft.Web.WebView2.Wpf.dll'
    $loader = Join-Path $pastaLoader 'WebView2Loader.dll'

    if (-not ((Test-Path $core) -and (Test-Path $wpf) -and (Test-Path $loader))) {
        Initialize-Rede
        New-Item -ItemType Directory -Path $pastaLoader -Force | Out-Null
        $pacote = Join-Path $env:TEMP "BuscaDriverOD-webview2-$Script:VersaoWebView2.nupkg"
        $url = "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$Script:VersaoWebView2/microsoft.web.webview2.$Script:VersaoWebView2.nupkg"
        Invoke-WebRequest -Uri $url -OutFile $pacote -UseBasicParsing -TimeoutSec 120 -ErrorAction Stop
        try {
            if ((Get-FileHash -Path $pacote -Algorithm SHA512).Hash -ne $Script:HashWebView2) {
                throw 'O pacote do WebView2 baixado não confere com o hash esperado. Nada foi instalado.'
            }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zip = [IO.Compression.ZipFile]::OpenRead($pacote)
            try {
                $arquivos = [ordered]@{
                    'lib/net462/Microsoft.Web.WebView2.Core.dll'      = $core
                    'lib/net462/Microsoft.Web.WebView2.Wpf.dll'       = $wpf
                    "runtimes/$arquitetura/native/WebView2Loader.dll" = $loader
                }
                foreach ($origem in $arquivos.Keys) {
                    $entrada = $zip.GetEntry($origem)
                    if (-not $entrada) { throw "Arquivo $origem não encontrado no pacote do WebView2." }
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($entrada, $arquivos[$origem], $true)
                }
            } finally { $zip.Dispose() }
        } finally {
            Remove-Item -Path $pacote -Force -ErrorAction SilentlyContinue
        }
    }
    Add-Type -Path $core
    Add-Type -Path $wpf
    [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($pastaLoader)
}

# Texto e endereço da página aberta (só leitura: não clica nem preenche nada).
$Script:ScriptLeitura = @'
(function () {
  var b = document.body;
  return { u: location.href, t: document.title, x: b ? b.innerText.slice(0, 400000) : '' };
})();
'@

[xml]$Script:XamlBios = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="BuscaDriverOD - BIOS no site do fabricante" Width="1200" Height="820" MinWidth="800" MinHeight="500"
        WindowStartupLocation="CenterOwner" Background="#F4F6F9" FontFamily="Segoe UI" FontSize="13">
  <DockPanel>
    <Border DockPanel.Dock="Top" Background="#1F3A5F" Padding="16,12">
      <DockPanel>
        <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center">
          <Button x:Name="btnAplicar" Content="Usar este resultado" IsEnabled="False" Padding="14,6" Margin="0,0,8,0" FontWeight="SemiBold"/>
          <Button x:Name="btnFora" Content="Abrir no navegador" Padding="12,6" Margin="0,0,8,0"/>
          <Button x:Name="btnFechar" Content="Fechar" Padding="12,6"/>
        </StackPanel>
        <StackPanel>
          <TextBlock x:Name="txtPlaca" Foreground="White" FontSize="15" FontWeight="SemiBold"/>
          <TextBlock x:Name="txtInstalada" Foreground="#D6E2F0" Margin="0,3,0,0"/>
          <TextBlock x:Name="txtEncontrada" Foreground="#FFE7A3" Margin="0,3,0,0" FontWeight="SemiBold" TextWrapping="Wrap"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Top" Background="#E4E9F0" Padding="16,6">
      <DockPanel>
        <Button x:Name="btnIr" Content="Ir" DockPanel.Dock="Right" Padding="12,2" Margin="6,0,0,0"/>
        <Button x:Name="btnVoltar" Content="◀" DockPanel.Dock="Left" Padding="8,2" Margin="0,0,6,0"/>
        <TextBox x:Name="txtUrl" VerticalContentAlignment="Center" Padding="4,2"/>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="#E4E9F0" Padding="16,6">
      <TextBlock x:Name="txtDica" TextWrapping="Wrap"
                 Text="Se a lista de BIOS não aparecer, abra a aba BIOS / Downloads da página ou procure o modelo da sua placa. O programa lê a página aberta a cada 2 segundos."/>
    </Border>
    <Border x:Name="hospedeiro" Background="White"/>
  </DockPanel>
</Window>
'@

function Update-LeituraBios {
    $b = $Script:Bios
    if (-not $b.WebView -or -not $b.WebView.CoreWebView2) { return }

    if (-not $b.Tarefa) {
        try { $b.Tarefa = $b.WebView.ExecuteScriptAsync($Script:ScriptLeitura) } catch { $b.Tarefa = $null }
        return
    }
    if (-not $b.Tarefa.IsCompleted) { return }
    $tarefa = $b.Tarefa; $b.Tarefa = $null
    if ($tarefa.IsFaulted -or $tarefa.IsCanceled) { return }

    $pagina = $null
    try { $pagina = $tarefa.Result | ConvertFrom-Json } catch { return }
    if (-not $pagina) { return }
    $b.Url = $pagina.u
    if (-not $b.Controles.txtUrl.IsKeyboardFocused) { $b.Controles.txtUrl.Text = $pagina.u }

    $versoes = @(Find-VersoesBios -Texto $pagina.x -Sistema $b.Sistema)
    $estavel = Select-BiosMaisNova -Versoes $versoes -SoEstaveis
    $qualquer = Select-BiosMaisNova -Versoes $versoes
    $c = $b.Controles

    if (-not $estavel -and -not $qualquer) {
        $c.txtEncontrada.Text = 'Procurando versões de BIOS nesta página... (abra a aba BIOS/Downloads se preciso)'
        $c.btnAplicar.IsEnabled = $false
        $b.Melhor = $null
        return
    }
    $escolhida = if ($estavel) { $estavel } else { $qualquer }
    $b.Melhor = $escolhida
    $data = if ($escolhida.Data) { ([datetime]$escolhida.Data).ToString('dd/MM/yyyy') } else { 'sem data' }
    $comp = Compare-VersaoBios $escolhida.Normalizada $b.InstaladaNormalizada
    $situacao = if (-not $b.InstaladaNormalizada) { '' }
                elseif ($comp -gt 0) { '  →  HÁ BIOS MAIS NOVA' }
                elseif ($comp -eq 0) { '  →  sua BIOS está em dia' }
                else { '  →  a sua é mais nova que a da página (confira se é o modelo certo)' }
    $texto = "Mais nova na página: $($escolhida.Versao) ($data)$(if ($escolhida.Beta) { ' [beta]' })$situacao"
    if ($estavel -and $qualquer -and $qualquer -ne $estavel) {
        $texto += "   ·   beta mais nova: $($qualquer.Versao)"
    }
    $texto += "   ·   $($versoes.Count) versão(ões) encontradas"
    $c.txtEncontrada.Text = $texto
    $c.btnAplicar.IsEnabled = $true
}

# Abre a janela. $AoAplicar recebe o registro salvo quando o usuário clica em "Usar este resultado".
function Show-JanelaBios {
    param($Sistema, $Dono, [scriptblock]$AoAplicar, [string]$Url)
    Initialize-WebView2

    $j = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $Script:XamlBios))
    $c = @{}
    foreach ($n in 'txtPlaca', 'txtInstalada', 'txtEncontrada', 'txtUrl', 'txtDica', 'hospedeiro',
                   'btnAplicar', 'btnFora', 'btnFechar', 'btnIr', 'btnVoltar') { $c[$n] = $j.FindName($n) }

    $fab, $mod = Get-FabricanteModelo -Sistema $Sistema
    $c.txtPlaca.Text = "$fab $mod" + $(if ($Sistema.PlacaModelo -and $Sistema.PlacaModelo -ne $mod) { "  ·  placa-mãe $($Sistema.PlacaFabricante) $($Sistema.PlacaModelo)" } else { '' })
    $c.txtInstalada.Text = "BIOS instalada: $($Sistema.BiosVersao) ($(Format-Data $Sistema.BiosData))"
    $c.txtEncontrada.Text = 'Carregando a página do fabricante...'

    $wv = New-Object Microsoft.Web.WebView2.Wpf.WebView2
    $props = New-Object Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties
    $props.UserDataFolder = Join-Path $env:LOCALAPPDATA 'BuscaDriverOD\webview2-dados'
    $wv.CreationProperties = $props
    $c.hospedeiro.Child = $wv

    if (-not $Url) { $Url = Get-UrlBiosSite -Sistema $Sistema }
    $Script:Bios = @{
        Janela = $j; WebView = $wv; Controles = $c; Sistema = $Sistema; Tarefa = $null; Melhor = $null; Url = $Url
        InstaladaNormalizada = (ConvertTo-VersaoBiosNormalizada $Sistema.BiosVersao $Sistema.Marca)
        AoAplicar = $AoAplicar
    }

    $wv.Add_CoreWebView2InitializationCompleted({
        param($s, $e)
        if (-not $e.IsSuccess) {
            $Script:Bios.Controles.txtEncontrada.Text = "Não foi possível iniciar o navegador embutido: $($e.InitializationException.Message)"
        }
    })
    $wv.Add_NavigationStarting({ $Script:Bios.Tarefa = $null; $Script:Bios.Melhor = $null; $Script:Bios.Controles.btnAplicar.IsEnabled = $false })

    $Script:Bios.IrPara = {
        $t = $Script:Bios.Controles.txtUrl.Text.Trim()
        if (-not $t) { return }
        if ($t -notmatch '^https?://') { $t = 'https://' + $t }
        try { $Script:Bios.WebView.Source = [uri]$t } catch { }
    }
    $c.btnIr.Add_Click({ & $Script:Bios.IrPara })
    $c.txtUrl.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { & $Script:Bios.IrPara } })
    $c.btnVoltar.Add_Click({ if ($Script:Bios.WebView.CanGoBack) { $Script:Bios.WebView.GoBack() } })
    $c.btnFora.Add_Click({ if ($Script:Bios.Url) { Start-Process $Script:Bios.Url } })
    $c.btnFechar.Add_Click({ $Script:Bios.Janela.Close() })
    $c.btnAplicar.Add_Click({
        $b = $Script:Bios
        if (-not $b.Melhor) { return }
        Save-BiosLida -Sistema $b.Sistema -Versao $b.Melhor.Versao -Data $b.Melhor.Data -Url $b.Url
        $lida = Get-BiosLida -Sistema $b.Sistema
        if ($b.AoAplicar) { & $b.AoAplicar $lida }
        $b.Janela.Close()
    })

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromSeconds(2)
    $timer.Add_Tick({ Update-LeituraBios })
    $Script:Bios.Timer = $timer

    $j.Add_Closed({
        $Script:Bios.Timer.Stop()
        try { $Script:Bios.WebView.Dispose() } catch { }
    })

    $c.txtUrl.Text = $Url
    $wv.Source = [uri]$Url
    $timer.Start()
    if ($Dono) { $j.Owner = $Dono }
    [void]$j.ShowDialog()
}
