#!/system/bin/sh
# Watchdog do app Intelbras iSIC Lite.
# Roda como root no tablet. A cada CHECK_INTERVAL segundos:
#  - acorda a tela se estiver apagada
#  - reinicia o app se ele nao estiver em primeiro plano
#  - reinicia o app se a imagem estiver congelada (screenshots identicos;
#    o relogio do OSD da camera muda a cada segundo, entao imagem igual = travado)
#  - reinicia o app a cada MAX_UPTIME segundos por precaucao
# Entre NIGHT_START e NIGHT_END (horario noturno) o sensor de luz manda:
#  - qualquer luz no comodo (>= LUX_ON): acende a tela, com brilho fixo, e abre o app
#  - comodo escuro por NIGHT_OFF_DELAY segundos: fecha o app e apaga a tela

PKG=com.intelbras.isiclite
CHECK_INTERVAL=30
FROZEN_LIMIT=2          # checagens seguidas com imagem identica antes de reiniciar
MAX_UPTIME=21600        # reinicio preventivo (6h)
LAUNCH_WAIT=15
FULLSCREEN_X=743        # botao tela cheia (coordenadas em retrato)
FULLSCREEN_Y=705
# Horario noturno (HHMM): tela apagada e app parado para economizar energia.
# Nesse periodo o sensor de luz manda: luz do comodo acesa = tela acesa com as
# cameras; comodo escuro por NIGHT_OFF_DELAY s = tela apagada.
NIGHT_START=${NIGHT_START:-2300}
NIGHT_END=${NIGHT_END:-0500}
NIGHT_CHECK=5           # intervalo de checagem a noite (s)
NIGHT_OFF_DELAY=${NIGHT_OFF_DELAY:-180}     # comodo escuro por esse tempo = apaga a tela
LUX_ON=${LUX_ON:-3}     # a partir disso (lux) acende a tela (qualquer luz fraca)
LUX_OFF=${LUX_OFF:-1}   # abaixo disso (lux) considera o comodo escuro
NIGHT_BRIGHTNESS=${NIGHT_BRIGHTNESS:-120}   # brilho fixo (0-255) a noite; o automatico fica escuro demais
LUX_FILE=/sys/devices/virtual/lightsensor/switch_cmd/lightsensor_file_illuminance
LUX_ENABLE=/sys/class/input/input3/enable
WAKELOCK=isic_watchdog
DIR=/data/local/tmp/isic_watchdog
LOG=$DIR/watchdog.log
SHOT=$DIR/shot.raw

mkdir -p $DIR
echo $$ > $DIR/pid

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> $LOG
    if [ $(wc -c < $LOG) -gt 500000 ]; then
        tail -n 2000 $LOG > $LOG.tmp && mv $LOG.tmp $LOG
    fi
}

rotation() {
    dumpsys window | grep -m1 mCurrentRotation | sed 's/.*=//'
}

screen_on() {
    dumpsys power | grep -q 'Display Power: state=ON'
}

wake_screen() {
    input keyevent 224
    sleep 2
    # a tela de bloqueio (deslizar) volta apos apagar com o power; dispensa
    if dumpsys window policy | grep -q 'mShowingLockscreen=true'; then
        input keyevent 82
        sleep 1
    fi
}

app_focused() {
    dumpsys window windows | grep mCurrentFocus | grep -q $PKG
}

start_app() {
    log "reiniciando app: $1"
    am force-stop $PKG
    sleep 2
    monkey -p $PKG -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
    sleep $LAUNCH_WAIT
    # rotacao 1 ou 3 = retrato, ou seja, ainda nao esta em tela cheia
    case "$(rotation)" in
        1|3) input tap $FULLSCREEN_X $FULLSCREEN_Y; log "tela cheia acionada" ;;
    esac
    STARTED=$(date +%s)
    FROZEN=0
    LAST_HASH=""
}

is_night() {
    NOW=$(date +%H%M)
    if [[ "$NIGHT_START" > "$NIGHT_END" ]]; then
        [[ ! "$NOW" < "$NIGHT_START" || "$NOW" < "$NIGHT_END" ]]
    else
        [[ ! "$NOW" < "$NIGHT_START" && "$NOW" < "$NIGHT_END" ]]
    fi
}

# Mantem a CPU acordada com a tela apagada, senao o aparelho suspende,
# o sleep do loop para de contar e o fim do horario noturno nao e detectado.
wakelock_on()  { echo $WAKELOCK > /sys/power/wake_lock 2>/dev/null; }
wakelock_off() { echo $WAKELOCK > /sys/power/wake_unlock 2>/dev/null; }

lux() {
    # o Android desliga o sensor com a tela apagada ou com o brilho manual
    # (usado a noite), e o valor congela; desligar/ligar forca uma leitura nova
    echo 0 > $LUX_ENABLE
    echo 1 > $LUX_ENABLE
    sleep 1
    L=$(cat $LUX_FILE 2>/dev/null)
    echo ${L:-0}
}

# a noite o brilho automatico, com pouca luz, deixa a tela escura demais
brightness_night() {
    settings put system screen_brightness_mode 0
    settings put system screen_brightness $NIGHT_BRIGHTNESS
}
brightness_day() { settings put system screen_brightness_mode 1; }

screen_off() {
    log "$1"
    am force-stop $PKG
    screen_on && input keyevent 26
}

NIGHT=0
DARK_FOR=0
BRIGHT_N=0
LUX_LOG_N=0
INTERVAL=$CHECK_INTERVAL

wakelock_off   # solta wakelock de uma execucao anterior interrompida
log "watchdog iniciado (pid $$)"
sleep 5
STARTED=$(date +%s)
FROZEN=0
LAST_HASH=""
app_focused || start_app "app nao estava aberto"
is_night || brightness_day

while true; do
    sleep $INTERVAL

    if is_night; then
        INTERVAL=$NIGHT_CHECK
        L=$(lux)
        if [ $NIGHT -eq 0 ]; then
            NIGHT=1
            DARK_FOR=0
            BRIGHT_N=0
            wakelock_on
            brightness_night
            log "inicio do horario noturno (luz $L lux)"
        fi
        # registra a luz a cada 30 min, para ajustar LUX_ON se precisar
        LUX_LOG_N=$((LUX_LOG_N + 1))
        if [ $LUX_LOG_N -ge 360 ]; then
            LUX_LOG_N=0
            log "luz: $L lux"
        fi
        [ -n "$DEBUG" ] && log "dbg luz=$L escuro_ha=${DARK_FOR}s claro_n=$BRIGHT_N"
        if [ "$L" -ge $LUX_ON ]; then BRIGHT_N=$((BRIGHT_N + 1)); else BRIGHT_N=0; fi

        if screen_on; then
            if [ "$L" -ge $LUX_OFF ]; then
                DARK_FOR=0
            else
                DARK_FOR=$((DARK_FOR + NIGHT_CHECK))
            fi
            if [ $DARK_FOR -ge $NIGHT_OFF_DELAY ]; then
                screen_off "comodo escuro, apagando tela (luz $L lux)"
                DARK_FOR=0
            elif ! app_focused; then
                wake_screen
                start_app "tela acesa no horario noturno"
            fi
        else
            DARK_FOR=0
            # 2 leituras seguidas (10 s) para ignorar farol de carro, relampago etc.
            if [ $BRIGHT_N -ge 2 ]; then
                log "luz do comodo acesa ($L lux), acendendo tela"
                wake_screen
                start_app "luz acesa no horario noturno"
            fi
        fi
        continue
    fi

    if [ $NIGHT -eq 1 ]; then
        NIGHT=0
        INTERVAL=$CHECK_INTERVAL
        log "fim do horario noturno"
        wake_screen
        wakelock_off
        brightness_day
        start_app "fim do horario noturno"
        continue
    fi

    if ! screen_on; then
        log "tela apagada, acordando"
        wake_screen
    fi

    if ! app_focused; then
        start_app "app fora do primeiro plano"
        continue
    fi

    if [ $(( $(date +%s) - STARTED )) -ge $MAX_UPTIME ]; then
        start_app "reinicio preventivo"
        continue
    fi

    screencap $SHOT
    HASH=$(md5sum $SHOT | cut -d' ' -f1)
    rm -f $SHOT
    if [ "$HASH" = "$LAST_HASH" ]; then
        FROZEN=$((FROZEN + 1))
        log "imagem igual a anterior ($FROZEN/$FROZEN_LIMIT)"
        if [ $FROZEN -ge $FROZEN_LIMIT ]; then
            start_app "imagem congelada"
            continue
        fi
    else
        FROZEN=0
    fi
    LAST_HASH=$HASH
done
