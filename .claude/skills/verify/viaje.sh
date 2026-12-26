#!/bin/bash
# Viaje simulado con el motor real (sin --demo): comprueba que, con la app en segundo
# plano, llegan el pre-aviso y la alarma, y que el audio arranca.
#
#   viaje.sh <UDID> <carpeta-capturas>   hace el viaje (~30 s) y deja la alarma sonando
#   viaje.sh <UDID> restaurar            devuelve los datos que tenía la app
#
# La app debe estar instalada en ese simulador, y el simulador, encendido.
set -euo pipefail

UDID=${1:?Falta el UDID del simulador}
OUT=${2:?Falta la carpeta de capturas, o "restaurar"}
APP=dev.leovelasqez.despiertame
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

DIR="$(xcrun simctl get_app_container "$UDID" $APP data)/Library/Application Support/Despiertame"
STORE="$DIR/store.json"
BACKUP="$DIR/store.antes-de-verify.json"

cerrar() { xcrun simctl terminate "$UDID" $APP 2>/dev/null || true; }

if [ "$OUT" = restaurar ]; then
  [ -f "$BACKUP" ] || { echo "No hay copia que restaurar"; exit 1; }
  cerrar
  mv "$BACKUP" "$STORE"
  xcrun simctl location "$UDID" clear
  echo "Datos restaurados"
  exit 0
fi

mkdir -p "$OUT" "$DIR"
cerrar
# Si ya hay copia, es de un viaje sin restaurar: conservar la original.
if [ ! -f "$BACKUP" ]; then
  if [ -f "$STORE" ]; then cp "$STORE" "$BACKUP"
  else echo '{"alarms":[],"favorites":[],"history":[]}' > "$BACKUP"; fi
fi

# Destino con radio de 500 m y pre-aviso a 2 km. El viaje empieza 2,2 km al norte, a 100 m/s.
cat > "$STORE" <<'JSON'
{"alarms":[{"id":"00000000-0000-4000-8000-000000000001","name":"Destino de prueba",
"latitude":4.6560,"longitude":-74.1108,"radiusMeters":500,"preAlertEnabled":true,
"preAlertDistanceMeters":2000,"preAlertFired":false,"status":"armed",
"createdAt":"2026-01-01T00:00:00Z"}],"favorites":[],"history":[]}
JSON

xcrun simctl privacy "$UDID" grant location-always $APP
xcrun simctl location "$UDID" set 4.6758,-74.1108
xcrun simctl launch "$UDID" $APP >/dev/null
sleep 4
xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null # manda la app a segundo plano
sleep 1

estado() {
  python3 -c 'import json,sys
a=json.load(open(sys.argv[1]))["alarms"][0]
print(a["status"], a["preAlertFired"])' "$STORE" 2>/dev/null || echo "? ?"
}
captura() { xcrun simctl io "$UDID" screenshot "$OUT/$1.png" >/dev/null 2>&1; }

[ "$(estado)" = "armed False" ] || { echo "FALLO: antes de salir el estado es '$(estado)', no 'armed False'"; exit 1; }

desde=$(date '+%Y-%m-%d %H:%M:%S')
SECONDS=0
xcrun simctl location "$UDID" start --speed=100 --interval=1 4.6758,-74.1108 4.6560,-74.1108
preaviso=""; alarma=""
while [ $SECONDS -lt 35 ]; do
  read -r st pre <<<"$(estado)"
  if [ -z "$preaviso" ] && [ "$pre" = True ]; then preaviso=$SECONDS; sleep 1; captura 1-preaviso; fi
  if [ "$st" = ringing ]; then alarma=$SECONDS; sleep 2; captura 2-notificacion-alarma; break; fi
  sleep 0.5
done

fallo=0
if [ -n "$preaviso" ]; then echo "OK    pre-aviso a los ${preaviso}s (esperado: ~2)"; else echo "FALLO no hubo pre-aviso"; fallo=1; fi
if [ -n "$alarma" ]; then echo "OK    alarma a los ${alarma}s (esperado: ~15)"; else echo "FALLO la alarma no sonó en 35 s"; fallo=1; fi

audio=$(xcrun simctl spawn "$UDID" log show --start "$desde" --style compact \
  --predicate 'process == "Despiertame" AND eventMessage CONTAINS "client starting"' 2>/dev/null \
  | grep -c 'client starting' || true)
if [ "$audio" -gt 0 ]; then echo "OK    el audio de la alarma arrancó"; else echo "FALLO CoreAudio no registró ningún arranque"; fallo=1; fi

xcrun simctl launch "$UDID" $APP >/dev/null # vuelve al frente, sin reiniciarla
sleep 2
captura 3-pantalla-alarma
[ -n "$alarma" ] && echo "La alarma sigue sonando: detenla en la app."
echo "Capturas en $OUT. Para devolver los datos: $0 $UDID restaurar"
exit $fallo
