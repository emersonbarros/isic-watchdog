# isic-watchdog

Watchdog para manter o app **Intelbras iSIC Lite** (`com.intelbras.isiclite`) sempre aberto e mostrando as câmeras em um tablet Android antigo usado como monitor.

O app às vezes trava e para de exibir o vídeo. Este script roda no próprio tablet (como root) e reinicia o app quando necessário.

## O que ele faz

A cada 30 segundos:

- acorda a tela se estiver apagada;
- reinicia o app se ele não estiver em primeiro plano;
- reinicia o app se a imagem estiver congelada — compara screenshots consecutivos; como o relógio do OSD da câmera muda a cada segundo, imagens idênticas significam vídeo travado;
- faz um reinício preventivo a cada 6 horas.

Após reiniciar, toca no botão de tela cheia se o app abriu em retrato.

## Horário noturno com sensor de luz

Entre `NIGHT_START` e `NIGHT_END` (padrão 23:00 às 05:00) o watchdog troca a tela sempre ligada pelo sensor de luz ambiente do tablet, lido a cada 5 segundos:

- qualquer luz no cômodo (`LUX_ON`, padrão 3 lux, em duas leituras seguidas): acende a tela, tira a tela de bloqueio e abre o app em tela cheia;
- cômodo escuro (abaixo de `LUX_OFF`, padrão 1 lux) por `NIGHT_OFF_DELAY` segundos (padrão 180): fecha o app e apaga a tela;
- se alguém ligar a tela pelo botão power, o app abre e a tela apaga de novo depois de `NIGHT_OFF_DELAY` segundos no escuro.

As duas leituras seguidas evitam que farol de carro ou relâmpago acendam a tela. À noite o brilho fica fixo em `NIGHT_BRIGHTNESS` (padrão 120, de 0 a 255), porque o brilho automático, com pouca luz, deixa a tela escura demais. No fim do horário noturno o brilho automático volta, a tela acende e o app é reiniciado.

Detalhes do Android 5.1 que o script contorna:

- Com a tela apagada o aparelho suspende a CPU e o `sleep` do loop para de contar. No horário noturno o script segura um wakelock (`/sys/power/wake_lock`), que é solto no fim do horário noturno.
- O Android desliga o sensor de luz quando a tela apaga ou o brilho está no manual, e o valor lido fica congelado. O script desliga e liga o sensor (`/sys/class/input/input3/enable`) antes de cada leitura.
- Depois de apagar a tela pelo botão power, a tela de bloqueio volta ao acender. O script a dispensa com `input keyevent 82`.

Os caminhos do sensor (`LUX_FILE`, `LUX_ENABLE`) são do Galaxy Tab 10.1 (sensor BH1721FVC). Em outro aparelho, procure em `/sys/class/input/*/name` pelo `light_sensor`.

Durante a noite o log registra a luz do cômodo a cada 30 minutos, o que ajuda a escolher o `LUX_ON`. Para ver todas as leituras, inicie o watchdog com `DEBUG=1`.

## Requisitos

- Tablet Android com root via SuperSU (usa `/su/su.d` para iniciar no boot) e `busybox`.
- Depuração USB habilitada e `adb` no computador (Android Studio / platform-tools).

Testado em Samsung Galaxy Tab 10.1 (`p4wifi`), Android 5.1.1, iSIC Lite 2.4.12.

## Arquivos

| Arquivo | Função |
|---|---|
| `isic_watchdog.sh` | O watchdog. Instalado em `/data/local/isic_watchdog.sh`. |
| `99isic_watchdog` | Script de boot do SuperSU (`/su/su.d`) que inicia o watchdog. |
| `install.sh` | Envia os scripts ao tablet via adb e (re)inicia o watchdog. |

## Instalação

Com o tablet conectado por USB:

```sh
./install.sh
```

Também liga "manter tela ligada enquanto carrega" (`stay_on_while_plugged_in=7`).

## Configuração

Variáveis no topo de `isic_watchdog.sh`:

- `CHECK_INTERVAL` — intervalo entre checagens (s);
- `FROZEN_LIMIT` — checagens seguidas com imagem igual antes de reiniciar;
- `MAX_UPTIME` — reinício preventivo (s);
- `FULLSCREEN_X` / `FULLSCREEN_Y` — posição do botão de tela cheia, em coordenadas de retrato;
- `NIGHT_START` / `NIGHT_END` — horário noturno, em `HHMM`;
- `NIGHT_OFF_DELAY` — segundos de cômodo escuro até apagar a tela;
- `LUX_ON` — luz (lux) a partir da qual a tela acende;
- `LUX_OFF` — luz (lux) abaixo da qual o cômodo conta como escuro;
- `NIGHT_BRIGHTNESS` — brilho fixo da tela no horário noturno (0 a 255).

Depois de editar, rode `./install.sh` de novo.

`NIGHT_START`, `NIGHT_END`, `NIGHT_OFF_DELAY`, `LUX_ON`, `LUX_OFF` e `NIGHT_BRIGHTNESS` também podem vir do ambiente, o que facilita testar com uma janela curta:

```sh
$ADB shell "su -c 'kill \$(cat /data/local/tmp/isic_watchdog/pid)'"
$ADB shell "su -c '( NIGHT_START=1400 NIGHT_END=1410 NIGHT_OFF_DELAY=15 DEBUG=1 busybox setsid /system/bin/sh /data/local/isic_watchdog.sh </dev/null >/dev/null 2>&1 & ) &'"
```

## Ajustes recomendados no tablet

O horário noturno depende do relógio. O tzdata do Android 5.1 ainda aplica o horário de verão brasileiro (extinto em 2019), e o relógio fica 1 hora adiantado entre outubro e fevereiro. Use um fuso sem horário de verão com a mesma hora e desligue o fuso automático:

```sh
$ADB shell "su -c 'service call alarm 3 s16 America/Recife'"
$ADB shell settings put global auto_time_zone 0
```

Brilho automático, um pouco mais escuro que o padrão (o ajuste vai de -1 a 1):

```sh
$ADB shell settings put system screen_brightness_mode 1
$ADB shell settings put system screen_auto_brightness_adj -0.4
```

## Comandos úteis

```sh
ADB=adb   # ou ~/Library/Android/sdk/platform-tools/adb

# log
$ADB shell "su -c 'cat /data/local/tmp/isic_watchdog/watchdog.log'"

# parar
$ADB shell "su -c 'kill \$(cat /data/local/tmp/isic_watchdog/pid)'"
```

## Limitações

- Se o app travar mostrando um spinner animado (imagem muda), não é detectado como congelado; só o reinício preventivo resolve.
- A posição do botão de tela cheia é fixa e pode mudar com atualizações do app.
- O wakelock do horário noturno mantém a CPU acordada; a economia vem da tela e do app parados.
- Se a luz da rua deixar o cômodo em `LUX_OFF` ou mais à noite, a tela não apaga. Ajuste `LUX_ON` e `LUX_OFF` pelo log.
- Luz fraca ou de outro cômodo pode não chegar ao sensor, que lê 0 lux. O botão power continua abrindo as câmeras.
