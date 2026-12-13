#Requires -Version 5.1
<#
.SYNOPSIS
    BuscaDriverOD: identifica o hardware do PC e verifica se cada driver está na versão mais atual.

.DESCRIPTION
    1. Lê o hardware e os drivers instalados (WMI/CIM): BIOS, chipset, vídeo, áudio,
       rede Ethernet, Wi-Fi, Bluetooth, armazenamento e USB, além de dispositivos sem driver.
    2. Consulta o Windows Update (catálogo da Microsoft) atrás de drivers mais novos
       para cada dispositivo, ligando pelo Hardware ID.
    3. Mostra tudo numa janela, com o status de cada driver, links para o site do
       fabricante e o Catálogo do Microsoft Update, exportação em HTML e instalação
       das atualizações encontradas.

.PARAMETER SemInterface
    Não abre a janela: faz a varredura, grava o relatório HTML e abre no navegador.

.PARAMETER Saida
    Caminho do relatório HTML no modo -SemInterface. Padrão: Área de Trabalho.

.PARAMETER Offline
    Não consulta o Windows Update (só faz o inventário).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -STA -File .\BuscaDriverOD.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\BuscaDriverOD.ps1 -SemInterface
#>
[CmdletBinding()]
param(
    [switch]$SemInterface,
    [string]$Saida,
    [switch]$Offline
)

$ErrorActionPreference = 'Stop'
$Script:Versao = '2.0.0'

# =====================================================================================
#  NÚCLEO (lib\Nucleo.ps1) e CONECTORES DOS FABRICANTES (lib\Fontes.ps1)
# =====================================================================================
$Script:Raiz = $PSScriptRoot
$Script:ArquivosNucleo = @((Join-Path $PSScriptRoot 'lib\Nucleo.ps1'), (Join-Path $PSScriptRoot 'lib\Fontes.ps1'))
# Na runspace o código entra como texto (assim não depende da política de execução para arquivos).
$Script:CarregarNucleo = ($Script:ArquivosNucleo | ForEach-Object { [IO.File]::ReadAllText($_, [Text.Encoding]::UTF8) }) -join "`n"

# =====================================================================================
#  RELATÓRIO HTML
# =====================================================================================
function ConvertTo-HtmlSeguro { param($Texto) [System.Net.WebUtility]::HtmlEncode([string]$Texto) }

function Format-Data {
    param($Data)
    if ($Data) { try { return ([datetime]$Data).ToString('dd/MM/yyyy') } catch { return [string]$Data } }
    return ''
}

function New-RelatorioHtml {
    param($Resultado)
    $S = $Resultado.Sistema
    $itens = @($Resultado.Itens)
    $cont = @{ update = 0; ok = 0; falta = 0; generico = 0; info = 0; possivel = 0 }
    foreach ($i in $itens) { if ($cont.ContainsKey($i.Nivel)) { $cont[$i.Nivel]++ } }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append(@"
<!DOCTYPE html>
<html lang="pt-BR"><head><meta charset="utf-8">
<title>BuscaDriverOD - $(ConvertTo-HtmlSeguro $S.Computador)</title>
<style>
 body{font-family:'Segoe UI',Arial,sans-serif;margin:0;background:#f4f6f9;color:#1f2933}
 header{background:#1f3a5f;color:#fff;padding:24px 32px}
 header h1{margin:0 0 6px;font-size:22px} header p{margin:2px 0;opacity:.9;font-size:13px}
 main{padding:24px 32px}
 .cards{display:flex;gap:12px;flex-wrap:wrap;margin-bottom:24px}
 .card{background:#fff;border-radius:8px;padding:14px 18px;min-width:150px;box-shadow:0 1px 3px rgba(0,0,0,.08)}
 .card b{display:block;font-size:26px} .card span{font-size:12px;color:#52606d}
 h2{font-size:16px;margin:28px 0 8px;color:#1f3a5f}
 table{width:100%;border-collapse:collapse;background:#fff;border-radius:8px;overflow:hidden;box-shadow:0 1px 3px rgba(0,0,0,.08);font-size:13px}
 th{background:#e4e9f0;text-align:left;padding:8px 10px;font-weight:600}
 td{padding:8px 10px;border-top:1px solid #edf0f4;vertical-align:top}
 .pill{display:inline-block;padding:2px 8px;border-radius:10px;font-size:12px;font-weight:600;white-space:nowrap}
 .ok{background:#e3f6e8;color:#1e7b34}.update{background:#fff0d9;color:#a15c00}.falta{background:#fde3e3;color:#b42318}
 .generico{background:#fdf6d8;color:#8a6d00}.possivel{background:#fdebd3;color:#b45309}.info{background:#e6eefb;color:#1d4ed8}
 .obs{color:#52606d;font-size:12px} .hw{font-family:Consolas,monospace;font-size:11px;color:#7b8794}
 a{color:#1d4ed8;text-decoration:none} a:hover{text-decoration:underline}
 footer{padding:16px 32px;color:#7b8794;font-size:12px}
</style></head><body>
<header>
 <h1>Drivers de $(ConvertTo-HtmlSeguro $S.Computador)</h1>
 <p>$(ConvertTo-HtmlSeguro "$($S.Fabricante) $($S.Modelo)") &middot; Placa-mãe: $(ConvertTo-HtmlSeguro "$($S.PlacaFabricante) $($S.PlacaModelo)") &middot; Série: $(ConvertTo-HtmlSeguro $S.Serial)</p>
 <p>$(ConvertTo-HtmlSeguro $S.Windows) &middot; $(ConvertTo-HtmlSeguro $S.Processador) &middot; $($S.MemoriaGB) GB de RAM</p>
 <p>BIOS $(ConvertTo-HtmlSeguro $S.BiosVersao) de $(Format-Data $S.BiosData) &middot; Verificado em $(([datetime]$Resultado.Data).ToString('dd/MM/yyyy HH:mm'))</p>
</header><main>
"@)
    if ($Resultado.ErroWU) {
        [void]$sb.Append("<p class='pill falta'>$(ConvertTo-HtmlSeguro $Resultado.ErroWU)</p>")
    } elseif (-not $Resultado.Online) {
        [void]$sb.Append("<p class='pill info'>Windows Update e sites dos fabricantes não consultados (modo offline).</p>")
    }
    if (@($Resultado.Fontes).Count) {
        $textoFontes = (@($Resultado.Fontes) | ForEach-Object {
            $icone = switch ($_.Status) { 'ok' { '&#10003;' } 'erro' { '&#10007;' } default { '&#8505;' } }
            "<span title='$(ConvertTo-HtmlSeguro $_.Mensagem)'>$icone $(ConvertTo-HtmlSeguro $_.Nome)</span>"
        }) -join ' &nbsp; '
        [void]$sb.Append("<p class='obs'>Fontes consultadas: &#10003; Windows Update &nbsp; $textoFontes</p>")
        foreach ($f in @($Resultado.Fontes | Where-Object { $_.Status -ne 'ok' })) {
            [void]$sb.Append("<p class='obs'><b>$(ConvertTo-HtmlSeguro $f.Nome):</b> $(ConvertTo-HtmlSeguro $f.Mensagem)</p>")
        }
    }
    [void]$sb.Append(@"
<div class="cards">
 <div class="card"><b style="color:#a15c00">$($cont.update)</b><span>atualizações disponíveis</span></div>
 <div class="card"><b style="color:#1e7b34">$($cont.ok)</b><span>em dia</span></div>
 <div class="card"><b style="color:#b45309">$($cont.possivel)</b><span>possíveis atualizações</span></div>
 <div class="card"><b style="color:#8a6d00">$($cont.generico)</b><span>com driver genérico</span></div>
 <div class="card"><b style="color:#b42318">$($cont.falta)</b><span>sem driver / com erro</span></div>
 <div class="card"><b style="color:#1d4ed8">$($cont.info)</b><span>conferir manualmente</span></div>
</div>
"@)
    foreach ($g in ($itens | Group-Object Categoria | Sort-Object { $_.Group[0].Ordem })) {
        [void]$sb.Append("<h2>$(ConvertTo-HtmlSeguro $g.Name) ($($g.Count))</h2><table><tr><th>Dispositivo</th><th>Instalado</th><th>Disponível</th><th>Status</th><th>Observação</th><th>Links</th></tr>")
        foreach ($i in $g.Group) {
            $links = @()
            if ($i.LinkFabricante) { $links += "<a href='$(ConvertTo-HtmlSeguro $i.LinkFabricante)' target='_blank'>Fabricante</a>" }
            if ($i.LinkDownload)   { $links += "<a href='$(ConvertTo-HtmlSeguro $i.LinkDownload)' target='_blank'>Baixar ($(ConvertTo-HtmlSeguro $i.FonteFabricante))</a>" }
            if ($i.LinkCatalogo)   { $links += "<a href='$(ConvertTo-HtmlSeguro $i.LinkCatalogo)' target='_blank'>Catálogo MS</a>" }
            $disp = if ($i.VersaoDisponivel -or $i.DataDisponivel) { "$(ConvertTo-HtmlSeguro $i.VersaoDisponivel)<br><span class='obs'>$(Format-Data $i.DataDisponivel) $(ConvertTo-HtmlSeguro $i.TamanhoMB)<br>$(ConvertTo-HtmlSeguro $i.Fonte)</span>" } else { '&mdash;' }
            [void]$sb.Append(@"
<tr><td><b>$(ConvertTo-HtmlSeguro $i.Dispositivo)</b><br><span class='obs'>$(ConvertTo-HtmlSeguro $i.Fabricante) &middot; driver: $(ConvertTo-HtmlSeguro $i.Provedor)</span><br><span class='hw'>$(ConvertTo-HtmlSeguro $i.HardwareId)</span></td>
<td>$(ConvertTo-HtmlSeguro $i.VersaoInstalada)<br><span class='obs'>$(Format-Data $i.DataInstalada)</span></td>
<td>$disp</td>
<td><span class='pill $($i.Nivel)'>$(ConvertTo-HtmlSeguro $i.Status)</span></td>
<td class='obs'>$(ConvertTo-HtmlSeguro $i.Observacao)</td>
<td>$($links -join '<br>')</td></tr>
"@)
        }
        [void]$sb.Append('</table>')
    }
    [void]$sb.Append(@"
</main><footer>BuscaDriverOD $($Script:Versao). As versões são comparadas com o Windows Update e com os catálogos dos fabricantes (NVIDIA, AMD, Dell, HP, Lenovo e ASUS).
"Possível atualização" aparece quando o fabricante usa outra numeração e só a data indica que há algo mais novo. MSI, Gigabyte, ASRock e Intel não têm consulta automática: use os links.</footer>
</body></html>
"@)
    return $sb.ToString()
}

function Test-Administrador {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# =====================================================================================
#  MODO SEM INTERFACE
# =====================================================================================
if ($SemInterface) {
    foreach ($a in $Script:ArquivosNucleo) { . $a }
    Write-Host "BuscaDriverOD $Script:Versao" -ForegroundColor Green
    $res = Invoke-Varredura -Online (-not $Offline)
    if ($res.ErroWU) { Write-Warning $res.ErroWU }
    foreach ($f in @($res.Fontes)) { Write-Host ("  Fonte {0}: {1} ({2})" -f $f.Nome, $f.Status, $f.Mensagem) }
    $res.Itens | Format-Table Categoria, Dispositivo, VersaoInstalada, VersaoDisponivel, Fonte, Status -AutoSize | Out-Host
    if (-not $Saida) {
        $Saida = Join-Path ([Environment]::GetFolderPath('Desktop')) ("BuscaDriverOD-{0}-{1}.html" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmm'))
    }
    [System.IO.File]::WriteAllText($Saida, (New-RelatorioHtml -Resultado $res), (New-Object System.Text.UTF8Encoding($true)))
    Write-Host "Relatório salvo em: $Saida" -ForegroundColor Green
    Start-Process $Saida
    return
}

# =====================================================================================
#  INTERFACE (WPF)
# =====================================================================================
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
# Na janela as funções do núcleo também são usadas (BIOS no site); a varredura roda na runspace.
foreach ($a in $Script:ArquivosNucleo) { . $a }
. (Join-Path $PSScriptRoot 'lib\Navegador.ps1')

if (-not ('BuscaDriverOD.Linha2' -as [type])) {
    Add-Type -TypeDefinition @'
namespace BuscaDriverOD {
    public class Linha2 {
        public int Ordem { get; set; }
        public string Categoria { get; set; }
        public string Dispositivo { get; set; }
        public string Fabricante { get; set; }
        public string Provedor { get; set; }
        public string VersaoInstalada { get; set; }
        public string DataInstalada { get; set; }
        public string VersaoDisponivel { get; set; }
        public string DataDisponivel { get; set; }
        public string Status { get; set; }
        public string Nivel { get; set; }
        public string Observacao { get; set; }
        public string HardwareId { get; set; }
        public string Inf { get; set; }
        public string LinkCatalogo { get; set; }
        public string LinkFabricante { get; set; }
        public string UpdateId { get; set; }
        public string TituloAtualizacao { get; set; }
        public string TamanhoMB { get; set; }
        public string Fonte { get; set; }
        public string FonteFabricante { get; set; }
        public string VersaoFabricante { get; set; }
        public string LinkDownload { get; set; }
    }
}
'@
}

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="BuscaDriverOD - drivers do seu PC" Width="1240" Height="760" MinWidth="900" MinHeight="500"
        WindowStartupLocation="CenterScreen" Background="#F4F6F9" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Padding" Value="14,6"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Background" Value="White"/>
      <Setter Property="BorderBrush" Value="#C5CDD8"/>
      <Setter Property="Cursor" Value="Hand"/>
    </Style>
  </Window.Resources>
  <DockPanel>
    <Border DockPanel.Dock="Top" Background="#1F3A5F" Padding="20,14">
      <StackPanel>
        <TextBlock Text="BuscaDriverOD" Foreground="White" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="txtSistema" Foreground="#D6E2F0" Margin="0,4,0,0" TextWrapping="Wrap" Text="Clique em Verificar agora para identificar o hardware."/>
      </StackPanel>
    </Border>

    <Border DockPanel.Dock="Top" Padding="20,12,20,8">
      <DockPanel>
        <StackPanel Orientation="Horizontal" DockPanel.Dock="Left">
          <Button x:Name="btnVerificar" Content="Verificar agora" FontWeight="SemiBold" Background="#2563EB" Foreground="White" BorderBrush="#2563EB"/>
          <Button x:Name="btnInstalar" Content="Instalar atualizações" IsEnabled="False"/>
          <Button x:Name="btnFabricante" Content="Site do fabricante"/>
          <Button x:Name="btnCatalogo" Content="Catálogo Microsoft"/>
          <Button x:Name="btnSuporte" Content="Suporte do PC"/>
          <Button x:Name="btnBaixar" Content="Baixar do fabricante"/>
          <Button x:Name="btnBiosSite" Content="BIOS no site"/>
          <Button x:Name="btnExportar" Content="Exportar HTML" IsEnabled="False"/>
        </StackPanel>
        <CheckBox x:Name="chkOnline" Content="Consultar o Windows Update" IsChecked="True" VerticalAlignment="Center" HorizontalAlignment="Right"/>
      </DockPanel>
    </Border>

    <Border DockPanel.Dock="Top" Padding="20,0,20,8">
      <TextBlock x:Name="txtResumo" FontSize="14" FontWeight="SemiBold" Foreground="#1F2933"/>
    </Border>

    <Border DockPanel.Dock="Bottom" Background="#E4E9F0" Padding="20,6">
      <DockPanel>
        <ProgressBar x:Name="barra" Width="160" Height="12" DockPanel.Dock="Right" IsIndeterminate="False" Visibility="Hidden"/>
        <TextBlock x:Name="txtStatus" Text="Pronto." VerticalAlignment="Center"/>
      </DockPanel>
    </Border>

    <Border DockPanel.Dock="Bottom" Padding="20,4,20,8">
      <TextBox x:Name="txtDetalhe" IsReadOnly="True" TextWrapping="Wrap" Height="78" VerticalScrollBarVisibility="Auto"
               Background="White" BorderBrush="#C5CDD8" FontSize="12" Text="Selecione um dispositivo para ver os detalhes."/>
    </Border>

    <DataGrid x:Name="grid" Margin="20,0,20,4" AutoGenerateColumns="False" IsReadOnly="True" CanUserAddRows="False"
              SelectionMode="Extended" HeadersVisibility="Column" GridLinesVisibility="Horizontal"
              HorizontalGridLinesBrush="#EDF0F4" Background="White" BorderBrush="#C5CDD8" RowHeaderWidth="0"
              VirtualizingPanel.IsVirtualizingWhenGrouping="True">
      <DataGrid.RowStyle>
        <Style TargetType="DataGridRow">
          <Style.Triggers>
            <DataTrigger Binding="{Binding Nivel}" Value="update"><Setter Property="Background" Value="#FFF4E5"/></DataTrigger>
            <DataTrigger Binding="{Binding Nivel}" Value="falta"><Setter Property="Background" Value="#FDECEC"/></DataTrigger>
            <DataTrigger Binding="{Binding Nivel}" Value="generico"><Setter Property="Background" Value="#FDF9E6"/></DataTrigger>
            <DataTrigger Binding="{Binding Nivel}" Value="possivel"><Setter Property="Background" Value="#FEF3E2"/></DataTrigger>
          </Style.Triggers>
        </Style>
      </DataGrid.RowStyle>
      <DataGrid.GroupStyle>
        <GroupStyle>
          <GroupStyle.ContainerStyle>
            <Style TargetType="{x:Type GroupItem}">
              <Setter Property="Template">
                <Setter.Value>
                  <ControlTemplate TargetType="{x:Type GroupItem}">
                    <Expander IsExpanded="True" Background="#EEF2F7" BorderThickness="0" Padding="0">
                      <Expander.Header>
                        <StackPanel Orientation="Horizontal" Margin="2,4">
                          <TextBlock Text="{Binding Name}" FontWeight="Bold" FontSize="14" Foreground="#1F3A5F"/>
                          <TextBlock Text="{Binding ItemCount, StringFormat='({0})'}" Foreground="#52606D" Margin="6,0,0,0"/>
                        </StackPanel>
                      </Expander.Header>
                      <ItemsPresenter/>
                    </Expander>
                  </ControlTemplate>
                </Setter.Value>
              </Setter>
            </Style>
          </GroupStyle.ContainerStyle>
        </GroupStyle>
      </DataGrid.GroupStyle>
      <DataGrid.Columns>
        <DataGridTextColumn Header="Dispositivo" Binding="{Binding Dispositivo}" Width="2.4*"/>
        <DataGridTextColumn Header="Versão instalada" Binding="{Binding VersaoInstalada}" Width="1.1*"/>
        <DataGridTextColumn Header="Data" Binding="{Binding DataInstalada}" Width="85"/>
        <DataGridTextColumn Header="Versão disponível" Binding="{Binding VersaoDisponivel}" Width="1.1*"/>
        <DataGridTextColumn Header="Data" Binding="{Binding DataDisponivel}" Width="85"/>
        <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="160">
          <DataGridTextColumn.ElementStyle>
            <Style TargetType="TextBlock">
              <Setter Property="FontWeight" Value="SemiBold"/>
              <Style.Triggers>
                <DataTrigger Binding="{Binding Nivel}" Value="ok"><Setter Property="Foreground" Value="#1E7B34"/></DataTrigger>
                <DataTrigger Binding="{Binding Nivel}" Value="update"><Setter Property="Foreground" Value="#A15C00"/></DataTrigger>
                <DataTrigger Binding="{Binding Nivel}" Value="falta"><Setter Property="Foreground" Value="#B42318"/></DataTrigger>
                <DataTrigger Binding="{Binding Nivel}" Value="generico"><Setter Property="Foreground" Value="#8A6D00"/></DataTrigger>
                <DataTrigger Binding="{Binding Nivel}" Value="possivel"><Setter Property="Foreground" Value="#B45309"/></DataTrigger>
                <DataTrigger Binding="{Binding Nivel}" Value="info"><Setter Property="Foreground" Value="#1D4ED8"/></DataTrigger>
              </Style.Triggers>
            </Style>
          </DataGridTextColumn.ElementStyle>
        </DataGridTextColumn>
        <DataGridTextColumn Header="Fonte" Binding="{Binding Fonte}" Width="110"/>
        <DataGridTextColumn Header="Driver de" Binding="{Binding Provedor}" Width="1*"/>
      </DataGrid.Columns>
    </DataGrid>
  </DockPanel>
</Window>
'@

$janela = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($nome in 'txtSistema', 'txtResumo', 'txtStatus', 'txtDetalhe', 'barra', 'grid', 'chkOnline',
                  'btnVerificar', 'btnInstalar', 'btnFabricante', 'btnCatalogo', 'btnSuporte', 'btnBaixar', 'btnBiosSite', 'btnExportar') {
    $ui[$nome] = $janela.FindName($nome)
}

$Script:SyncBD    = [hashtable]::Synchronized(@{ Status = '' })
$Script:Tarefa    = $null
$Script:Resultado = $null
$Script:Admin     = Test-Administrador

function Set-Ocupado {
    param([bool]$Ocupado)
    foreach ($b in 'btnVerificar', 'btnInstalar', 'btnExportar', 'chkOnline') { $ui[$b].IsEnabled = -not $Ocupado }
    if (-not $Ocupado) {
        $temUpdate = $Script:Resultado -and @($Script:Resultado.Itens | Where-Object { $_.UpdateId }).Count -gt 0
        $ui.btnInstalar.IsEnabled = [bool]$temUpdate
        $ui.btnExportar.IsEnabled = [bool]$Script:Resultado
    }
    $ui.barra.IsIndeterminate = $Ocupado
    $ui.barra.Visibility = if ($Ocupado) { 'Visible' } else { 'Hidden' }
    $janela.Cursor = if ($Ocupado) { [System.Windows.Input.Cursors]::AppStarting } else { $null }
}

# Roda um comando do núcleo numa runspace separada; $AoTerminar recebe o resultado.
function Start-Tarefa {
    param([string]$Comando, [hashtable]$Variaveis, [scriptblock]$AoTerminar)
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('SyncBD', $Script:SyncBD)
    $rs.SessionStateProxy.SetVariable('Versao', $Script:Versao)
    if ($Variaveis) { foreach ($k in $Variaveis.Keys) { $rs.SessionStateProxy.SetVariable($k, $Variaveis[$k]) } }
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript('$Script:Versao = $Versao' + "`n" + $Script:CarregarNucleo + "`n" + $Comando)
    $Script:Tarefa = @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); AoTerminar = $AoTerminar }
    Set-Ocupado $true
    $Script:Timer.Start()
}

$Script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$Script:Timer.Interval = [TimeSpan]::FromMilliseconds(300)
$Script:Timer.Add_Tick({
    if ($Script:SyncBD.Status) { $ui.txtStatus.Text = $Script:SyncBD.Status }
    $t = $Script:Tarefa
    if (-not $t -or -not $t.Handle.IsCompleted) { return }
    $Script:Timer.Stop()
    $Script:Tarefa = $null
    $saida = $null; $erro = $null
    try {
        $saida = $t.PS.EndInvoke($t.Handle)
        if ($t.PS.HadErrors -and -not $saida) { $erro = ($t.PS.Streams.Error | Select-Object -First 1).ToString() }
    } catch { $erro = $_.Exception.InnerException.Message; if (-not $erro) { $erro = $_.Exception.Message } }
    finally { $t.PS.Dispose(); $t.RS.Close(); $t.RS.Dispose() }
    Set-Ocupado $false
    if ($erro) {
        $ui.txtStatus.Text = "Erro: $erro"
        [System.Windows.MessageBox]::Show($erro, 'BuscaDriverOD', 'OK', 'Error') | Out-Null
        return
    }
    $valor = $null; if ($saida -and $saida.Count) { $valor = $saida[$saida.Count - 1] }
    & $t.AoTerminar $valor
})

function Show-Resultado {
    param($Res)
    $Script:Resultado = $Res
    $S = $Res.Sistema
    $ui.txtSistema.Text = "{0} {1}  ·  Placa-mãe: {2} {3}  ·  BIOS {4} ({5})`n{6}  ·  {7}  ·  {8} GB de RAM" -f `
        $S.Fabricante, $S.Modelo, $S.PlacaFabricante, $S.PlacaModelo, $S.BiosVersao, (Format-Data $S.BiosData), $S.Windows, $S.Processador, $S.MemoriaGB

    $lista = New-Object System.Collections.ObjectModel.ObservableCollection[BuscaDriverOD.Linha2]
    foreach ($i in $Res.Itens) {
        $l = New-Object BuscaDriverOD.Linha2
        $l.Ordem = [int]$i.Ordem; $l.Categoria = $i.Categoria; $l.Dispositivo = $i.Dispositivo
        $l.Fabricante = $i.Fabricante; $l.Provedor = $i.Provedor
        $l.VersaoInstalada = $i.VersaoInstalada; $l.DataInstalada = Format-Data $i.DataInstalada
        $l.VersaoDisponivel = $i.VersaoDisponivel; $l.DataDisponivel = Format-Data $i.DataDisponivel
        $l.Status = $i.Status; $l.Nivel = $i.Nivel; $l.Observacao = $i.Observacao
        $l.HardwareId = $i.HardwareId; $l.Inf = $i.Inf
        $l.LinkCatalogo = $i.LinkCatalogo; $l.LinkFabricante = $i.LinkFabricante
        $l.UpdateId = $i.UpdateId; $l.TituloAtualizacao = $i.TituloAtualizacao; $l.TamanhoMB = $i.TamanhoMB
        $l.Fonte = $i.Fonte; $l.FonteFabricante = $i.FonteFabricante; $l.VersaoFabricante = $i.VersaoFabricante; $l.LinkDownload = $i.LinkDownload
        $lista.Add($l)
    }
    $view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($lista)
    $view.GroupDescriptions.Clear()
    $view.GroupDescriptions.Add((New-Object System.Windows.Data.PropertyGroupDescription 'Categoria'))
    $ui.grid.ItemsSource = $view

    $c = @{ update = 0; ok = 0; falta = 0; generico = 0; info = 0; possivel = 0 }
    foreach ($i in $Res.Itens) { if ($c.ContainsKey($i.Nivel)) { $c[$i.Nivel]++ } }
    $resumo = "{0} atualização(ões)  ·  {1} possível(is)  ·  {2} em dia  ·  {3} com driver genérico  ·  {4} sem driver/com erro  ·  {5} para conferir" -f `
        $c.update, $c.possivel, $c.ok, $c.generico, $c.falta, $c.info
    if (@($Res.Fontes).Count) {
        $resumo += "`nFontes: Windows Update ✓   " + ((@($Res.Fontes) | ForEach-Object {
            $marca = switch ($_.Status) { 'ok' { '✓' } 'erro' { '✗' } default { '(só link)' } }
            "$($_.Nome) $marca"
        }) -join '   ')
    }
    $ui.txtResumo.Text = $resumo
    $problemas = @($Res.Fontes | Where-Object { $_.Status -eq 'erro' } | ForEach-Object { "$($_.Nome): $($_.Mensagem)" })
    $ui.txtStatus.Text = if ($Res.ErroWU) { $Res.ErroWU }
                         elseif (-not $Res.Online) { "Inventário concluído (Windows Update e fabricantes não consultados)." }
                         elseif ($problemas.Count) { "Concluído, mas com falha em: " + ($problemas -join ' | ') }
                         else { "Verificação concluída em $(([datetime]$Res.Data).ToString('dd/MM/yyyy HH:mm')). O Windows Update ofereceu $($Res.TotalWU) driver(s)." }
    Set-Ocupado $false
}

function Open-Link {
    param([string]$Url)
    if ($Url) { Start-Process $Url } else { $ui.txtStatus.Text = 'Nenhum link para este item.' }
}

# --- Eventos ----------------------------------------------------------------------
$ui.btnVerificar.Add_Click({
    $online = [bool]$ui.chkOnline.IsChecked
    Start-Tarefa -Comando "Invoke-Varredura -Online `$$online" -AoTerminar { param($r) if ($r) { Show-Resultado $r } }
})

$ui.btnInstalar.Add_Click({
    $selecionados = @($ui.grid.SelectedItems | Where-Object { $_.UpdateId })
    if (-not $selecionados.Count) { $selecionados = @($ui.grid.ItemsSource | Where-Object { $_.UpdateId }) }
    if (-not $selecionados.Count) { return }
    if (-not $Script:Admin) {
        [System.Windows.MessageBox]::Show("Para instalar drivers, abra o programa como administrador (use o Iniciar.bat).", 'BuscaDriverOD', 'OK', 'Warning') | Out-Null
        return
    }
    $lista = ($selecionados | ForEach-Object { "• $($_.Dispositivo)  →  $($_.VersaoDisponivel)" }) -join "`n"
    $msg = "Instalar $($selecionados.Count) driver(s) pelo Windows Update?`n`n$lista`n`nRecomendo criar um ponto de restauração antes. Pode ser preciso reiniciar o PC."
    if ([System.Windows.MessageBox]::Show($msg, 'Confirmar instalação', 'YesNo', 'Question') -ne 'Yes') { return }
    $ids = [string[]]@($selecionados | ForEach-Object { $_.UpdateId } | Select-Object -Unique)
    Start-Tarefa -Comando 'Install-AtualizacoesWU -Ids $IdsInstalar' -Variaveis @{ IdsInstalar = $ids } -AoTerminar {
        param($r)
        if (-not $r) { return }
        $texto = ($r.Itens | ForEach-Object { "• $($_.Titulo): $($_.Resultado)" }) -join "`n"
        if ($r.Reiniciar) { $texto += "`n`nReinicie o PC para concluir a instalação." }
        [System.Windows.MessageBox]::Show($texto, 'Resultado da instalação', 'OK', 'Information') | Out-Null
        $ui.btnVerificar.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    }
})

$ui.btnFabricante.Add_Click({
    $i = $ui.grid.SelectedItem
    if ($i) { Open-Link $i.LinkFabricante } elseif ($Script:Resultado) { Open-Link $Script:Resultado.Sistema.LinkSuporte }
    else { $ui.txtStatus.Text = 'Selecione um dispositivo.' }
})

$ui.btnCatalogo.Add_Click({
    $i = $ui.grid.SelectedItem
    if ($i) { Open-Link $i.LinkCatalogo } else { Open-Link 'https://www.catalog.update.microsoft.com/' }
})

# Conferir a BIOS no site do fabricante (navegador embutido) e aplicar o resultado na lista.
function Update-BiosNaGrade {
    param($Lida)
    if (-not $Lida -or -not $Script:Resultado) { return }
    $S = $Script:Resultado.Sistema
    $item = $Script:Resultado.Itens | Where-Object { $_.Tipo -eq 'bios' } | Select-Object -First 1
    if (-not $item) { return }
    $item.Status = 'Confira no fabricante'; $item.Nivel = 'info'; $item.Observacao = ''
    $item.VersaoDisponivel = ''; $item.DataDisponivel = $null; $item.Fonte = ''
    Merge-Fabricantes -Itens @($item) -Achados @(New-AchadoBiosLida -Sistema $S -Lida $Lida) -Sistema $S
    Show-Resultado $Script:Resultado
    $ui.txtStatus.Text = "BIOS conferida no site: $($Lida.Versao). Fica salvo e entra nas próximas verificações."
}

function Open-BiosNoSite {
    $S = if ($Script:Resultado) { $Script:Resultado.Sistema } else { Get-InfoSistema }
    try {
        $ui.txtStatus.Text = 'Preparando o navegador embutido (na primeira vez baixa o WebView2 da Microsoft)...'
        $janela.Cursor = [System.Windows.Input.Cursors]::Wait
        Show-JanelaBios -Sistema $S -Dono $janela -AoAplicar { param($lida) Update-BiosNaGrade $lida }
        $ui.txtStatus.Text = 'Pronto.'
    } catch {
        $ui.txtStatus.Text = "Navegador embutido: $($_.Exception.Message)"
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'BuscaDriverOD', 'OK', 'Warning') | Out-Null
    } finally {
        $janela.Cursor = $null
    }
}

$ui.btnBiosSite.Add_Click({ Open-BiosNoSite })

$ui.btnBaixar.Add_Click({
    $i = $ui.grid.SelectedItem
    if (-not $i) { $ui.txtStatus.Text = 'Selecione um dispositivo.'; return }
    if ($i.LinkDownload) { Open-Link $i.LinkDownload }
    else { $ui.txtStatus.Text = 'Este item não tem download direto do fabricante. Use "Site do fabricante".' }
})

$ui.btnSuporte.Add_Click({
    if ($Script:Resultado) { Open-Link $Script:Resultado.Sistema.LinkSuporte }
    else { $ui.txtStatus.Text = 'Faça a verificação primeiro.' }
})

$ui.btnExportar.Add_Click({
    if (-not $Script:Resultado) { return }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = 'Página HTML (*.html)|*.html'
    $dlg.FileName = "BuscaDriverOD-{0}-{1}.html" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmm')
    if ($dlg.ShowDialog($janela)) {
        [System.IO.File]::WriteAllText($dlg.FileName, (New-RelatorioHtml -Resultado $Script:Resultado), (New-Object System.Text.UTF8Encoding($true)))
        $ui.txtStatus.Text = "Relatório salvo em $($dlg.FileName)"
        Start-Process $dlg.FileName
    }
})

$ui.grid.Add_SelectionChanged({
    $i = $ui.grid.SelectedItem
    if (-not $i) { return }
    $partes = @("$($i.Dispositivo)  —  $($i.Status)")
    if ($i.Observacao) { $partes += $i.Observacao }
    if ($i.VersaoFabricante) { $partes += "Site da $($i.FonteFabricante): versão $($i.VersaoFabricante)" + $(if ($i.LinkDownload) { "   ·   download: $($i.LinkDownload)" } else { '' }) }
    $partes += "Fabricante: $($i.Fabricante)   ·   Hardware ID: $($i.HardwareId)" + $(if ($i.Inf) { "   ·   INF: $($i.Inf)" } else { '' })
    $ui.txtDetalhe.Text = $partes -join "`n"
})

$ui.grid.Add_MouseDoubleClick({
    $i = $ui.grid.SelectedItem
    if (-not $i) { return }
    if ($i.Categoria -eq 'BIOS / Firmware' -and $i.Dispositivo -like 'BIOS / UEFI*') { Open-BiosNoSite } else { Open-Link $i.LinkFabricante }
})

$janela.Add_ContentRendered({
    if (-not $Script:Admin) {
        $ui.txtStatus.Text = 'Rodando sem administrador: dá para verificar, mas não para instalar drivers.'
    }
    # Já começa verificando.
    $ui.btnVerificar.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
})

try {
    [void]$janela.ShowDialog()
} catch {
    [System.Windows.MessageBox]::Show("Erro inesperado: $($_.Exception.Message)", 'BuscaDriverOD', 'OK', 'Error') | Out-Null
}
