#Requires -Version 5.1
<#
.SYNOPSIS
    Canivete Suíço Odistinto: janela do kit do técnico (análise, drivers, programas e todos os módulos).

.DESCRIPTION
    Janela WPF com a identidade da Odistinto. Usa as funções do CanivetePC.ps1 (carregado em modo
    biblioteca) e do lib\Analise.ps1. Os módulos que ainda não têm tela própria abrem o menu
    correspondente do canivete numa janela de console.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -STA -File .\CaniveteOD.ps1
#>
[CmdletBinding()]
param()

$Script:VersaoApp = '2.0.0'
$Script:Raiz = $PSScriptRoot
$Script:PowerShellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

# =====================================================================================
#  ADMINISTRADOR E MODO STA (a janela WPF precisa dos dois)
# =====================================================================================
$ehSta = [Threading.Thread]::CurrentThread.GetApartmentState() -eq [Threading.ApartmentState]::STA
$ehAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $ehSta -or -not $ehAdmin) {
    $argumentos = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    try {
        if ($ehAdmin) { Start-Process -FilePath $Script:PowerShellExe -ArgumentList $argumentos }
        else { Start-Process -FilePath $Script:PowerShellExe -ArgumentList $argumentos -Verb RunAs }
    } catch {
        Add-Type -AssemblyName PresentationFramework
        [void][Windows.MessageBox]::Show('O Canivete Suíço precisa de permissão de administrador. Abra de novo e aceite o pedido do Windows.', 'Canivete Suíço Odistinto')
    }
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

# =====================================================================================
#  FUNÇÕES DO CANIVETE E DA ANÁLISE
#  Entram como texto (não dependem da política de execução); a runspace recebe o mesmo texto.
# =====================================================================================
$Script:TextoCanivete = [IO.File]::ReadAllText((Join-Path $Script:Raiz 'CanivetePC.ps1'), [Text.Encoding]::UTF8)
$Script:TextoAnalise  = [IO.File]::ReadAllText((Join-Path $Script:Raiz 'lib\Analise.ps1'), [Text.Encoding]::UTF8)
. ([scriptblock]::Create($Script:TextoCanivete)) -SoFuncoes
. ([scriptblock]::Create($Script:TextoAnalise))
$ErrorActionPreference = 'Continue'

$Script:Sync = [hashtable]::Synchronized(@{
    Etapa   = ''
    Log     = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
    LogInst = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
    Inst    = [hashtable]::Synchronized(@{})
})
$Sync = $Script:Sync
$Script:Tarefas = New-Object Collections.ArrayList
$Script:Analise = $null
$Script:Info = $null
$Script:Marcadores = New-Object Collections.ArrayList
$Script:ChipsEfeito = @{}
$Script:CartoesMetrica = @{}
$Script:FilaInst = @{}
$Script:LidosLog = 0
$Script:LidosLogInst = 0

# Módulos que, por enquanto, abrem o menu do canivete no console.
$Script:Modulos = [ordered]@{
    atualizacoes = @{ Titulo = 'Atualizações'; Menu = 'Menu-Updates'; Desc = 'Windows Update, drivers, programas e antivírus, num lugar só.'
        Itens = @('Windows Update (inclui produtos Microsoft)', 'Drivers pelo Windows Update e ferramentas Dell, Lenovo, HP, Intel, AMD e NVIDIA', 'Programas pelo winget, Chocolatey, Microsoft Store e Office', 'Assinaturas do Microsoft Defender', 'Atualizar tudo de uma vez') }
    reparar = @{ Titulo = 'Reparar o Windows'; Menu = 'Menu-Repair'; Desc = 'Ferramentas de reparo do sistema, do básico ao reparo completo automático.'
        Itens = @('Reparo completo automático', 'DISM (inclusive a partir de uma ISO) e SFC', 'CHKDSK e saúde dos discos', 'Reset do Windows Update, da rede, do spooler e da Store', 'Limpeza de temporários e teste de memória') }
    diagnostico = @{ Titulo = 'Diagnóstico de eventos'; Menu = 'Menu-Events'; Desc = 'Lê os eventos do Windows e explica o que é cada problema e o que fazer.'
        Itens = @('Diagnóstico rápido em semáforo', 'Telas azuis com o significado do código', 'Quedas de energia, erros de disco e apps que travam', 'Relatório HTML') }
    seguranca = @{ Titulo = 'Segurança'; Menu = 'Menu-Security'; Desc = 'Antivírus, antimalware e limpeza de programas indesejados.'
        Itens = @('Status de segurança (Defender, firewall, UAC, Secure Boot, TPM, BitLocker)', 'Verificações do Defender: rápida, completa e offline', 'Malwarebytes, AdwCleaner, MSERT, ESET Online Scanner, KVRT e Autoruns', 'Debloat com WinUtil, Win11Debloat e O&O ShutUp10++') }
    powershell = @{ Titulo = 'PowerShell 7'; Menu = 'Install-PowerShell7'; Desc = 'Instala ou atualiza o PowerShell 7 pela versão estável mais recente do GitHub.'
        Itens = @('Baixa direto do GitHub da Microsoft', 'Usa o winget se o download falhar') }
    linguagens = @{ Titulo = 'Python e Node.js'; Menu = 'Menu-Languages'; Desc = 'Lista as versões suportadas, consultadas online, e instala a que você escolher.'
        Itens = @('Python: versões com suporte, marcando a mais recente e a recomendada', 'Node.js: versões LTS e atual') }
    ativacao = @{ Titulo = 'Ativação do Windows'; Menu = 'Menu-Activation'; Desc = 'Ativação pelos métodos oficiais da Microsoft.'
        Itens = @('Status da licença', 'Ativar com a chave OEM gravada na BIOS', 'Inserir uma chave e ativar online') }
    hardware = @{ Titulo = 'Hardware e relatório'; Menu = 'Menu-Hardware'; Desc = 'Relatório para o cliente, compatibilidade com o Windows 11, temperaturas e ferramentas de teste.'
        Itens = @('Relatório para o cliente em HTML/PDF, com recomendações automáticas', 'Requisitos do Windows 11 (CPU, TPM 2.0, Secure Boot, UEFI)', 'Temperaturas, saúde dos discos e da bateria', 'Kit de testes: HWiNFO, CPU-Z, GPU-Z, CrystalDisk, OCCT, FurMark e outros') }
    impressoras = @{ Titulo = 'Impressoras'; Menu = 'Menu-Printers'; Desc = 'Instalar, limpar e destravar impressoras.'
        Itens = @('Adicionar por IP (driver instalado, .INF do fabricante ou IPP universal)', 'Remover impressoras fantasmas, portas e drivers sem uso', 'Destravar a fila e página de teste', 'Backup e restauração (PrintBrm)') }
    rede = @{ Titulo = 'Rede'; Menu = 'Menu-Network'; Desc = 'Diagnóstico e ajustes de rede.'
        Itens = @('Adaptadores e configurações', 'Teste de conectividade e DNS', 'Reset da rede', 'Senhas de Wi-Fi salvas e firewall') }
    dominio = @{ Titulo = 'Computador e domínio'; Menu = 'Menu-Computer'; Desc = 'Nome do computador e Active Directory.'
        Itens = @('Renomear o computador', 'Ingressar no domínio (com checagem de DNS e OU)', 'Sair do domínio e reparar a relação de confiança') }
    backup = @{ Titulo = 'Backup e troca de PC'; Menu = 'Menu-Backup'; Desc = 'Backup completo antes de formatar e restauração guiada em outro PC.'
        Itens = @('Pastas pessoais, favoritos dos navegadores, Outlook e Notas Autoadesivas', 'Wi-Fi com senha, impressoras, drivers e lista de programas', 'Informações do PC: serial, chave OEM e chaves do BitLocker', 'Restauração para outro usuário ou PC, com reinstalação dos programas') }
    preparacao = @{ Titulo = 'Preparação do ambiente'; Menu = 'Menu-Preparation'; Desc = 'Energia, relógio e verificações. A janela já prepara tudo ao abrir; aqui dá para refazer ou restaurar na hora.'
        Itens = @('Refazer as verificações (energia, bateria, relógio, espaço)', 'Restaurar agora as configurações de energia originais', 'Sincronizar o relógio e criar ponto de restauração') }
}
$Script:TitulosPagina = @{ inicio = 'Painel do PC'; analise = 'Análise e desempenho'; drivers = 'Drivers e BIOS'; instalar = 'Instalar programas' }

# =====================================================================================
#  JANELA (XAML)
# =====================================================================================
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Canivete Suíço Odistinto" Width="1320" Height="860" MinWidth="1060" MinHeight="660"
        WindowStartupLocation="CenterScreen" Background="#151515" Foreground="#BDBDBD"
        FontFamily="{DynamicResource FonteTexto}" FontSize="14" UseLayoutRounding="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <FontFamily x:Key="FonteTexto">Segoe UI</FontFamily>
    <FontFamily x:Key="FonteMono">Consolas</FontFamily>
    <FontFamily x:Key="FontePixel">Segoe UI</FontFamily>

    <Style x:Key="BotaoPrimario" TargetType="Button">
      <Setter Property="Foreground" Value="#0E0E0E"/>
      <Setter Property="Background" Value="#24B476"/>
      <Setter Property="BorderBrush" Value="#24B476"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="FontFamily" Value="{DynamicResource FonteMono}"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Padding" Value="16,10"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="9" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BotaoSecundario" TargetType="Button" BasedOn="{StaticResource BotaoPrimario}">
      <Setter Property="Foreground" Value="#EDEDED"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderBrush" Value="#3A3A3A"/>
      <Setter Property="FontWeight" Value="Normal"/>
    </Style>
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="#24B476"/>
      <Setter Property="FontFamily" Value="{DynamicResource FonteMono}"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="Transparent" Padding="0,4"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#2FD08A"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Acao" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,12,12"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="#1A1A1A" BorderBrush="#2A2A2A" BorderThickness="1" CornerRadius="12" Padding="14">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#24B476"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ItemMenu" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#BDBDBD"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="GroupName" Value="menu"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" Background="Transparent" CornerRadius="8" Padding="12,8" Margin="0,1">
              <Grid>
                <Border x:Name="barra" Width="3" HorizontalAlignment="Left" Margin="-12,0,0,0" Background="#24B476" CornerRadius="2" Visibility="Collapsed"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#191919"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="#1A24B476"/>
                <Setter TargetName="barra" Property="Visibility" Value="Visible"/>
                <Setter Property="Foreground" Value="#EDEDED"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Aba" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#9A9A9A"/>
      <Setter Property="FontFamily" Value="{DynamicResource FonteMono}"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="GroupName" Value="perfil"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" Background="Transparent" CornerRadius="8" Padding="14,8"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="#24B476"/>
                <Setter Property="Foreground" Value="#0E0E0E"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Marcador" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#D0D0D0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="caixa" Width="18" Height="18" CornerRadius="4" BorderThickness="1.5" BorderBrush="#4A4A4A" Background="#111111" VerticalAlignment="Top" Margin="0,1,0,0">
                <Path x:Name="visto" Data="M3.5,8.5 L7,12 L13.5,4.5" Stroke="#0E0E0E" StrokeThickness="2.2" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Grid.Column="1" Margin="10,0,0,0" VerticalAlignment="Top"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="caixa" Property="Background" Value="#24B476"/>
                <Setter TargetName="caixa" Property="BorderBrush" Value="#24B476"/>
                <Setter TargetName="visto" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="caixa" Property="BorderBrush" Value="#24B476"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Cartao" TargetType="Border">
      <Setter Property="Background" Value="#1A1A1A"/>
      <Setter Property="BorderBrush" Value="#2A2A2A"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="14"/>
      <Setter Property="Padding" Value="18"/>
    </Style>
    <Style x:Key="CartaoVerde" TargetType="Border">
      <Setter Property="Background" Value="#0F24B476"/>
      <Setter Property="BorderBrush" Value="#5224B476"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="14"/>
      <Setter Property="Padding" Value="20"/>
    </Style>
    <Style x:Key="Titulo" TargetType="TextBlock">
      <Setter Property="FontSize" Value="28"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Foreground" Value="#EDEDED"/>
    </Style>
    <Style x:Key="Rotulo" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="{DynamicResource FonteMono}"/>
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="Foreground" Value="#8A8A8A"/>
    </Style>
    <Style x:Key="Grupo" TargetType="TextBlock" BasedOn="{StaticResource Rotulo}">
      <Setter Property="Margin" Value="12,16,0,6"/>
    </Style>
    <Style x:Key="Log" TargetType="TextBox">
      <Setter Property="Background" Value="#111111"/>
      <Setter Property="Foreground" Value="#9FD9BF"/>
      <Setter Property="BorderBrush" Value="#242424"/>
      <Setter Property="FontFamily" Value="{DynamicResource FonteMono}"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Padding" Value="10"/>
      <Setter Property="IsReadOnly" Value="True"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="VerticalScrollBarVisibility" Value="Auto"/>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="252"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

    <!-- MENU LATERAL -->
    <Border Background="#101010" BorderBrush="#242424" BorderThickness="0,0,1,0">
      <DockPanel Margin="14,18,14,14">
        <StackPanel DockPanel.Dock="Top" Margin="10,0,8,8">
          <Viewbox Width="124" Height="36" HorizontalAlignment="Left">
            <Canvas Width="207" Height="60">
              <Path Fill="#BFBFBF" Data="M199.982 37.4634V39.0244H187.494V37.4634H184.372V35.9024H182.811V32.7805H181.25V15.6098H182.811V12.4878H184.372V10.9268H187.494V9.36586H199.982V10.9268H203.104V12.4878H204.665V15.6098H206.226V32.7805H204.665V35.9024H203.104V37.4634H199.982ZM190.616 31.2195V32.7805H196.86V31.2195H198.421V17.1707H196.86V15.6098H190.616V17.1707H189.055V31.2195H190.616Z"/>
              <Path Fill="#BFBFBF" Data="M173.427 31.2195V32.7805H178.11V39.0244H170.305V37.4634H167.183V35.9024H165.622V32.7805H164.061V17.1707H160.939V10.9268H164.061V7.80488H165.622V6.2439H167.183V4.68293H168.744V3.12195H170.305V1.56098H171.866V10.9268H178.11V17.1707H171.866V31.2195H173.427Z"/>
              <Path Fill="#BFBFBF" Data="M143.739 15.6098V17.1707H142.178V39.0244H134.373V9.36586H142.178V10.9268H143.739V9.36586H153.105V10.9268H156.227V12.4878H157.788V15.6098H159.349V39.0244H151.544V17.1707H149.983V15.6098H143.739Z"/>
              <Path Fill="#BFBFBF" Data="M128.116 0V6.2439H120.311V0H128.116ZM128.116 10.9268V39.0244H120.311V10.9268H128.116Z"/>
              <Path Fill="#BFBFBF" Data="M110.927 31.2195V32.7805H115.61V39.0244H107.805V37.4634H104.683V35.9024H103.122V32.7805H101.561V17.1707H98.439V10.9268H101.561V7.80488H103.122V6.2439H104.683V4.68293H106.244V3.12195H107.805V1.56098H109.366V10.9268H115.61V17.1707H109.366V31.2195H110.927Z"/>
              <Path Fill="#BFBFBF" Data="M79.6799 29.6585V31.2195H81.2409V32.7805H87.4848V31.2195H89.0457V28.0976H87.4848V26.5366H78.1189V24.9756H74.997V23.4146H73.436V20.2927H71.875V15.6098H73.436V12.4878H74.997V10.9268H78.1189V9.36586H90.6067V10.9268H93.7287V12.4878H95.2896V17.1707H87.4848V15.6098H81.2409V17.1707H79.6799V18.7317H81.2409V20.2927H90.6067V21.8537H93.7287V23.4146H95.2896V26.5366H96.8506V32.7805H95.2896V35.9024H93.7287V37.4634H90.6067V39.0244H78.1189V37.4634H74.997V35.9024H73.436V32.7805H71.875V29.6585H79.6799Z"/>
              <Path Fill="#BFBFBF" Data="M67.1784 0V6.2439H59.3735V0H67.1784ZM67.1784 10.9268V39.0244H59.3735V10.9268H67.1784Z"/>
              <Path Fill="#24B476" Data="M37.4909 31.2195V32.7805H43.7348V31.2195H45.2957V15.6098H37.4909V17.1707H35.9299V31.2195H37.4909ZM29.686 15.6098V12.4878H31.247V10.9268H34.3689V9.36586H45.2957V0H53.1006V39.0244H45.2957V37.4634H43.7348V39.0244H34.3689V37.4634H31.247V35.9024H29.686V32.7805H28.125V15.6098H29.686Z"/>
              <Path Fill="#24B476" Data="M18.7317 37.4634V39.0244H6.2439V37.4634H3.12195V35.9024H1.56098V32.7805H0V15.6098H1.56098V12.4878H3.12195V10.9268H6.2439V9.36586H18.7317V10.9268H21.8537V12.4878H23.4146V15.6098H24.9756V32.7805H23.4146V35.9024H21.8537V37.4634H18.7317ZM9.36585 31.2195V32.7805H15.6098V31.2195H17.1707V17.1707H15.6098V15.6098H9.36585V17.1707H7.80488V31.2195H9.36585Z"/>
              <Path Fill="#BFBFBF" Data="M39.8293 48.8537L35.9268 48.8537L35.9268 43.9756L39.8293 43.9756L39.8293 48.8537ZM33 48.8537L15.439 48.8537L15.439 43.9756L33 43.9756L33 48.8537Z"/>
            </Canvas>
          </Viewbox>
          <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
            <TextBlock Text="canivete suíço" FontFamily="{DynamicResource FonteMono}" FontWeight="Bold" FontSize="13" Foreground="#24B476"/>
            <TextBlock x:Name="txtVersao" Margin="8,1,0,0" FontFamily="{DynamicResource FonteMono}" FontSize="11" Foreground="#8A8A8A"/>
          </StackPanel>
        </StackPanel>
        <Border DockPanel.Dock="Bottom" Background="#1224B476" BorderBrush="#5224B476" BorderThickness="1" CornerRadius="10" Padding="12" Margin="0,10,0,0">
          <StackPanel>
            <TextBlock x:Name="txtPreparoTitulo" Text="Preparando o ambiente..." Foreground="#EDEDED" FontWeight="Bold" FontSize="13"/>
            <TextBlock x:Name="txtPreparo" TextWrapping="Wrap" FontSize="12" Foreground="#9FD9BF" Margin="0,4,0,0"/>
          </StackPanel>
        </Border>
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="menu">
            <RadioButton Style="{StaticResource ItemMenu}" Tag="inicio" Content="Início"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="analise">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="Análise e desempenho"/>
                <Border Background="#24B476" CornerRadius="5" Padding="5,1" Margin="8,0,0,0" VerticalAlignment="Center">
                  <TextBlock Text="NOVO" FontFamily="{DynamicResource FonteMono}" FontSize="10" FontWeight="Bold" Foreground="#0E0E0E"/>
                </Border>
              </StackPanel>
            </RadioButton>
            <TextBlock Style="{StaticResource Grupo}" Text="// manutenção"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="drivers" Content="Drivers e BIOS"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="atualizacoes" Content="Atualizações"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="reparar" Content="Reparar o Windows"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="diagnostico" Content="Diagnóstico de eventos"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="seguranca" Content="Segurança"/>
            <TextBlock Style="{StaticResource Grupo}" Text="// instalação"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="instalar" Content="Instalar programas"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="powershell" Content="PowerShell 7"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="linguagens" Content="Python e Node.js"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="ativacao" Content="Ativação do Windows"/>
            <TextBlock Style="{StaticResource Grupo}" Text="// hardware e rede"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="hardware" Content="Hardware e relatório"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="impressoras" Content="Impressoras"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="rede" Content="Rede"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="dominio" Content="Computador e domínio"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="backup" Content="Backup e troca de PC"/>
            <TextBlock Style="{StaticResource Grupo}" Text="// ambiente"/>
            <RadioButton Style="{StaticResource ItemMenu}" Tag="preparacao" Content="Preparação do ambiente"/>
          </StackPanel>
        </ScrollViewer>
      </DockPanel>
    </Border>

    <!-- CONTEÚDO -->
    <Grid Grid.Column="1">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <Border Background="#131313" BorderBrush="#242424" BorderThickness="0,0,0,1" Padding="28,14">
        <DockPanel>
          <StackPanel x:Name="chips" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock x:Name="txtMaquina" Text="Lendo o computador..." FontFamily="{DynamicResource FonteMono}" FontSize="12" Foreground="#9A9A9A"/>
            <TextBlock FontSize="13" Foreground="#EDEDED" Margin="0,3,0,0">
              <Run Text="Canivete Suíço Odistinto"/><Run Text="  /  " Foreground="#6A6A6A"/><Run x:Name="txtCaminho" Text="Painel do PC"/>
            </TextBlock>
          </StackPanel>
        </DockPanel>
      </Border>

      <Grid Grid.Row="1">
        <!-- INÍCIO -->
        <ScrollViewer x:Name="pgInicio" VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="28,24,28,28">
            <DockPanel>
              <Button x:Name="btnInicioAnalisar" DockPanel.Dock="Right" Style="{StaticResource BotaoPrimario}" Content="Analisar o sistema" VerticalAlignment="Bottom"/>
              <StackPanel>
                <TextBlock Style="{StaticResource Titulo}" Text="Painel do PC"/>
                <TextBlock Margin="0,6,0,0" Foreground="#9A9A9A" TextWrapping="Wrap" Text="Tudo o que o canivete encontrou neste computador. Comece pela análise: ela mostra o que dá para melhorar."/>
              </StackPanel>
            </DockPanel>
            <Grid Margin="0,20,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="16"/><ColumnDefinition Width="2*"/></Grid.ColumnDefinitions>
              <Border Style="{StaticResource CartaoVerde}">
                <StackPanel Orientation="Horizontal">
                  <Grid Width="128" Height="128">
                    <Ellipse Width="116" Height="116" Stroke="#2A2A2A" StrokeThickness="12"/>
                    <Path x:Name="arcInicio" Stroke="#F0A04B" StrokeThickness="12" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                    <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
                      <TextBlock x:Name="txtNotaInicio" Text="--" FontFamily="{DynamicResource FontePixel}" FontSize="46" Foreground="#EDEDED" HorizontalAlignment="Center"/>
                      <TextBlock Text="de 100" FontSize="11" Foreground="#9A9A9A" HorizontalAlignment="Center"/>
                    </StackPanel>
                  </Grid>
                  <StackPanel Margin="18,0,0,0" VerticalAlignment="Center" Width="190">
                    <TextBlock Style="{StaticResource Rotulo}" Text="// saúde do sistema"/>
                    <TextBlock x:Name="txtNotaRotulo" Text="Analisando..." FontSize="20" FontWeight="Bold" Foreground="#EDEDED" Margin="0,6,0,0"/>
                    <TextBlock x:Name="txtNotaResumo" TextWrapping="Wrap" FontSize="13" Margin="0,6,0,0" Text="A análise roda sozinha ao abrir."/>
                    <Button x:Name="btnInicioVerAnalise" Style="{StaticResource Link}" Content="ver antes × depois →" Margin="0,6,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Border>
              <Border Grid.Column="2" Style="{StaticResource Cartao}">
                <StackPanel>
                  <DockPanel>
                    <Button x:Name="btnInicioRelatorio" DockPanel.Dock="Right" Style="{StaticResource Link}" Content="gerar relatório para o cliente →"/>
                    <TextBlock Text="Este computador" FontSize="18" FontWeight="Bold" Foreground="#EDEDED"/>
                  </DockPanel>
                  <UniformGrid Columns="3" Margin="0,14,0,0">
                    <StackPanel Margin="0,0,16,14"><TextBlock Style="{StaticResource Rotulo}" Text="processador"/><TextBlock x:Name="infoCpu" Text="..." Foreground="#EDEDED" TextWrapping="Wrap" Margin="0,4,0,0"/></StackPanel>
                    <StackPanel Margin="0,0,16,14"><TextBlock Style="{StaticResource Rotulo}" Text="memória"/><TextBlock x:Name="infoRam" Text="..." Foreground="#EDEDED" TextWrapping="Wrap" Margin="0,4,0,0"/></StackPanel>
                    <StackPanel Margin="0,0,16,14"><TextBlock Style="{StaticResource Rotulo}" Text="disco do sistema"/><TextBlock x:Name="infoDisco" Text="..." Foreground="#EDEDED" TextWrapping="Wrap" Margin="0,4,0,0"/></StackPanel>
                    <StackPanel Margin="0,0,16,0"><TextBlock Style="{StaticResource Rotulo}" Text="bateria"/><TextBlock x:Name="infoBateria" Text="..." Foreground="#EDEDED" TextWrapping="Wrap" Margin="0,4,0,0"/></StackPanel>
                    <StackPanel Margin="0,0,16,0"><TextBlock Style="{StaticResource Rotulo}" Text="windows 11"/><TextBlock x:Name="infoW11" Text="..." Foreground="#EDEDED" TextWrapping="Wrap" Margin="0,4,0,0"/></StackPanel>
                    <StackPanel Margin="0,0,16,0"><TextBlock Style="{StaticResource Rotulo}" Text="licença"/><TextBlock x:Name="infoLicenca" Text="..." Foreground="#EDEDED" TextWrapping="Wrap" Margin="0,4,0,0"/></StackPanel>
                  </UniformGrid>
                </StackPanel>
              </Border>
            </Grid>
            <UniformGrid Columns="4" Margin="0,16,-16,0">
              <Border Style="{StaticResource Cartao}" Margin="0,0,16,0">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#24B476"/><TextBlock Text="Drivers e BIOS" Margin="8,0,0,0" FontWeight="Bold" FontSize="13"/></StackPanel>
                  <TextBlock Text="Comparar" FontFamily="{DynamicResource FontePixel}" FontSize="32" Foreground="#EDEDED" Margin="0,6,0,0"/>
                  <TextBlock TextWrapping="Wrap" FontSize="13" Foreground="#9A9A9A" Text="Cada driver e a BIOS contra o Windows Update e o site do fabricante."/>
                  <Button x:Name="btnTileDrivers" Style="{StaticResource Link}" Content="abrir →" Margin="0,8,0,0"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource Cartao}" Margin="0,0,16,0">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#24B476"/><TextBlock Text="Windows Update" Margin="8,0,0,0" FontWeight="Bold" FontSize="13"/></StackPanel>
                  <TextBlock Text="Procurar" FontFamily="{DynamicResource FontePixel}" FontSize="32" Foreground="#EDEDED" Margin="0,6,0,0"/>
                  <TextBlock TextWrapping="Wrap" FontSize="13" Foreground="#9A9A9A" Text="Atualizações do Windows, drivers, programas e Defender."/>
                  <Button x:Name="btnTileWU" Style="{StaticResource Link}" Content="abrir →" Margin="0,8,0,0"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource Cartao}" Margin="0,0,16,0">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><Ellipse x:Name="dotSeg" Width="8" Height="8" Fill="#6A6A6A"/><TextBlock Text="Segurança" Margin="8,0,0,0" FontWeight="Bold" FontSize="13"/></StackPanel>
                  <TextBlock x:Name="valSeg" Text="..." FontFamily="{DynamicResource FontePixel}" FontSize="32" Foreground="#EDEDED" Margin="0,6,0,0"/>
                  <TextBlock x:Name="detSeg" TextWrapping="Wrap" FontSize="13" Foreground="#9A9A9A" Text="Lendo o Defender e o firewall..."/>
                  <Button x:Name="btnTileSeg" Style="{StaticResource Link}" Content="abrir →" Margin="0,8,0,0"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource Cartao}" Margin="0,0,16,0">
                <StackPanel>
                  <StackPanel Orientation="Horizontal"><Ellipse x:Name="dotDisco" Width="8" Height="8" Fill="#6A6A6A"/><TextBlock x:Name="titDisco" Text="Disco" Margin="8,0,0,0" FontWeight="Bold" FontSize="13"/></StackPanel>
                  <TextBlock x:Name="valDisco" Text="..." FontFamily="{DynamicResource FontePixel}" FontSize="32" Foreground="#EDEDED" Margin="0,6,0,0"/>
                  <TextBlock x:Name="detDisco" TextWrapping="Wrap" FontSize="13" Foreground="#9A9A9A" Text="Medindo..."/>
                  <Button x:Name="btnTileDisco" Style="{StaticResource Link}" Content="liberar espaço →" Margin="0,8,0,0"/>
                </StackPanel>
              </Border>
            </UniformGrid>
            <TextBlock Text="Ações rápidas" FontSize="18" FontWeight="Bold" Foreground="#EDEDED" Margin="0,24,0,12"/>
            <UniformGrid x:Name="acoes" Columns="3" Margin="0,0,-12,0"/>
          </StackPanel>
        </ScrollViewer>

        <!-- ANÁLISE -->
        <ScrollViewer x:Name="pgAnalise" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
          <StackPanel Margin="28,24,28,28">
            <DockPanel>
              <Button x:Name="btnAnalisar" DockPanel.Dock="Right" Style="{StaticResource BotaoSecundario}" Content="Analisar de novo" VerticalAlignment="Bottom"/>
              <StackPanel>
                <TextBlock Style="{StaticResource Titulo}" Text="Análise e desempenho"/>
                <TextBlock Margin="0,6,0,0" Foreground="#9A9A9A" TextWrapping="Wrap" Text="Como o Windows está hoje e como fica com as melhorias marcadas. Desmarque o que não quiser: os gráficos mudam na hora."/>
                <TextBlock x:Name="txtAnaliseData" Style="{StaticResource Rotulo}" Margin="0,8,0,0"/>
              </StackPanel>
            </DockPanel>
            <Border x:Name="painelAguarde" Style="{StaticResource Cartao}" Margin="0,20,0,0">
              <StackPanel>
                <TextBlock Text="Analisando o sistema" FontSize="18" FontWeight="Bold" Foreground="#EDEDED"/>
                <TextBlock x:Name="txtEtapa" Margin="0,6,0,0" Foreground="#9A9A9A" Text="Começando..."/>
                <ProgressBar IsIndeterminate="True" Height="4" Margin="0,14,0,0" Foreground="#24B476" Background="#242424" BorderThickness="0"/>
              </StackPanel>
            </Border>
            <Grid x:Name="painelAnalise" Margin="0,20,0,0" Visibility="Collapsed">
              <Grid.ColumnDefinitions><ColumnDefinition Width="1.25*"/><ColumnDefinition Width="20"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <StackPanel>
                <Border Style="{StaticResource CartaoVerde}">
                  <WrapPanel>
                    <StackPanel Margin="0,0,10,0">
                      <Grid Width="128" Height="128">
                        <Ellipse Width="116" Height="116" Stroke="#2A2A2A" StrokeThickness="12"/>
                        <Path x:Name="arcHoje" Stroke="#F0A04B" StrokeThickness="12" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                        <TextBlock x:Name="txtHoje" Text="--" FontFamily="{DynamicResource FontePixel}" FontSize="50" Foreground="#EDEDED" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      </Grid>
                      <TextBlock Style="{StaticResource Rotulo}" Text="hoje" HorizontalAlignment="Center" Margin="0,6,0,0"/>
                    </StackPanel>
                    <Path Data="M2,12 L40,12 M32,4 L40,12 L32,20" Stroke="#24B476" StrokeThickness="2.5" VerticalAlignment="Center" Margin="4,0,14,24"/>
                    <StackPanel Margin="0,0,20,0">
                      <Grid Width="128" Height="128">
                        <Ellipse Width="116" Height="116" Stroke="#2A2A2A" StrokeThickness="12"/>
                        <Path x:Name="arcDepois" Stroke="#24B476" StrokeThickness="12" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                        <TextBlock x:Name="txtDepois" Text="--" FontFamily="{DynamicResource FontePixel}" FontSize="50" Foreground="#EDEDED" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      </Grid>
                      <TextBlock Style="{StaticResource Rotulo}" Text="depois" HorizontalAlignment="Center" Margin="0,6,0,0"/>
                    </StackPanel>
                    <StackPanel VerticalAlignment="Center" Width="230">
                      <TextBlock x:Name="txtGanho" FontFamily="{DynamicResource FontePixel}" FontSize="36" Foreground="#24B476"/>
                      <TextBlock x:Name="txtGanhoDet" TextWrapping="Wrap" FontSize="13" Foreground="#BDBDBD" Margin="0,6,0,0"/>
                    </StackPanel>
                  </WrapPanel>
                </Border>
                <UniformGrid x:Name="metricas" Columns="2" Margin="0,16,-16,0"/>
                <Border Style="{StaticResource Cartao}" Margin="0,0,0,0">
                  <StackPanel>
                    <DockPanel>
                      <TextBlock x:Name="txtDiscoResumo" DockPanel.Dock="Right" FontSize="13" Foreground="#9A9A9A"/>
                      <TextBlock x:Name="txtDiscoTitulo" Text="Disco do sistema" FontSize="15" FontWeight="Bold" Foreground="#EDEDED"/>
                    </DockPanel>
                    <DockPanel Margin="0,14,0,0">
                      <TextBlock Text="hoje" Width="56" Style="{StaticResource Rotulo}" VerticalAlignment="Center"/>
                      <Grid x:Name="barraDiscoHoje" Height="18"/>
                    </DockPanel>
                    <DockPanel Margin="0,8,0,0">
                      <TextBlock Text="depois" Width="56" Style="{StaticResource Rotulo}" VerticalAlignment="Center"/>
                      <Grid x:Name="barraDiscoDepois" Height="18"/>
                    </DockPanel>
                    <WrapPanel x:Name="legendaDisco" Margin="0,12,0,0"/>
                  </StackPanel>
                </Border>
              </StackPanel>
              <Border Grid.Column="2" Style="{StaticResource Cartao}" VerticalAlignment="Top">
                <StackPanel>
                  <DockPanel>
                    <TextBlock x:Name="txtMarcadas" DockPanel.Dock="Right" FontSize="13" Foreground="#9A9A9A" VerticalAlignment="Bottom"/>
                    <TextBlock Text="Melhorias propostas" FontSize="18" FontWeight="Bold" Foreground="#EDEDED"/>
                  </DockPanel>
                  <StackPanel x:Name="listaMelhorias" Margin="0,12,0,0"/>
                  <Border BorderBrush="#2A2A2A" BorderThickness="0,1,0,0" Padding="0,12,0,0" Margin="0,4,0,0">
                    <StackPanel>
                      <TextBlock Text="Hardware (o programa não faz sozinho)" FontWeight="Bold" FontSize="13" Foreground="#EDEDED"/>
                      <TextBlock x:Name="txtHardware" TextWrapping="Wrap" FontSize="12" Foreground="#9A9A9A" Margin="0,4,0,12"/>
                      <CheckBox x:Name="chkPonto" Style="{StaticResource Marcador}" IsChecked="True" Content="Criar ponto de restauração antes" Margin="0,0,0,8"/>
                      <CheckBox x:Name="chkOtimizar" Style="{StaticResource Marcador}" IsChecked="True" Content="Otimizar a unidade do sistema (TRIM no SSD, desfragmentar no HD)" Margin="0,0,0,12"/>
                      <Button x:Name="btnAplicar" Style="{StaticResource BotaoPrimario}" Content="Aplicar melhorias" HorizontalAlignment="Stretch"/>
                      <Button x:Name="btnDesfazer" Style="{StaticResource Link}" Content="desfazer a última aplicação" Margin="0,8,0,0"/>
                      <TextBox x:Name="txtLogAnalise" Style="{StaticResource Log}" Height="150" Margin="0,10,0,0" Visibility="Collapsed"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </Border>
            </Grid>
          </StackPanel>
        </ScrollViewer>

        <!-- DRIVERS -->
        <ScrollViewer x:Name="pgDrivers" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
          <StackPanel Margin="28,24,28,28" MaxWidth="900" HorizontalAlignment="Left">
            <TextBlock Style="{StaticResource Titulo}" Text="Drivers e BIOS"/>
            <TextBlock Margin="0,6,0,20" Foreground="#9A9A9A" TextWrapping="Wrap" Text="Cada dispositivo comparado com o Windows Update e com o site do fabricante (NVIDIA, AMD, Dell, HP, Lenovo, ASUS e, pelo navegador embutido, a BIOS de qualquer placa-mãe)."/>
            <Border Style="{StaticResource Cartao}" Margin="0,0,0,14">
              <DockPanel>
                <Button x:Name="btnAbrirBusca" DockPanel.Dock="Right" Style="{StaticResource BotaoPrimario}" Content="Verificar drivers e BIOS" VerticalAlignment="Center" Margin="16,0,0,0"/>
                <StackPanel>
                  <TextBlock Text="BuscaDriverOD" FontSize="16" FontWeight="Bold" Foreground="#EDEDED"/>
                  <TextBlock TextWrapping="Wrap" Foreground="#9A9A9A" Margin="0,4,0,0" Text="Abre a janela de verificação: versão instalada, a mais nova, de onde ela veio e o status de cada driver. Instala o que vier do Windows Update e leva ao download do fabricante."/>
                </StackPanel>
              </DockPanel>
            </Border>
            <Border Style="{StaticResource Cartao}">
              <DockPanel>
                <Button x:Name="btnDriversConsole" DockPanel.Dock="Right" Style="{StaticResource BotaoSecundario}" Content="Abrir no console" VerticalAlignment="Center" Margin="16,0,0,0"/>
                <StackPanel>
                  <TextBlock Text="Ferramentas de driver" FontSize="16" FontWeight="Bold" Foreground="#EDEDED"/>
                  <TextBlock TextWrapping="Wrap" Foreground="#9A9A9A" Margin="0,4,0,0" Text="Drivers pelo Windows Update, dispositivos com problema, reescanear o hardware e as ferramentas da Dell, Lenovo, HP, Intel, AMD e NVIDIA."/>
                </StackPanel>
              </DockPanel>
            </Border>
          </StackPanel>
        </ScrollViewer>

        <!-- INSTALAR -->
        <ScrollViewer x:Name="pgInstalar" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
          <StackPanel Margin="28,24,28,28">
            <DockPanel>
              <Border DockPanel.Dock="Right" Background="#202020" CornerRadius="10" Padding="4" VerticalAlignment="Bottom">
                <StackPanel Orientation="Horizontal">
                  <RadioButton x:Name="rbBasico" Style="{StaticResource Aba}" Content="Básico" IsChecked="True"/>
                  <RadioButton x:Name="rbDev" Style="{StaticResource Aba}" Content="Desenvolvedor"/>
                  <RadioButton x:Name="rbInd" Style="{StaticResource Aba}" Content="Individual"/>
                </StackPanel>
              </Border>
              <StackPanel>
                <TextBlock Style="{StaticResource Titulo}" Text="Instalar programas"/>
                <TextBlock Margin="0,6,0,0" Foreground="#9A9A9A" TextWrapping="Wrap" Text="Escolha um perfil ou marque um a um. Instala pelo winget e, se faltar, pelo Chocolatey ou direto do fabricante."/>
              </StackPanel>
            </DockPanel>
            <Grid Margin="0,20,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="2.2*"/><ColumnDefinition Width="20"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <StackPanel x:Name="gruposApps"/>
              <Border Grid.Column="2" Style="{StaticResource Cartao}" VerticalAlignment="Top">
                <StackPanel>
                  <DockPanel>
                    <TextBlock x:Name="txtQtdInst" DockPanel.Dock="Right" FontSize="13" Foreground="#9A9A9A" VerticalAlignment="Bottom"/>
                    <TextBlock Text="Fila de instalação" FontSize="18" FontWeight="Bold" Foreground="#EDEDED"/>
                  </DockPanel>
                  <StackPanel x:Name="filaInst" Margin="0,12,0,0"/>
                  <TextBox x:Name="txtLogInst" Style="{StaticResource Log}" Height="120" Margin="0,8,0,12" Visibility="Collapsed"/>
                  <Button x:Name="btnInstalar" Style="{StaticResource BotaoPrimario}" Content="Instalar" HorizontalAlignment="Stretch"/>
                  <TextBlock TextWrapping="Wrap" FontSize="12" Foreground="#9A9A9A" Margin="0,10,0,0" Text="Pode continuar usando o canivete enquanto instala. Avisamos quando precisar reiniciar."/>
                </StackPanel>
              </Border>
            </Grid>
          </StackPanel>
        </ScrollViewer>

        <!-- MÓDULO (abre no console) -->
        <ScrollViewer x:Name="pgModulo" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
          <StackPanel Margin="28,24,28,28" MaxWidth="900" HorizontalAlignment="Left">
            <TextBlock x:Name="txtModTitulo" Style="{StaticResource Titulo}"/>
            <TextBlock x:Name="txtModDesc" Margin="0,6,0,20" Foreground="#9A9A9A" TextWrapping="Wrap"/>
            <Border Style="{StaticResource Cartao}">
              <StackPanel>
                <TextBlock Style="{StaticResource Rotulo}" Text="// o que tem aqui"/>
                <StackPanel x:Name="modItens" Margin="0,10,0,16"/>
                <Button x:Name="btnModAbrir" Style="{StaticResource BotaoPrimario}" Content="Abrir" HorizontalAlignment="Left"/>
                <TextBlock TextWrapping="Wrap" FontSize="12" Foreground="#8A8A8A" Margin="0,12,0,0" Text="Este módulo abre numa janela de console, com as mesmas opções de sempre. A tela própria dele chega numa próxima versão."/>
              </StackPanel>
            </Border>
          </StackPanel>
        </ScrollViewer>
      </Grid>
    </Grid>
  </Grid>
</Window>
'@

# =====================================================================================
#  AJUDANTES DE INTERFACE
# =====================================================================================
$Script:Conversor = New-Object Windows.Media.BrushConverter
$Script:Invariante = [Globalization.CultureInfo]::InvariantCulture
$Script:PtBr = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')

function Get-Pincel { param([string]$Cor) return $Script:Conversor.ConvertFromString($Cor) }
function New-Margem { param([double]$E = 0, [double]$C = 0, [double]$D = 0, [double]$B = 0) return (New-Object Windows.Thickness($E, $C, $D, $B)) }
function Format-Num { param([double]$Valor, [int]$Casas = 1) return $Valor.ToString("N$Casas", $Script:PtBr) }

function New-Texto {
    param([string]$Texto, [double]$Tamanho = 13, [string]$Cor = '#BDBDBD', [switch]$Negrito, [switch]$Mono, [switch]$Pixel, [switch]$Quebra)
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Texto
    $t.FontSize = $Tamanho
    $t.Foreground = Get-Pincel $Cor
    if ($Negrito) { $t.FontWeight = [Windows.FontWeights]::Bold }
    if ($Mono) { $t.SetResourceReference([Windows.Controls.TextBlock]::FontFamilyProperty, 'FonteMono') }
    if ($Pixel) { $t.SetResourceReference([Windows.Controls.TextBlock]::FontFamilyProperty, 'FontePixel') }
    if ($Quebra) { $t.TextWrapping = [Windows.TextWrapping]::Wrap }
    return $t
}

function New-Chip {
    param([string]$Texto, [string]$Cor = '#24B476', [string]$Fundo = '#1A24B476')
    $b = New-Object Windows.Controls.Border
    $b.Background = Get-Pincel $Fundo
    $b.CornerRadius = New-Object Windows.CornerRadius(6)
    $b.Padding = New-Margem 8 3 8 3
    $b.Margin = New-Margem 0 0 6 0
    $b.Child = New-Texto $Texto 11 $Cor -Mono
    return $b
}

function New-Cartao {
    param([double]$Espaco = 14)
    $b = New-Object Windows.Controls.Border
    $b.Style = $Script:Janela.FindResource('Cartao')
    $b.Padding = New-Margem $Espaco $Espaco $Espaco $Espaco
    return $b
}

function New-Barra {
    param([string]$Cor = '#24B476', [double]$Altura = 12)
    $g = New-Object Windows.Controls.Grid
    $g.Height = $Altura
    [void]$g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
    [void]$g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
    $fundo = New-Object Windows.Controls.Border
    $fundo.Background = Get-Pincel '#242424'
    $fundo.CornerRadius = New-Object Windows.CornerRadius(6)
    [Windows.Controls.Grid]::SetColumnSpan($fundo, 2)
    [void]$g.Children.Add($fundo)
    $cheia = New-Object Windows.Controls.Border
    $cheia.Background = Get-Pincel $Cor
    $cheia.CornerRadius = New-Object Windows.CornerRadius(6)
    [void]$g.Children.Add($cheia)
    return $g
}

function Set-Barra {
    param($Grade, [double]$Valor, [double]$Maximo)
    if ($Maximo -le 0) { $Maximo = 1 }
    $v = [math]::Max(0, [math]::Min($Valor, $Maximo))
    $Grade.ColumnDefinitions[0].Width = New-Object Windows.GridLength([math]::Max($v, 0.0001), [Windows.GridUnitType]::Star)
    $Grade.ColumnDefinitions[1].Width = New-Object Windows.GridLength([math]::Max($Maximo - $v, 0.0001), [Windows.GridUnitType]::Star)
}

function Set-Anel {
    # Desenha o arco da nota (0 a 100) num círculo de raio 52 centrado em 64,64.
    param($Caminho, [double]$Valor)
    $f = [math]::Max(0.1, [math]::Min(99.9, $Valor)) / 100
    $ang = $f * 2 * [math]::PI
    $x = 64 + 52 * [math]::Sin($ang)
    $y = 64 - 52 * [math]::Cos($ang)
    $grande = if ($f -gt 0.5) { 1 } else { 0 }
    $Caminho.Data = [Windows.Media.Geometry]::Parse([string]::Format($Script:Invariante, 'M 64,12 A 52,52 0 {0} 1 {1:0.###},{2:0.###}', $grande, $x, $y))
    $Caminho.Stroke = Get-Pincel (Get-CorNota $Valor)
}

function Get-CorNota { param([double]$Nota) if ($Nota -ge 75) { '#24B476' } elseif ($Nota -ge 50) { '#F0A04B' } else { '#F26B6B' } }
function Get-RotuloNota { param([double]$Nota) if ($Nota -ge 85) { 'Em ótima forma' } elseif ($Nota -ge 70) { 'Bom, dá para melhorar' } elseif ($Nota -ge 50) { 'Pode melhorar' } else { 'Precisa de atenção' } }

function Show-Erro {
    param([string]$Onde, $Erro)
    [void][Windows.MessageBox]::Show("$Onde`n`n$($Erro.Exception.Message)", 'Canivete Suíço Odistinto', 'OK', 'Warning')
}

function Open-ModuloConsole {
    param([string]$Menu)
    $arq = Join-Path $Script:Raiz 'CanivetePC.ps1'
    Start-Process -FilePath $Script:PowerShellExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$arq`"", '-Menu', $Menu, '-SemPreparacao')
}

function Open-BuscaDriver {
    $arq = Join-Path $Script:Raiz 'BuscaDriverOD.ps1'
    Start-Process -FilePath $Script:PowerShellExe -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$arq`"")
}

# =====================================================================================
#  TAREFAS EM SEGUNDO PLANO (runspace + timer)
# =====================================================================================
function Start-Tarefa {
    param([string]$Nome, [string]$Codigo, $Dados, [scriptblock]$AoTerminar)
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('Sync', $Script:Sync)
    $rs.SessionStateProxy.SetVariable('Dados', $Dados)
    $rs.SessionStateProxy.SetVariable('TextoCanivete', $Script:TextoCanivete)
    $rs.SessionStateProxy.SetVariable('TextoAnalise', $Script:TextoAnalise)
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $codigoCompleto = "`$ErrorActionPreference = 'Continue'`n. ([scriptblock]::Create(`$TextoCanivete)) -SoFuncoes`n. ([scriptblock]::Create(`$TextoAnalise))`n`$ErrorActionPreference = 'Continue'`n" + $Codigo
    [void]$ps.AddScript($codigoCompleto)
    $h = $ps.BeginInvoke()
    [void]$Script:Tarefas.Add([pscustomobject]@{ Nome = $Nome; PS = $ps; H = $h; RS = $rs; Fim = $AoTerminar })
}

function Test-TarefaAtiva { param([string]$Nome) return [bool](@($Script:Tarefas | Where-Object { $_.Nome -eq $Nome }).Count) }

function Invoke-Tique {
    foreach ($t in @($Script:Tarefas)) {
        if (-not $t.H.IsCompleted) { continue }
        [void]$Script:Tarefas.Remove($t)
        $res = $null; $erro = $null
        try {
            $saida = $t.PS.EndInvoke($t.H)
            if ($saida.Count -gt 0) { $res = $saida[$saida.Count - 1] }
            if ($t.PS.Streams.Error.Count -gt 0 -and $null -eq $res) { $erro = $t.PS.Streams.Error[0].ToString() }
        } catch { $erro = $_.Exception.Message }
        try { $t.PS.Dispose(); $t.RS.Close(); $t.RS.Dispose() } catch {}
        try { & $t.Fim $res $erro } catch { Show-Erro "Erro ao mostrar o resultado de '$($t.Nome)'." $_ }
    }
    # Andamento da análise e dos logs
    if (Test-TarefaAtiva 'analise') { $Script:C.txtEtapa.Text = $Script:Sync.Etapa }
    while ($Script:LidosLog -lt $Script:Sync.Log.Count) {
        $Script:C.txtLogAnalise.AppendText($Script:Sync.Log[$Script:LidosLog] + "`r`n"); $Script:LidosLog++
        $Script:C.txtLogAnalise.ScrollToEnd()
    }
    while ($Script:LidosLogInst -lt $Script:Sync.LogInst.Count) {
        $Script:C.txtLogInst.AppendText($Script:Sync.LogInst[$Script:LidosLogInst] + "`r`n"); $Script:LidosLogInst++
        $Script:C.txtLogInst.ScrollToEnd()
    }
    foreach ($k in @($Script:FilaInst.Keys)) {
        $st = $Script:Sync.Inst[$k]
        if (-not $st) { continue }
        $ref = $Script:FilaInst[$k]
        switch ($st) {
            'aguardando' { $ref.Status.Text = 'Aguardando'; $ref.Status.Foreground = Get-Pincel '#9A9A9A' }
            'instalando' { $ref.Status.Text = 'Instalando...'; $ref.Status.Foreground = Get-Pincel '#24B476'; $ref.Barra.IsIndeterminate = $true; $ref.Barra.Visibility = 'Visible' }
            'ok'         { $ref.Status.Text = 'Instalado'; $ref.Status.Foreground = Get-Pincel '#24B476'; $ref.Barra.IsIndeterminate = $false; $ref.Barra.Value = 100 }
            'falhou'     { $ref.Status.Text = 'Falhou'; $ref.Status.Foreground = Get-Pincel '#F26B6B'; $ref.Barra.IsIndeterminate = $false; $ref.Barra.Value = 0 }
        }
    }
}

# =====================================================================================
#  NAVEGAÇÃO
# =====================================================================================
function Show-Pagina {
    param([string]$Tag)
    foreach ($p in 'pgInicio', 'pgAnalise', 'pgDrivers', 'pgInstalar', 'pgModulo') { $Script:C[$p].Visibility = 'Collapsed' }
    switch ($Tag) {
        'inicio'   { $Script:C.pgInicio.Visibility = 'Visible' }
        'analise'  { $Script:C.pgAnalise.Visibility = 'Visible'; if (-not $Script:Analise -and -not (Test-TarefaAtiva 'analise')) { Start-Analise } }
        'drivers'  { $Script:C.pgDrivers.Visibility = 'Visible' }
        'instalar' { $Script:C.pgInstalar.Visibility = 'Visible' }
        default {
            $m = $Script:Modulos[$Tag]
            if (-not $m) { return }
            $Script:C.txtModTitulo.Text = $m.Titulo
            $Script:C.txtModDesc.Text = $m.Desc
            $Script:C.modItens.Children.Clear()
            foreach ($i in $m.Itens) {
                $l = New-Object Windows.Controls.StackPanel
                $l.Orientation = 'Horizontal'
                $l.Margin = New-Margem 0 0 0 6
                [void]$l.Children.Add((New-Texto '>' 13 '#24B476' -Mono))
                $tx = New-Texto $i 14 '#D0D0D0' -Quebra
                $tx.Margin = New-Margem 10 0 0 0
                [void]$l.Children.Add($tx)
                [void]$Script:C.modItens.Children.Add($l)
            }
            $Script:C.btnModAbrir.Content = "Abrir $($m.Titulo)"
            $Script:C.btnModAbrir.Tag = $m.Menu
            $Script:C.pgModulo.Visibility = 'Visible'
        }
    }
    $Script:C.txtCaminho.Text = $(if ($Script:TitulosPagina[$Tag]) { $Script:TitulosPagina[$Tag] } elseif ($Script:Modulos[$Tag]) { $Script:Modulos[$Tag].Titulo } else { '' })
}

function Select-Pagina {
    param([string]$Tag)
    if ($Script:ItensMenu[$Tag]) { $Script:ItensMenu[$Tag].IsChecked = $true } else { Show-Pagina $Tag }
}

# =====================================================================================
#  INÍCIO: informações do PC
# =====================================================================================
$Script:CodigoInfo = @'
Get-SystemInfo
$net = Test-Internet
if ($net -and $Script:Config.SincronizarRelogio) { Test-ClockSync }
$bat = @(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
$saude = @(Get-BatteryHealth)
$disco = Get-DiscoSistema
$saudeDisco = ''
try {
    $num = (Get-Partition -DriveLetter $disco.Letra -ErrorAction Stop).DiskNumber
    $pd = Get-PhysicalDisk -ErrorAction Stop | Where-Object { [string]$_.DeviceId -eq [string]$num } | Select-Object -First 1
    if ($pd) { $saudeDisco = [string]$pd.HealthStatus }
} catch {}
$slots = 0; $usados = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue).Count
try { $slots = (Get-CimInstance Win32_PhysicalMemoryArray -ErrorAction Stop | Measure-Object -Property MemoryDevices -Sum).Sum } catch {}
$def = $null; try { $def = Get-MpComputerStatus -ErrorAction Stop } catch {}
$fw = $true; try { $fw = -not [bool](@(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { -not $_.Enabled }).Count) } catch {}
$w11 = @(); try { $w11 = @(Get-Win11Readiness) } catch {}
$lic = $null
try {
    $lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f'" -ErrorAction Stop |
        Select-Object -First 1
} catch {}
$oem = ''; try { $oem = (Get-CimInstance SoftwareLicensingService -ErrorAction Stop).OA3xOriginalProductKey } catch {}
[pscustomobject]@{
    Sys = $Script:Sys; Internet = $net
    NaBateria = ($bat.Count -gt 0 -and [int]$bat[0].BatteryStatus -eq 1)
    Carga = $(if ($bat.Count -gt 0) { $bat[0].EstimatedChargeRemaining } else { $null })
    TemBateria = ($bat.Count -gt 0)
    SaudeBateria = $(if ($saude.Count -gt 0) { $saude[0].'Saúde %' } else { $null })
    Disco = $disco; SaudeDisco = $saudeDisco
    Slots = $slots; SlotsUsados = $usados
    Defender = $(if ($def) { [pscustomobject]@{ TempoReal = [bool]$def.RealTimeProtectionEnabled; Rapida = $def.QuickScanAge; Completa = $def.FullScanAge } } else { $null })
    Firewall = $fw
    W11 = $w11
    Ativado = $(if ($lic) { [int]$lic.LicenseStatus -eq 1 } else { $null })
    ChaveOEM = [bool]$oem
}
'@

function Set-Chips {
    param($Info)
    $Script:C.chips.Children.Clear()
    if ($Info.Internet) { [void]$Script:C.chips.Children.Add((New-Chip '● internet')) }
    else { [void]$Script:C.chips.Children.Add((New-Chip '● sem internet' '#F26B6B' '#1AF26B6B')) }
    [void]$Script:C.chips.Children.Add((New-Chip '● administrador'))
    if ($Info.TemBateria) {
        if ($Info.NaBateria) { [void]$Script:C.chips.Children.Add((New-Chip "● na bateria ($($Info.Carga)%)" '#F0A04B' '#1AF0A04B')) }
        else { [void]$Script:C.chips.Children.Add((New-Chip "● na tomada ($($Info.Carga)%)")) }
    }
}

function Show-Info {
    param($Info, $Erro)
    if (-not $Info) { $Script:C.txtMaquina.Text = "Não deu para ler o computador: $Erro"; return }
    $Script:Info = $Info
    $s = $Info.Sys
    $ver = if ($s.DisplayVer) { " $($s.DisplayVer)" } else { '' }
    $Script:C.txtMaquina.Text = "$env:COMPUTERNAME · $($s.Manufacturer) $($s.Model) · $($s.OS)$ver"
    Set-Chips $Info

    $Script:C.infoCpu.Text = ($s.CPU -replace '\s+', ' ').Trim()
    $livres = if ($Info.Slots -gt 0) { " · $([math]::Max(0, $Info.Slots - $Info.SlotsUsados)) de $($Info.Slots) slots livres" } else { '' }
    $Script:C.infoRam.Text = "$(Format-Num $s.RAMGB 0) GB$livres"
    $sd = switch ($Info.SaudeDisco) { 'Healthy' { 'saudável' } 'Warning' { 'com alerta' } 'Unhealthy' { 'com defeito' } default { '' } }
    $Script:C.infoDisco.Text = "$($Info.Disco.Tipo) $(Format-Num $Info.Disco.TotalGB 0) GB$(if ($sd) { " · $sd" })"
    if ($Info.SaudeDisco -eq 'Unhealthy' -or $Info.SaudeDisco -eq 'Warning') { $Script:C.infoDisco.Foreground = Get-Pincel '#F26B6B' }
    if (-not $Info.TemBateria) { $Script:C.infoBateria.Text = 'Sem bateria (desktop)' }
    elseif ($null -ne $Info.SaudeBateria) {
        $Script:C.infoBateria.Text = "Saúde $($Info.SaudeBateria)%$(if ($Info.SaudeBateria -lt 60) { ' · vale trocar' })"
        if ($Info.SaudeBateria -lt 60) { $Script:C.infoBateria.Foreground = Get-Pincel '#F0A04B' }
    } else { $Script:C.infoBateria.Text = 'Saúde não informada' }
    $falhas = @($Info.W11 | Where-Object { $_.Ok -eq $false } | ForEach-Object { $_.Item })
    if ($Info.W11.Count -eq 0) { $Script:C.infoW11.Text = 'Não verificado' }
    elseif ($falhas.Count -eq 0) { $Script:C.infoW11.Text = 'Compatível'; $Script:C.infoW11.Foreground = Get-Pincel '#24B476' }
    else { $Script:C.infoW11.Text = "Não atende: $($falhas -join ', ')"; $Script:C.infoW11.Foreground = Get-Pincel '#F0A04B' }
    if ($null -eq $Info.Ativado) { $Script:C.infoLicenca.Text = 'Não verificado' }
    elseif ($Info.Ativado) { $Script:C.infoLicenca.Text = "Ativado$(if ($Info.ChaveOEM) { ' · chave OEM na BIOS' })"; $Script:C.infoLicenca.Foreground = Get-Pincel '#24B476' }
    else { $Script:C.infoLicenca.Text = 'Não ativado'; $Script:C.infoLicenca.Foreground = Get-Pincel '#F26B6B' }

    if ($Info.Defender) {
        $ok = $Info.Defender.TempoReal -and $Info.Firewall
        $Script:C.valSeg.Text = $(if ($ok) { 'Protegido' } else { 'Atenção' })
        $Script:C.dotSeg.Fill = Get-Pincel $(if ($ok) { '#24B476' } else { '#F26B6B' })
        $Script:C.detSeg.Text = "Defender $(if ($Info.Defender.TempoReal) { 'ativo' } else { 'com proteção em tempo real DESLIGADA' }), firewall $(if ($Info.Firewall) { 'ligado' } else { 'DESLIGADO' }). Última verificação completa há $($Info.Defender.Completa) dia(s)."
    } else {
        $Script:C.valSeg.Text = 'Outro antivírus'
        $Script:C.dotSeg.Fill = Get-Pincel '#F0A04B'
        $Script:C.detSeg.Text = "O Defender não respondeu (pode haver outro antivírus). Firewall $(if ($Info.Firewall) { 'ligado' } else { 'DESLIGADO' })."
    }
    $d = $Info.Disco
    $pct = if ($d.TotalGB -gt 0) { [math]::Round(100 - $d.LivreGB / $d.TotalGB * 100) } else { 0 }
    $Script:C.titDisco.Text = "Disco $($d.Letra):"
    $Script:C.valDisco.Text = "$(Format-Num $d.LivreGB 0) GB livres"
    $Script:C.detDisco.Text = "$pct% ocupado · $($d.Tipo)."
    $Script:C.dotDisco.Fill = Get-Pincel $(if ($pct -ge 90) { '#F26B6B' } elseif ($pct -ge 80) { '#F0A04B' } else { '#24B476' })
}

# =====================================================================================
#  ANÁLISE: antes × depois
# =====================================================================================
function Start-Analise {
    if (Test-TarefaAtiva 'analise') { return }
    $Script:C.painelAguarde.Visibility = 'Visible'
    $Script:C.painelAnalise.Visibility = 'Collapsed'
    $Script:C.btnAnalisar.IsEnabled = $false
    $Script:C.btnInicioAnalisar.IsEnabled = $false
    $Script:C.txtNotaRotulo.Text = 'Analisando...'
    Start-Tarefa -Nome 'analise' -Codigo 'Get-AnaliseSistema' -AoTerminar { param($r, $e) Show-Analise $r $e }
}

function Show-Analise {
    param($Analise, $Erro)
    $Script:C.btnAnalisar.IsEnabled = $true
    $Script:C.btnInicioAnalisar.IsEnabled = $true
    if (-not $Analise) {
        $Script:C.txtEtapa.Text = "A análise falhou: $Erro"
        $Script:C.txtNotaRotulo.Text = 'Análise falhou'
        return
    }
    $Script:Analise = $Analise
    $Script:C.painelAguarde.Visibility = 'Collapsed'
    $Script:C.painelAnalise.Visibility = 'Visible'
    $Script:C.txtAnaliseData.Text = "// análise de $($Analise.Data.ToString('dd/MM/yyyy HH:mm'))"
    Build-Metricas
    Build-Melhorias
    Build-Hardware
    Update-Projecao
}

function New-CartaoMetrica {
    param([string]$Nome, [string]$Nota)
    $card = New-Cartao 16
    $card.Margin = New-Margem 0 0 16 16
    $sp = New-Object Windows.Controls.StackPanel
    $topo = New-Object Windows.Controls.DockPanel
    $delta = New-Texto '' 13 '#24B476' -Negrito -Mono
    [Windows.Controls.DockPanel]::SetDock($delta, 'Right')
    [void]$topo.Children.Add($delta)
    [void]$topo.Children.Add((New-Texto $Nome 15 '#EDEDED' -Negrito))
    [void]$sp.Children.Add($topo)
    $refs = @{ Delta = $delta }
    foreach ($lado in 'Hoje', 'Depois') {
        $linha = New-Object Windows.Controls.DockPanel
        $linha.Margin = New-Margem 0 10 0 0
        $rot = New-Texto $lado.ToLower() 11 '#8A8A8A' -Mono
        $rot.Width = 52
        $rot.VerticalAlignment = 'Center'
        [Windows.Controls.DockPanel]::SetDock($rot, 'Left')
        $val = New-Texto '' 12 $(if ($lado -eq 'Hoje') { '#BDBDBD' } else { '#EDEDED' }) -Negrito
        $val.Width = 74
        $val.TextAlignment = 'Right'
        $val.VerticalAlignment = 'Center'
        [Windows.Controls.DockPanel]::SetDock($val, 'Right')
        $barra = New-Barra $(if ($lado -eq 'Hoje') { '#5A5A5A' } else { '#24B476' })
        $barra.Margin = New-Margem 0 0 8 0
        [void]$linha.Children.Add($rot)
        [void]$linha.Children.Add($val)
        [void]$linha.Children.Add($barra)
        [void]$sp.Children.Add($linha)
        $refs["Val$lado"] = $val
        $refs["Barra$lado"] = $barra
    }
    $nt = New-Texto $Nota 12 '#9A9A9A' -Quebra
    $nt.Margin = New-Margem 0 10 0 0
    [void]$sp.Children.Add($nt)
    $refs.Nota = $nt
    $card.Child = $sp
    [void]$Script:C.metricas.Children.Add($card)
    return $refs
}

function Build-Metricas {
    $Script:C.metricas.Children.Clear()
    $Script:CartoesMetrica = @{
        Boot   = New-CartaoMetrica 'Tempo para ligar' 'Do botão até a área de trabalho pronta, medido pelo Windows.'
        Ram    = New-CartaoMetrica 'Memória em uso' "De $(Format-Num $Script:Analise.RamTotalGB 0) GB. Acima de 80% o Windows passa a usar o disco como memória."
        Itens  = New-CartaoMetrica 'Programas na inicialização' 'Cada um atrasa o início e fica rodando em segundo plano.'
        Livre  = New-CartaoMetrica "Espaço livre no $($Script:Analise.Disco.Letra):" 'Abaixo de 15% livre, atualizações começam a falhar.'
    }
    if ($null -eq $Script:Analise.BootS) { $Script:CartoesMetrica.Boot.Nota.Text = 'O Windows ainda não registrou o tempo de inicialização (aparece depois de um reinício completo).' }
}

function Add-GrupoMelhoria {
    param([string]$Cat, [string]$Titulo, [string]$Desc, [string]$Risco, [bool]$RiscoAlto, [object[]]$Itens)
    $card = New-Cartao 14
    $card.Margin = New-Margem 0 0 0 10
    $sp = New-Object Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Texto $Titulo 14 '#EDEDED' -Negrito -Quebra))
    $d = New-Texto $Desc 12 '#9A9A9A' -Quebra
    $d.Margin = New-Margem 0 4 0 8
    [void]$sp.Children.Add($d)
    $chips = New-Object Windows.Controls.WrapPanel
    $chips.Margin = New-Margem 0 0 0 8
    $efeito = New-Chip ''
    [void]$chips.Children.Add($efeito)
    if ($RiscoAlto) { [void]$chips.Children.Add((New-Chip $Risco '#F0A04B' '#1AF0A04B')) } else { [void]$chips.Children.Add((New-Chip $Risco)) }
    [void]$sp.Children.Add($chips)
    $Script:ChipsEfeito[$Cat] = $efeito.Child
    foreach ($it in $Itens) {
        $cb = New-Object Windows.Controls.CheckBox
        $cb.Style = $Script:Janela.FindResource('Marcador')
        $cb.IsChecked = [bool]$it.Marcado
        $cb.Margin = New-Margem 0 4 0 4
        $conteudo = New-Object Windows.Controls.StackPanel
        [void]$conteudo.Children.Add((New-Texto $it.Texto 13 '#D0D0D0' -Quebra))
        if ($it.Sub) { [void]$conteudo.Children.Add((New-Texto $it.Sub 11 '#8A8A8A' -Mono -Quebra)) }
        $cb.Content = $conteudo
        $cb.Add_Click({ Update-Projecao })
        [void]$sp.Children.Add($cb)
        [void]$Script:Marcadores.Add([pscustomobject]@{ Cat = $Cat; Id = $it.Id; Caixa = $cb })
    }
    $card.Child = $sp
    [void]$Script:C.listaMelhorias.Children.Add($card)
}

function Build-Melhorias {
    $Script:C.listaMelhorias.Children.Clear()
    $Script:Marcadores.Clear()
    $Script:ChipsEfeito = @{}
    $a = $Script:Analise

    $ativos = @($a.Inicio | Where-Object { $_.Ativo } | Sort-Object -Property @{ Expression = { [int]$_.Essencial } }, @{ Expression = { -$_.MemoriaMB } })
    if ($ativos.Count -gt 0) {
        $itens = @(foreach ($i in $ativos) {
            $sub = "$($i.Local)$(if ($i.MemoriaMB -gt 0) { " · $($i.MemoriaMB) MB agora" })$(if ($i.Essencial) { ' · melhor manter' })"
            @{ Id = $i.Id; Texto = $i.Nome; Sub = $sub; Marcado = (-not $i.Essencial) }
        })
        Add-GrupoMelhoria 'inicio' 'Programas que abrem com o Windows' 'Desmarcados aqui, continuam instalados e abrem quando você quiser. Segurança, drivers e sincronização de arquivos vêm desmarcados.' 'risco baixo · desfaz' $false $itens
    }
    $totalLimpo = 0; foreach ($v in $a.Limpavel.Values) { $totalLimpo += $v }
    if ($totalLimpo -ge 0.1) {
        $partes = foreach ($k in $a.Limpavel.Keys) { "$k $(Format-Num $a.Limpavel[$k]) GB" }
        Add-GrupoMelhoria 'limpeza' 'Limpar temporários, cache do Windows Update e lixeira' "Arquivos que o Windows recria sozinho. Nada dos documentos é apagado. $($partes -join ' · ')." 'risco baixo · não desfaz' $false @(@{ Id = 'limpeza'; Texto = 'Limpar agora'; Marcado = $true })
    }
    if (@($a.Servicos).Count -gt 0) {
        $itens = @(foreach ($s in $a.Servicos) { @{ Id = $s.Nome; Texto = $s.Desc; Sub = "$($s.Nome) · $(if ($s.Status -eq 'Running') { 'rodando' } else { 'parado' }) · início $($s.TipoInicio)"; Marcado = $true } })
        Add-GrupoMelhoria 'servicos' 'Desligar serviços sem uso' 'Ficam desativados; dá para religar pelo "desfazer".' 'risco médio · desfaz' $true $itens
    }
    if ($a.Visual.Transparencia -or $a.Visual.Animacoes) {
        Add-GrupoMelhoria 'visual' 'Efeitos visuais mais leves' 'Desliga a transparência e as animações de janela e da barra de tarefas. Fontes e ícones continuam iguais.' 'risco baixo · desfaz' $false @(@{ Id = 'visual'; Texto = 'Deixar mais leve'; Marcado = $true })
    }
    if (@($a.Apps).Count -gt 0) {
        $itens = @(foreach ($p in $a.Apps) { @{ Id = $p.Id; Texto = $p.Nome; Sub = 'app da Microsoft Store'; Marcado = $true } })
        Add-GrupoMelhoria 'apps' 'Remover apps que vieram de fábrica' 'Removidos só deste usuário. Para voltar, instale de novo pela Microsoft Store.' 'risco médio · não desfaz' $true $itens
    }
    if ($Script:C.listaMelhorias.Children.Count -eq 0) {
        [void]$Script:C.listaMelhorias.Children.Add((New-Texto 'Nada a ajustar no software: o Windows está enxuto.' 13 '#24B476' -Quebra))
    }
}

function Build-Hardware {
    $a = $Script:Analise
    $rec = @()
    $ramPct = $a.RamUsoGB / [math]::Max(0.1, $a.RamTotalGB) * 100
    if ($a.RamTotalGB -le 8.5 -and $ramPct -ge 70) { $rec += "Memória: $(Format-Num $a.RamTotalGB 0) GB com $([math]::Round($ramPct))% em uso. Mais memória é o que mais ajuda aqui." }
    if ($a.Disco.Tipo -eq 'HD') { $rec += 'O Windows está num HD: trocar por SSD é a melhoria que mais acelera o PC.' }
    if ($null -ne $a.BateriaPct -and $a.BateriaPct -lt 60) { $rec += "Bateria com $($a.BateriaPct)% da capacidade original: vale trocar." }
    $livrePct = if ($a.Disco.TotalGB -gt 0) { $a.Disco.LivreGB / $a.Disco.TotalGB * 100 } else { 100 }
    if ($livrePct -lt 10) { $rec += 'Pouco espaço no disco: mova arquivos para outro lugar ou troque por um disco maior.' }
    $Script:C.txtHardware.Text = $(if ($rec.Count) { $rec -join "`n" } else { 'Nada a recomendar no hardware.' })
}

function Get-SelecaoAtual {
    $s = @{ Inicio = @(); Limpeza = $false; Servicos = @(); Visual = $false; Apps = @() }
    foreach ($m in $Script:Marcadores) {
        if (-not $m.Caixa.IsChecked) { continue }
        switch ($m.Cat) {
            'inicio'   { $s.Inicio += $m.Id }
            'limpeza'  { $s.Limpeza = $true }
            'servicos' { $s.Servicos += $m.Id }
            'visual'   { $s.Visual = $true }
            'apps'     { $s.Apps += $m.Id }
        }
    }
    return $s
}

function Set-BarraDisco {
    param($Grade, [object[]]$Partes)   # Partes: @(@(valor, cor), ...)
    $Grade.Children.Clear()
    $Grade.ColumnDefinitions.Clear()
    $n = 0
    foreach ($p in $Partes) {
        $cd = New-Object Windows.Controls.ColumnDefinition
        $cd.Width = New-Object Windows.GridLength([math]::Max([double]$p[0], 0.0001), [Windows.GridUnitType]::Star)
        [void]$Grade.ColumnDefinitions.Add($cd)
        $b = New-Object Windows.Controls.Border
        $b.Background = Get-Pincel $p[1]
        [Windows.Controls.Grid]::SetColumn($b, $n)
        [void]$Grade.Children.Add($b)
        $n++
    }
}

function Update-Projecao {
    $a = $Script:Analise
    if (-not $a) { return }
    $sel = Get-SelecaoAtual
    $p = Get-Projecao -Analise $a -Selecao $sel
    $hoje = $a.Nota

    Set-Anel $Script:C.arcHoje $hoje
    Set-Anel $Script:C.arcDepois $p.Nota
    Set-Anel $Script:C.arcInicio $hoje
    $Script:C.txtHoje.Text = [string]$hoje
    $Script:C.txtDepois.Text = [string]$p.Nota
    $Script:C.txtNotaInicio.Text = [string]$hoje
    $Script:C.txtNotaRotulo.Text = Get-RotuloNota $hoje
    $ganho = $p.Nota - $hoje
    $Script:C.txtGanho.Text = $(if ($ganho -gt 0) { "+$ganho pontos" } else { 'sem mudança' })
    $det = @()
    if ($null -ne $a.BootS -and $null -ne $p.BootS -and $p.BootS -lt $a.BootS) { $det += "liga cerca de $($a.BootS - $p.BootS) s mais rápido" }
    if ($p.RamUsoGB -lt $a.RamUsoGB) { $det += "sobra $(Format-Num ($a.RamUsoGB - $p.RamUsoGB)) GB de memória" }
    if ($p.LivreGB -gt $a.Disco.LivreGB) { $det += "libera $(Format-Num ($p.LivreGB - $a.Disco.LivreGB)) GB" }
    $Script:C.txtGanhoDet.Text = $(if ($det.Count) { ($det -join ', ') + '. Estimativa: a nota junta inicialização, memória, disco, serviços e efeitos.' } else { 'Marque melhorias para ver o efeito.' })
    $Script:C.txtNotaResumo.Text = "$($Script:Marcadores.Count) melhorias encontradas. Estimativa depois de aplicar: $($p.Nota)."

    $m = $Script:CartoesMetrica
    if ($null -ne $a.BootS) {
        $m.Boot.ValHoje.Text = "$($a.BootS) s"; $m.Boot.ValDepois.Text = "$($p.BootS) s"
        Set-Barra $m.Boot.BarraHoje $a.BootS $a.BootS; Set-Barra $m.Boot.BarraDepois $p.BootS $a.BootS
        $m.Boot.Delta.Text = $(if ($p.BootS -lt $a.BootS) { "-$($a.BootS - $p.BootS) s" } else { 'igual' })
    } else {
        $m.Boot.ValHoje.Text = '-'; $m.Boot.ValDepois.Text = '-'; $m.Boot.Delta.Text = ''
        Set-Barra $m.Boot.BarraHoje 0 1; Set-Barra $m.Boot.BarraDepois 0 1
    }
    $m.Ram.ValHoje.Text = "$(Format-Num $a.RamUsoGB) GB"; $m.Ram.ValDepois.Text = "$(Format-Num $p.RamUsoGB) GB"
    Set-Barra $m.Ram.BarraHoje $a.RamUsoGB $a.RamTotalGB; Set-Barra $m.Ram.BarraDepois $p.RamUsoGB $a.RamTotalGB
    $m.Ram.Delta.Text = $(if ($p.RamUsoGB -lt $a.RamUsoGB) { "-$(Format-Num ($a.RamUsoGB - $p.RamUsoGB)) GB" } else { 'igual' })
    $itensHoje = @($a.Inicio | Where-Object { $_.Ativo }).Count
    $m.Itens.ValHoje.Text = [string]$itensHoje; $m.Itens.ValDepois.Text = [string]$p.Itens
    Set-Barra $m.Itens.BarraHoje $itensHoje ([math]::Max(1, $itensHoje)); Set-Barra $m.Itens.BarraDepois $p.Itens ([math]::Max(1, $itensHoje))
    $m.Itens.Delta.Text = $(if ($p.Itens -lt $itensHoje) { "-$($itensHoje - $p.Itens)" } else { 'igual' })
    $maxLivre = [math]::Max($p.LivreGB * 1.15, 1)
    $m.Livre.ValHoje.Text = "$(Format-Num $a.Disco.LivreGB) GB"; $m.Livre.ValDepois.Text = "$(Format-Num $p.LivreGB) GB"
    Set-Barra $m.Livre.BarraHoje $a.Disco.LivreGB $maxLivre; Set-Barra $m.Livre.BarraDepois $p.LivreGB $maxLivre
    $m.Livre.Delta.Text = $(if ($p.LivreGB -gt $a.Disco.LivreGB) { "+$(Format-Num ($p.LivreGB - $a.Disco.LivreGB)) GB" } else { 'igual' })

    # Disco: ocupado, o que dá para limpar e livre
    $d = $a.Disco
    $tmp = [double]$a.Limpavel['Temporários']; $wu = [double]$a.Limpavel['Cache do Windows Update']; $lix = [double]$a.Limpavel['Lixeira']
    $ocupado = [math]::Max(0, $d.TotalGB - $d.LivreGB - $tmp - $wu - $lix)
    Set-BarraDisco $Script:C.barraDiscoHoje @(@($ocupado, '#4A4A4A'), @($tmp, '#F0A04B'), @($wu, '#E7C35A'), @($lix, '#C9663B'), @($d.LivreGB, '#24B476'))
    if ($sel.Limpeza) { Set-BarraDisco $Script:C.barraDiscoDepois @(@($ocupado, '#4A4A4A'), @($p.LivreGB, '#24B476')) }
    else { Set-BarraDisco $Script:C.barraDiscoDepois @(@($ocupado, '#4A4A4A'), @($tmp, '#F0A04B'), @($wu, '#E7C35A'), @($lix, '#C9663B'), @($d.LivreGB, '#24B476')) }
    $Script:C.txtDiscoTitulo.Text = "Disco $($d.Letra): ($(Format-Num $d.TotalGB 0) GB, $($d.Tipo))"
    $Script:C.txtDiscoResumo.Text = "livre hoje $(Format-Num $d.LivreGB) GB · depois $(Format-Num $p.LivreGB) GB"
    $Script:C.legendaDisco.Children.Clear()
    foreach ($l in @(@('Ocupado', $ocupado, '#4A4A4A'), @('Temporários', $tmp, '#F0A04B'), @('Cache do Windows Update', $wu, '#E7C35A'), @('Lixeira', $lix, '#C9663B'), @('Livre', $d.LivreGB, '#24B476'))) {
        $sp = New-Object Windows.Controls.StackPanel
        $sp.Orientation = 'Horizontal'
        $sp.Margin = New-Margem 0 0 14 4
        $q = New-Object Windows.Controls.Border
        $q.Width = 10; $q.Height = 10; $q.CornerRadius = New-Object Windows.CornerRadius(3); $q.Background = Get-Pincel $l[2]
        $q.Margin = New-Margem 0 0 6 0
        [void]$sp.Children.Add($q)
        [void]$sp.Children.Add((New-Texto "$($l[0]) $(Format-Num $l[1]) GB" 12 '#BDBDBD'))
        [void]$Script:C.legendaDisco.Children.Add($sp)
    }

    # Efeito de cada grupo
    $desl = @($a.Inicio | Where-Object { $sel.Inicio -contains $_.Id })
    if ($Script:ChipsEfeito.inicio) {
        $mb = ($desl | Measure-Object -Property MemoriaMB -Sum).Sum
        $Script:ChipsEfeito.inicio.Text = "$($desl.Count) marcados · ~$([math]::Round($desl.Count * $Script:SegundosPorItemInicio)) s · $(if ($mb) { $mb } else { 0 }) MB"
    }
    if ($Script:ChipsEfeito.limpeza) { $Script:ChipsEfeito.limpeza.Text = "+$(Format-Num ($tmp + $wu + $lix)) GB livres" }
    if ($Script:ChipsEfeito.servicos) { $Script:ChipsEfeito.servicos.Text = "$(@($sel.Servicos).Count) serviços" }
    if ($Script:ChipsEfeito.visual) { $Script:ChipsEfeito.visual.Text = 'mais leve' }
    if ($Script:ChipsEfeito.apps) { $Script:ChipsEfeito.apps.Text = "$(@($sel.Apps).Count) apps" }

    $n = @($Script:Marcadores | Where-Object { $_.Caixa.IsChecked }).Count
    $Script:C.txtMarcadas.Text = "$n de $($Script:Marcadores.Count) marcadas"
    $Script:C.btnAplicar.Content = $(if ($n -gt 0) { "Aplicar $n melhorias" } else { 'Só otimizar o disco' })
    $Script:C.btnAplicar.IsEnabled = ($n -gt 0 -or $Script:C.chkOtimizar.IsChecked) -and -not (Test-TarefaAtiva 'melhorias')
}

function Invoke-Aplicar {
    $sel = Get-SelecaoAtual
    $n = @($Script:Marcadores | Where-Object { $_.Caixa.IsChecked }).Count
    $msg = "Aplicar $n melhorias neste PC?`n`n" +
        $(if ($Script:C.chkPonto.IsChecked) { "Um ponto de restauração é criado antes.`n" } else { "SEM ponto de restauração.`n" }) +
        'Inicialização, serviços e efeitos visuais podem ser desfeitos depois. Limpeza e apps removidos não voltam.'
    if ([Windows.MessageBox]::Show($msg, 'Aplicar melhorias', 'YesNo', 'Question') -ne 'Yes') { return }
    $Script:C.btnAplicar.IsEnabled = $false
    $Script:C.btnDesfazer.IsEnabled = $false
    $Script:C.txtLogAnalise.Visibility = 'Visible'
    $dados = @{ Analise = $Script:Analise; Sel = $sel; Ponto = [bool]$Script:C.chkPonto.IsChecked; Otimizar = [bool]$Script:C.chkOtimizar.IsChecked }
    Start-Tarefa -Nome 'melhorias' -Dados $dados -Codigo 'Invoke-Melhorias -Analise $Dados.Analise -Selecao $Dados.Sel -PontoRestauracao $Dados.Ponto -OtimizarDisco $Dados.Otimizar' -AoTerminar {
        param($r, $e)
        $Script:C.btnDesfazer.IsEnabled = $true
        if ($e) { $Script:C.txtLogAnalise.AppendText("Erro: $e`r`n") }
        Start-Analise
    }
}

function Invoke-Desfazer {
    if ([Windows.MessageBox]::Show('Desfazer a última aplicação de melhorias (inicialização, serviços e efeitos visuais)?', 'Desfazer', 'YesNo', 'Question') -ne 'Yes') { return }
    $Script:C.btnDesfazer.IsEnabled = $false
    $Script:C.txtLogAnalise.Visibility = 'Visible'
    Start-Tarefa -Nome 'melhorias' -Codigo 'Undo-UltimasMelhorias' -AoTerminar {
        param($r, $e)
        $Script:C.btnDesfazer.IsEnabled = $true
        if ($e) { $Script:C.txtLogAnalise.AppendText("Erro: $e`r`n") }
        Start-Analise
    }
}

# =====================================================================================
#  INSTALAR PROGRAMAS
# =====================================================================================
function Build-Programas {
    $Script:CaixasApp = [ordered]@{}
    $grupos = @(
        @{ Nome = '// básico'; Chaves = $Script:ProfileBasic }
        @{ Nome = '// desenvolvedor'; Chaves = @($Script:ProfileDev | Where-Object { $Script:ProfileBasic -notcontains $_ }) }
    )
    foreach ($g in $grupos) {
        $t = New-Texto $g.Nome 12 '#8A8A8A' -Mono
        $t.Margin = New-Margem 0 4 0 10
        [void]$Script:C.gruposApps.Children.Add($t)
        $grade = New-Object Windows.Controls.Primitives.UniformGrid
        $grade.Columns = 3
        $grade.Margin = New-Margem 0 0 -10 12
        foreach ($k in $g.Chaves) {
            $app = $Script:Apps[$k]
            $b = New-Object Windows.Controls.Border
            $b.Style = $Script:Janela.FindResource('Cartao')
            $b.Padding = New-Margem 12 10 12 10
            $b.Margin = New-Margem 0 0 10 10
            $cb = New-Object Windows.Controls.CheckBox
            $cb.Style = $Script:Janela.FindResource('Marcador')
            $cb.Tag = $k
            $c = New-Object Windows.Controls.StackPanel
            [void]$c.Children.Add((New-Texto $app.Name 13 '#EDEDED' -Negrito -Quebra))
            $origem = if ($app.Winget) { $app.Winget } elseif ($app.Custom) { 'instalador próprio' } else { $app.Choco }
            [void]$c.Children.Add((New-Texto $origem 11 '#8A8A8A' -Mono -Quebra))
            $cb.Content = $c
            $cb.Add_Click({ Update-Fila })
            $b.Child = $cb
            [void]$grade.Children.Add($b)
            $Script:CaixasApp[$k] = $cb
        }
        [void]$Script:C.gruposApps.Children.Add($grade)
    }
}

function Set-Perfil {
    param([string]$Perfil)
    $lista = switch ($Perfil) { 'basico' { $Script:ProfileBasic } 'dev' { $Script:ProfileDev } default { @() } }
    foreach ($k in @($Script:CaixasApp.Keys)) { $Script:CaixasApp[$k].IsChecked = ($lista -contains $k) }
    Update-Fila
}

function Update-Fila {
    if (Test-TarefaAtiva 'instalar') { return }
    $sel = @($Script:CaixasApp.Keys | Where-Object { $Script:CaixasApp[$_].IsChecked })
    $Script:C.filaInst.Children.Clear()
    $Script:FilaInst = @{}
    foreach ($k in $sel) {
        $sp = New-Object Windows.Controls.StackPanel
        $sp.Margin = New-Margem 0 0 0 10
        $topo = New-Object Windows.Controls.DockPanel
        $st = New-Texto 'Na fila' 12 '#9A9A9A' -Mono
        [Windows.Controls.DockPanel]::SetDock($st, 'Right')
        [void]$topo.Children.Add($st)
        [void]$topo.Children.Add((New-Texto $Script:Apps[$k].Name 13 '#EDEDED' -Negrito))
        [void]$sp.Children.Add($topo)
        $pb = New-Object Windows.Controls.ProgressBar
        $pb.Height = 4
        $pb.Margin = New-Margem 0 6 0 0
        $pb.Foreground = Get-Pincel '#24B476'
        $pb.Background = Get-Pincel '#242424'
        $pb.BorderThickness = New-Margem 0 0 0 0
        $pb.Visibility = 'Hidden'
        [void]$sp.Children.Add($pb)
        [void]$Script:C.filaInst.Children.Add($sp)
        $Script:FilaInst[$k] = @{ Status = $st; Barra = $pb }
    }
    $Script:C.txtQtdInst.Text = "$($sel.Count) programas"
    $Script:C.btnInstalar.Content = $(if ($sel.Count) { "Instalar $($sel.Count) programas" } else { 'Marque os programas' })
    $Script:C.btnInstalar.IsEnabled = $sel.Count -gt 0
}

function Invoke-Instalar {
    $sel = @($Script:CaixasApp.Keys | Where-Object { $Script:CaixasApp[$_].IsChecked })
    if ($sel.Count -eq 0) { return }
    if ($Script:Info -and -not $Script:Info.Internet) { [void][Windows.MessageBox]::Show('Sem internet: não dá para instalar agora.', 'Instalar programas'); return }
    if ([Windows.MessageBox]::Show("Instalar $($sel.Count) programas?", 'Instalar programas', 'YesNo', 'Question') -ne 'Yes') { return }
    Update-Fila
    $Script:Sync.Inst.Clear()
    foreach ($k in $sel) { $Script:Sync.Inst[$k] = 'aguardando' }
    $Script:C.btnInstalar.IsEnabled = $false
    foreach ($cb in $Script:CaixasApp.Values) { $cb.IsEnabled = $false }
    $Script:C.txtLogInst.Visibility = 'Visible'
    $codigo = @'
$Script:Results = New-Object System.Collections.Generic.List[object]
foreach ($k in $Dados) {
    $Sync.Inst[$k] = 'instalando'
    [void]$Sync.LogInst.Add("$(Get-Date -Format 'HH:mm:ss')  Instalando $($Script:Apps[$k].Name)...")
    Install-App -Key $k
    $r = if ($Script:Results.Count) { $Script:Results[$Script:Results.Count - 1] } else { $null }
    $ok = $r -and $r.Resultado -eq 'OK'
    $Sync.Inst[$k] = $(if ($ok) { 'ok' } else { 'falhou' })
    [void]$Sync.LogInst.Add("$(Get-Date -Format 'HH:mm:ss')  $($Script:Apps[$k].Name): $(if ($ok) { 'instalado' } else { 'FALHOU' })")
}
Update-SessionPath
[pscustomobject]@{ Reiniciar = (Test-PendingReboot); Falhas = @($Script:Results | Where-Object { $_.Resultado -ne 'OK' }).Count }
'@
    Start-Tarefa -Nome 'instalar' -Dados $sel -Codigo $codigo -AoTerminar {
        param($r, $e)
        foreach ($cb in $Script:CaixasApp.Values) { $cb.IsEnabled = $true }
        $Script:C.btnInstalar.IsEnabled = $true
        if ($e) { $Script:C.txtLogInst.AppendText("Erro: $e`r`n") }
        $msg = 'Instalação concluída.'
        if ($r -and $r.Falhas -gt 0) { $msg += " $($r.Falhas) programa(s) falharam: veja o log." }
        if ($r -and $r.Reiniciar) { $msg += "`n`nO Windows precisa reiniciar para concluir. Reinicie quando puder." }
        [void][Windows.MessageBox]::Show($msg, 'Instalar programas')
    }
}

# =====================================================================================
#  MONTAGEM DA JANELA
# =====================================================================================
$Script:Janela = [Windows.Markup.XamlReader]::Parse($xaml)
$Script:C = @{}
foreach ($nome in 'txtVersao', 'txtPreparoTitulo', 'txtPreparo', 'menu', 'chips', 'txtMaquina', 'txtCaminho',
    'pgInicio', 'pgAnalise', 'pgDrivers', 'pgInstalar', 'pgModulo',
    'btnInicioAnalisar', 'arcInicio', 'txtNotaInicio', 'txtNotaRotulo', 'txtNotaResumo', 'btnInicioVerAnalise', 'btnInicioRelatorio',
    'infoCpu', 'infoRam', 'infoDisco', 'infoBateria', 'infoW11', 'infoLicenca',
    'btnTileDrivers', 'btnTileWU', 'btnTileSeg', 'btnTileDisco', 'dotSeg', 'valSeg', 'detSeg', 'dotDisco', 'titDisco', 'valDisco', 'detDisco', 'acoes',
    'btnAnalisar', 'txtAnaliseData', 'painelAguarde', 'txtEtapa', 'painelAnalise', 'arcHoje', 'txtHoje', 'arcDepois', 'txtDepois', 'txtGanho', 'txtGanhoDet',
    'metricas', 'txtDiscoResumo', 'txtDiscoTitulo', 'barraDiscoHoje', 'barraDiscoDepois', 'legendaDisco',
    'txtMarcadas', 'listaMelhorias', 'txtHardware', 'chkPonto', 'chkOtimizar', 'btnAplicar', 'btnDesfazer', 'txtLogAnalise',
    'btnAbrirBusca', 'btnDriversConsole',
    'rbBasico', 'rbDev', 'rbInd', 'gruposApps', 'txtQtdInst', 'filaInst', 'txtLogInst', 'btnInstalar',
    'txtModTitulo', 'txtModDesc', 'modItens', 'btnModAbrir') {
    $Script:C[$nome] = $Script:Janela.FindName($nome)
}
$Script:C.txtVersao.Text = "v$Script:VersaoApp"

# Fontes da marca (pasta fontes\). Sem a pasta, fica Segoe UI / Consolas.
$pastaFontes = Join-Path $Script:Raiz 'fontes'
if (Test-Path (Join-Path $pastaFontes 'SpaceGrotesk-Regular.ttf')) {
    $base = New-Object Uri(([Uri]$pastaFontes).AbsoluteUri.TrimEnd('/') + '/')
    $Script:Janela.Resources['FonteTexto'] = New-Object Windows.Media.FontFamily($base, './#Space Grotesk, Segoe UI')
    $Script:Janela.Resources['FonteMono']  = New-Object Windows.Media.FontFamily($base, './#JetBrains Mono, Consolas')
    $Script:Janela.Resources['FontePixel'] = New-Object Windows.Media.FontFamily($base, './#Jersey 25, Segoe UI')
}

# Menu lateral
$Script:ItensMenu = @{}
foreach ($rb in $Script:C.menu.Children) {
    if ($rb -is [Windows.Controls.RadioButton]) {
        $Script:ItensMenu[[string]$rb.Tag] = $rb
        $rb.Add_Checked({ try { Show-Pagina ([string]$this.Tag) } catch { Show-Erro 'Erro ao abrir a página.' $_ } })
    }
}

# Ações rápidas
foreach ($a in @(
        @('analise', 'Analisar e otimizar', 'Nota de saúde, antes e depois e melhorias com um clique.'),
        @('drivers', 'Drivers e BIOS', 'Compara com o Windows Update e o site do fabricante.'),
        @('instalar', 'Instalar programas', 'Perfis Básico e Desenvolvedor ou escolha um a um.'),
        @('reparar', 'Reparar o Windows', 'DISM, SFC, CHKDSK e reset do Windows Update.'),
        @('hardware', 'Relatório para o cliente', 'Hardware, saúde, Windows 11 e recomendações.'),
        @('backup', 'Backup antes de formatar', 'Arquivos, favoritos, Outlook, Wi-Fi, impressoras e chaves.'))) {
    $bt = New-Object Windows.Controls.Button
    $bt.Style = $Script:Janela.FindResource('Acao')
    $bt.Tag = $a[0]
    $sp = New-Object Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Texto $a[1] 14 '#EDEDED' -Negrito))
    $ds = New-Texto $a[2] 12 '#9A9A9A' -Quebra
    $ds.Margin = New-Margem 0 4 0 0
    [void]$sp.Children.Add($ds)
    $bt.Content = $sp
    $bt.Add_Click({ Select-Pagina ([string]$this.Tag) })
    [void]$Script:C.acoes.Children.Add($bt)
}

# Botões
$Script:C.btnInicioAnalisar.Add_Click({ Select-Pagina 'analise'; if ($Script:Analise) { Start-Analise } })
$Script:C.btnInicioVerAnalise.Add_Click({ Select-Pagina 'analise' })
$Script:C.btnInicioRelatorio.Add_Click({ Open-ModuloConsole 'Menu-Hardware' })
$Script:C.btnTileDrivers.Add_Click({ try { Open-BuscaDriver } catch { Show-Erro 'Não deu para abrir o BuscaDriverOD.' $_ } })
$Script:C.btnTileWU.Add_Click({ Open-ModuloConsole 'Menu-Updates' })
$Script:C.btnTileSeg.Add_Click({ Select-Pagina 'seguranca' })
$Script:C.btnTileDisco.Add_Click({ Select-Pagina 'analise' })
$Script:C.btnAnalisar.Add_Click({ Start-Analise })
$Script:C.btnAplicar.Add_Click({ try { Invoke-Aplicar } catch { Show-Erro 'Erro ao aplicar as melhorias.' $_ } })
$Script:C.btnDesfazer.Add_Click({ try { Invoke-Desfazer } catch { Show-Erro 'Erro ao desfazer.' $_ } })
$Script:C.chkOtimizar.Add_Click({ Update-Projecao })
$Script:C.btnAbrirBusca.Add_Click({ try { Open-BuscaDriver } catch { Show-Erro 'Não deu para abrir o BuscaDriverOD.' $_ } })
$Script:C.btnDriversConsole.Add_Click({ Open-ModuloConsole 'Menu-Drivers' })
$Script:C.btnModAbrir.Add_Click({ try { Open-ModuloConsole ([string]$this.Tag) } catch { Show-Erro 'Não deu para abrir o módulo.' $_ } })
$Script:C.rbBasico.Add_Checked({ Set-Perfil 'basico' })
$Script:C.rbDev.Add_Checked({ Set-Perfil 'dev' })
$Script:C.rbInd.Add_Checked({ Set-Perfil 'individual' })
$Script:C.btnInstalar.Add_Click({ try { Invoke-Instalar } catch { Show-Erro 'Erro ao instalar.' $_ } })

Build-Programas
Set-Perfil 'basico'

# Preparação do ambiente: o PC não suspende enquanto a janela estiver aberta.
try {
    if ($Script:Config.ManterAcordado) {
        [void](Set-KeepAwake $true)
        Enable-WorkMode
    }
    $Script:C.txtPreparoTitulo.Text = 'Ambiente preparado'
    $Script:C.txtPreparo.Text = 'Não suspende, tampa liberada e o Windows Update não reinicia sozinho. Volta ao normal ao fechar.'
} catch {
    $Script:C.txtPreparoTitulo.Text = 'Preparação incompleta'
    $Script:C.txtPreparo.Text = $_.Exception.Message
}

$Script:Janela.Add_Closing({
    param($s, $e)
    $ativas = @($Script:Tarefas | Where-Object { $_.Nome -in @('instalar', 'melhorias') })
    if ($ativas.Count -gt 0) {
        $r = [Windows.MessageBox]::Show('Ainda tem uma instalação ou melhoria em andamento. Fechar mesmo assim?', 'Canivete Suíço Odistinto', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { $e.Cancel = $true; return }
    }
    try { Restore-WorkMode } catch {}
})

$Script:Timer = New-Object Windows.Threading.DispatcherTimer
$Script:Timer.Interval = [TimeSpan]::FromMilliseconds(300)
$Script:Timer.Add_Tick({ try { Invoke-Tique } catch {} })
$Script:Timer.Start()

$Script:ItensMenu['inicio'].IsChecked = $true
Start-Tarefa -Nome 'info' -Codigo $Script:CodigoInfo -AoTerminar { param($r, $e) Show-Info $r $e }
Start-Analise

try {
    [void]$Script:Janela.ShowDialog()
} finally {
    $Script:Timer.Stop()
    try { Restore-WorkMode } catch {}
}
