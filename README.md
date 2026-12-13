# BuscaDriverOD

Programa para Windows que identifica o hardware do PC e mostra, para cada driver, se ele está na versão mais atual.

## Uso rápido (sem baixar nada)

Abra o **PowerShell** no Windows e cole:

```powershell
irm https://raw.githubusercontent.com/mateuscwb/buscaDriverOD/main/instalar.ps1 | iex
```

Ele pede permissão de administrador, baixa a versão mais recente para `%LOCALAPPDATA%\BuscaDriverOD\app` e abre a janela. Para só gerar o relatório HTML:

```powershell
$env:BUSCADRIVER_RELATORIO='1'; irm https://raw.githubusercontent.com/mateuscwb/buscaDriverOD/main/instalar.ps1 | iex
```

## Como usar (pasta local)

1. Copie a pasta para o PC com Windows 10 ou 11.
2. Dê dois cliques em **`Iniciar.bat`** (ele pede permissão de administrador e abre a janela).
3. A verificação começa sozinha. A consulta ao Windows Update pode levar de 1 a 3 minutos.

Só quer o relatório? Rode **`Relatorio.bat`**: ele grava um HTML na Área de Trabalho e abre no navegador.

Não precisa instalar nada: usa o PowerShell 5.1 e o WPF que já vêm no Windows.

## O que aparece

Dispositivos agrupados por categoria: **BIOS / Firmware, Chipset, Vídeo, Áudio, Rede Ethernet, Wi-Fi, Bluetooth, Armazenamento, USB** e **Sem driver**.
Para cada um: versão e data do driver instalado, a versão mais nova encontrada, de onde ela veio (coluna **Fonte**) e o status:

| Status | Significado |
|---|---|
| Em dia | Nem o Windows Update nem o site do fabricante têm versão mais nova |
| Atualização disponível | Há driver mais novo no Windows Update (dá para instalar pelo programa) |
| Atualização no fabricante | O site do fabricante tem versão mais nova (botão **Baixar do fabricante**) |
| Possível atualização | O fabricante usa outra numeração; só a data indica que há algo mais novo |
| Driver genérico | Está com o driver padrão da Microsoft; o do fabricante costuma ser melhor |
| Sem driver / Com erro | Dispositivo sem driver ou com erro no Gerenciador de Dispositivos |
| Confira no fabricante | BIOS de marca sem API: use **BIOS no site** (abaixo) |

Botões: **BIOS no site**, **Baixar do fabricante**, **Site do fabricante**, **Catálogo Microsoft** (busca pelo Hardware ID), **Suporte do PC**, **Exportar HTML** e **Instalar atualizações** (as do Windows Update; as selecionadas, ou todas se nenhuma estiver selecionada).

## Fontes consultadas

| Fonte | Como | Cobre |
|---|---|---|
| Windows Update | API `Microsoft.Update.Session`, direto na Microsoft | Todos os dispositivos |
| NVIDIA | API do GeForce Experience, pelo ID da placa | Placas NVIDIA (desktop e notebook) |
| AMD | Página oficial de drivers (versão do Adrenalin) | Placas e APUs AMD |
| Dell | Catálogo do Dell Command Update (`downloads.dell.com/catalog`), pelo System ID | Drivers e BIOS de notebooks/desktops Dell |
| HP | Referência do HP Image Assistant (`hpia.hpcloud.hp.com`), pelo ID da plataforma | Drivers e BIOS de notebooks/desktops HP |
| Lenovo | Catálogo do Lenovo System Update (`download.lenovo.com/catalog`), pelo tipo de máquina | Drivers e BIOS das linhas Think (ThinkPad, ThinkCentre, ThinkStation) |
| ASUS | API do site de suporte (`asus.com/support/api`), pelo modelo da placa | BIOS e drivers de placas-mãe e notebooks ASUS |
| MSI, Gigabyte, ASRock, Acer e demais marcas | Navegador embutido (**BIOS no site**) | BIOS de placas-mãe e notebooks de qualquer marca |
| Intel | — | Sem API pública: o link abre o Intel Driver & Support Assistant |

## BIOS no site (qualquer marca)

Gigabyte, MSI, ASRock, Acer e várias outras marcas não têm API pública e bloqueiam programas que acessam o site sozinhos. Para elas, o botão **BIOS no site** (ou dois cliques na linha da BIOS) abre a página de suporte da placa **dentro do programa**, num navegador embutido (Microsoft Edge WebView2), visível para você:

1. O programa monta o endereço da página pelo modelo da placa (Gigabyte, MSI, ASRock, Acer) ou faz uma busca (outras marcas).
2. Se a página não for a certa, navegue nela mesma (barra de endereço e botão voltar). Se aparecer CAPTCHA, resolva normalmente.
3. A cada 2 segundos o programa lê o texto da página aberta, acha as versões de BIOS (cada uma com sua data), separa as beta e compara com a instalada:
   - Gigabyte: `F20`, `F19b`
   - MSI: `7C91vAH1` (a instalada `A.H1` é convertida)
   - ASRock: `3.20` (a instalada `P3.20` é convertida)
   - outras marcas: versões no mesmo formato da instalada, perto da palavra BIOS
4. **Usar este resultado** grava a versão em `%LOCALAPPDATA%\BuscaDriverOD\bios-lida.json`. Ela passa a valer nas próximas verificações, inclusive no `Relatorio.bat`.

O programa não clica em nada nem preenche nada na página: só lê o texto que você está vendo. Na primeira vez ele baixa as DLLs do WebView2 do pacote oficial da Microsoft no NuGet (versão fixa, conferida pelo SHA-512). O WebView2 Runtime já vem no Windows 11; no Windows 10, se faltar, o programa avisa.

Os catálogos baixados ficam em cache por 24 h em `%LOCALAPPDATA%\BuscaDriverOD\cache`.

## Como funciona

- **Inventário:** `Win32_PnPSignedDriver`, `Win32_PnPEntity`, `Get-NetAdapter` (para separar Wi-Fi de Ethernet), `Win32_BIOS`, `Win32_BaseBoard`, `Win32_ComputerSystem` (System ID da Dell, tipo de máquina da Lenovo).
- **Comparação:** cada driver é ligado ao dispositivo pelo Hardware ID. A versão só é comparada número a número quando segue a mesma numeração da instalada. NVIDIA (ex.: `32.0.15.6636` → `566.36`), BIOS HP (`T76 Ver. 01.25.00`), Lenovo (`N34ET72W`) e ASUS (`3645`) são convertidas antes. Quando a numeração é diferente, vale a data.
- **Instalação:** só as do Windows Update, pela mesma API; exige administrador. Os downloads dos fabricantes abrem no navegador, para você instalar.

## Código

- `BuscaDriverOD.ps1`: janela (WPF) e relatório HTML.
- `lib/Nucleo.ps1`: inventário, Windows Update e status.
- `lib/Fontes.ps1`: conectores dos fabricantes, comparação de versões e leitura de BIOS em páginas.
- `lib/Navegador.ps1`: janela do navegador embutido (WebView2).

## Parâmetros

```powershell
.\BuscaDriverOD.ps1                 # janela
.\BuscaDriverOD.ps1 -SemInterface   # só o relatório HTML
.\BuscaDriverOD.ps1 -SemInterface -Offline -Saida C:\temp\drivers.html
```
