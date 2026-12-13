# Canivete Suíço Odistinto: módulos

Toolkit em PowerShell para técnicos: instala programas, atualiza, repara e diagnostica o Windows. A janela (`CaniveteOD.ps1`) reúne tudo; este arquivo descreve os módulos do `CanivetePC.ps1`, que também rodam em modo console.

## Como usar

Sem baixar nada, no PowerShell:

```powershell
irm https://raw.githubusercontent.com/mateuscwb/buscaDriverOD/main/instalar.ps1 | iex
```

Ou pela pasta (pendrive, por exemplo):

1. Copie a pasta do projeto para o PC (o `CanivetePC.ps1` precisa ficar junto do `BuscaDriverOD.ps1` e da pasta `lib`).
2. Dê **duplo clique em `Canivete.cmd`** (janela) ou em `CaniveteConsole.cmd` (console) e aceite o UAC.
3. No console, navegue pelos menus digitando o número da opção. `0` volta ou sai.

Se preferir abrir manualmente, use o PowerShell **como Administrador**:

```powershell
powershell -ExecutionPolicy Bypass -File .\CanivetePC.ps1
```

Os logs e downloads ficam em `C:\ProgramData\CanivetePC\`. Os relatórios (eventos, programas e bateria) vão para a Área de Trabalho.

## Preparação automática do ambiente

Ao abrir (na janela ou no console), o canivete prepara o PC para não interromper o trabalho:

| O que faz | Por quê |
|---|---|
| Plano de energia: **suspender, hibernar, desligar disco e desligar tela = nunca**; **fechar a tampa = não fazer nada** (na tomada e na bateria) | Notebook não dorme no meio de instalação, DISM ou backup |
| Mantém o PC acordado enquanto a janela estiver aberta | Garante o mesmo efeito mesmo se o plano de energia for alterado |
| Desativa o QuickEdit do console | Um clique na janela não "congela" mais o script |
| Bloqueia a reinicialização automática do Windows Update | O PC não reinicia sozinho no meio do trabalho |
| Confere e sincroniza **data/hora** pela internet | Relógio errado quebra HTTPS, winget, Windows Update e ativação |
| Avisa se o **notebook está na bateria**, se há **pouco espaço** ou **reinicialização pendente** | São as causas mais comuns de falha em instalações |

Os valores originais ficam salvos em `C:\ProgramData\CanivetePC\estado_original.json` e **voltam ao normal ao sair pela opção 0**, ao reiniciar pelo script ou com Ctrl+C. Se a janela for fechada no **X**, a restauração acontece na próxima vez que o script for aberto e fechado. Também dá para restaurar a qualquer momento pelo menu **Preparação do ambiente**.

Para mudar esse comportamento, edite o bloco `$Script:Config` no início do `CanivetePC.ps1`:

```powershell
$Script:Config = @{
    ManterAcordado            = $true
    ManterTelaLigada          = $true
    TampaNaoSuspende          = $true
    BloquearReinicioWU        = $true
    SincronizarRelogio        = $true
    DesativarQuickEdit        = $true
    PontoRestauracaoAoIniciar = $false
    EspacoMinimoGB            = 10
}
```

## Compatibilidade

| Sistema | Suporte |
|---|---|
| Windows 10 1809+ / Windows 11 | Completo |
| Windows Server 2019 / 2022 / 2025 | Completo (exceto ponto de restauração e apps da Store) |
| Windows 10 LTSC / Server 2016 | Usa o Chocolatey quando o winget não pode ser instalado |
| Windows 7 / 8.1 | Não suportado (sem winget e sem TLS moderno por padrão) |

Para instalar, o script tenta primeiro o **winget**. Se o winget não existir, ele é instalado automaticamente. Se mesmo assim falhar, o script usa o **Chocolatey**. Alguns itens baixam direto do fabricante: VC++, Office, PowerShell 7, Python e Node.

## Menus

1. **Instalar programas**
   - **Básico**: Chrome, Firefox pt-BR, Java 8, .NET 3.5 / 4.8 / 8 / 10, VC++ 2015+, Adobe Reader, Microsoft 365 pt-BR, K-Lite, TeamViewer e WinRAR.
   - **Desenvolvedor**: tudo do Básico + Git, VS Code, Cursor, Claude Desktop, Claude Code, ChatGPT, Termius, Windows Terminal, WSL e Docker Desktop.
   - **Individual**: escolha por número (`1,3,5-8`).
2. **Ativação do Windows**: status, chave OEM gravada na BIOS, inserir chave, ativar online.
3. **PowerShell 7**: última versão estável direto do GitHub, com o winget como alternativa.
4. **Python / Node.js**: lista as versões suportadas, consultadas online, marcando a mais recente e a recomendada.
5. **Atualizações**: Windows Update (inclui Microsoft Update), drivers (BuscaDriverOD, Windows Update e ferramentas Dell, Lenovo, HP, Intel, AMD e NVIDIA), programas (winget, Chocolatey, Store e Office) e Defender.
6. **Drivers e BIOS (BuscaDriverOD)**: abre a janela que mostra cada dispositivo e a BIOS, se a versão instalada é a mais nova no Windows Update e no site do fabricante, e instala ou baixa as atualizações. Veja o [README](README.md).
7. **Segurança**: status, verificações do Defender (rápida, completa e offline), Malwarebytes, AdwCleaner, MSERT, ESET Online Scanner, KVRT, Autoruns, e debloat com WinUtil, Win11Debloat e O&O ShutUp10++.
8. **Reparar**: reparo completo automático, DISM (inclusive com ISO), SFC, CHKDSK, reset do Windows Update, rede, temporários, spooler, Store, saúde dos discos e teste de RAM.
9. **Diagnóstico de eventos**: diagnóstico rápido em semáforo, erros agrupados com **"o que é" e "o que fazer"**, telas azuis com o significado do código, quedas de energia, disco, apps que travam e relatório HTML.
10. **Hardware**
   - **Relatório para o cliente** (HTML, imprime ou salva em PDF): identificação, memória, discos (saúde, desgaste, temperatura), vídeo, bateria, segurança, compatibilidade com o Windows 11, eventos e **recomendações automáticas** (trocar HD por SSD, bateria gasta, pouca RAM, Windows 10 sem suporte...). Tem campos de cliente, nº da OS, técnico e assinatura.
   - Requisitos do Windows 11 (CPU, TPM 2.0, Secure Boot, UEFI, RAM e disco).
   - Temperaturas, saúde dos discos e saúde da bateria.
   - **Ferramentas de teste**: HWiNFO, CPU-Z, GPU-Z, CrystalDiskInfo/Mark, OCCT, AIDA64 Extreme, FurMark 2, HWMonitor, Core Temp, Cinebench, Prime95, MemTest86, Hard Disk Sentinel, BlueScreenView, DDU e BatteryInfoView. A opção **K** instala o kit do técnico de uma vez.
11. **Impressoras**: listar, adicionar por IP (driver instalado, .INF do fabricante ou driver universal IPP), remover impressoras fantasmas/duplicadas, portas e dispositivos sem uso, remover drivers travados, destravar a fila, definir a padrão, página de teste, backup e restauração (PrintBrm).
12. **Rede**: adaptadores, configurações, teste de conectividade, DNS, reset, senhas de Wi-Fi salvas e firewall.
13. **Computador e domínio**: renomear, ingressar no AD (com checagem de DNS, OU e novo nome), sair do domínio e reparar a relação de confiança.
14. **Backup / Formatação / Troca de PC**
    - **Backup completo pré-formatação** para pendrive, HD externo ou pasta de rede: pastas pessoais (Área de Trabalho, Documentos, Downloads, Imagens...), favoritos do Chrome/Edge/Brave/Firefox (também convertidos para HTML), assinaturas e PSTs do Outlook, Notas Autoadesivas, redes Wi-Fi com senha, impressoras, lista de programas, drivers e informações do PC.
    - O arquivo de informações traz modelo, serial, **chave OEM da BIOS**, licença, Office, usuários, rede, unidades mapeadas e as **chaves de recuperação do BitLocker**.
    - **Restauração** guiada para outro usuário ou PC, com reinstalação dos programas pelo `winget import` e dos drivers pelo `pnputil`.
    - Os backups ficam em `<destino>\CanivetePC_Backup\<PC>_<data>`.
15. **Preparação do ambiente**: refaz as verificações, restaura ou reaplica a energia, sincroniza o relógio e cria um ponto de restauração.

## Observações

- Rode como o **próprio usuário** do PC, desde que ele seja administrador. Apps instalados por usuário (Cursor, Claude, Termius) vão para o perfil de quem executou.
- Docker e WSL exigem reiniciar. O script avisa quando há reinicialização pendente.
- Os debloats são de terceiros (open source). Crie um ponto de restauração antes: o script oferece isso automaticamente.
