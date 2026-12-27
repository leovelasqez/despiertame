# Despiértame · alarma por distancia para iOS

App nativa (Swift + SwiftUI) que hace sonar una alarma cuando te acercas a un destino.
Pensada para dormir en el bus o en el carro sin pasarte de tu parada: eliges el lugar,
un radio, y la alarma suena aunque el iPhone esté bloqueado o con el interruptor en silencio.

- Sin servidores ni cuentas: todo se guarda en el iPhone.
- Sin dependencias externas: solo frameworks de Apple (CoreLocation, MapKit, AVFoundation, UserNotifications).
- Se compila e instala desde Xcode en un Mac. No hace falta cuenta Apple Developer de pago.

## Funcionalidades

- Destino por **pulsación larga en el mapa**, **búsqueda de dirección o lugar** (Apple Maps),
  **favoritos** e **historial de recientes**.
- **Radio configurable** por alarma (100 m a 5 km) con presets rápidos.
- **Pre-aviso** opcional al acercarte (1 a 5 km antes) con una notificación suave.
- **Varias alarmas encendidas a la vez** (varios destinos o paradas en un mismo viaje).
- **Suena en silencio y bloqueado**: el tono se reproduce como audio de la app en bucle hasta
  que la detengas, con vibración, y una notificación de respaldo con botón "Detener" que se
  repite cada 45 s. Se apaga sola tras 15 minutos para no agotar la batería.
- **Ahorro de batería adaptativo**: lejos del destino usa GPS de baja precisión; a menos de
  1 km, precisión máxima.
- **Respaldo por geovallado**: cada alarma registra una región en iOS; con el permiso
  "Siempre", el sistema puede relanzar la app si la hubiera cerrado.
- **Aviso de GPS perdido** si pasan más de 2 minutos sin ubicación con alarmas encendidas.
- Aviso si el volumen está bajo y si iOS cierra la app con alarmas encendidas.

## Instalar en tu iPhone

Necesitas un Mac con Xcode y un Apple ID (sirve el gratuito).

1. Genera y abre el proyecto (ver [Desarrollo](#desarrollo)).
2. En Xcode, añade tu Apple ID en **Settings → Accounts** y elige tu equipo en el target
   *Despiertame* → **Signing & Capabilities**.
3. Conecta el iPhone por USB, toca **Confiar** y activa **Ajustes → Privacidad y seguridad →
   Modo de desarrollador**.
4. Elige tu iPhone como destino y pulsa **Run** (⌘R). Si al abrirla dice "desarrollador no
   confiable": **Ajustes → General → VPN y gestión de dispositivos** → tu Apple ID → **Confiar**.

Al crear la primera alarma, acepta estos permisos:

- **Ubicación**: "Permitir mientras se usa la app", con **"Ubicación precisa"** activada. Cuando
  iOS pregunte después si quieres cambiar a **"Siempre"**, acéptalo: permite relanzar la app si
  el sistema la cerrara.
- **Notificaciones**: son el respaldo visible en la pantalla bloqueada y traen el botón
  "Detener alarma".

## Usarla en un viaje

1. Sube el **volumen multimedia** (el de música; el interruptor de silencio no afecta).
2. Crea la alarma: mantén pulsado el mapa sobre tu parada o búscala por nombre. Un radio de
   500 m a 1 km va bien en bus.
3. Bloquea el iPhone y duerme. **No cierres la app desde el selector de apps.** El indicador
   azul de ubicación es normal.
4. Cuando suene, toca **Detener alarma** en la app o en la notificación.

Si no sonó, comprueba que no cerraste la app, que la ubicación está en "Siempre" y precisa, que
el volumen multimedia está alto y que las notificaciones están permitidas. Puedes probar el
sonido en Ajustes → *Probar sonido de alarma*.

## Cómo funciona por dentro

```
Despiertame/
├── App/            Punto de entrada SwiftUI + AppDelegate (relanzamiento por región, cierre)
├── Models/         Alarm, SavedPlace, valores por defecto
├── Core/           AlarmEvaluator (lógica pura de disparo), AlarmEngine (orquestación),
│                   AlarmStore (persistencia JSON), StoreRecovery (rescate de un archivo
│                   dañado), GPSWatchdog (pérdida de señal), formatos de distancia y hora
├── Services/       LocationService, AlarmSoundPlayer, NotificationService, PlaceSearchService
├── Views/          Home, editor de alarma, búsqueda, favoritos, ajustes, pantalla de alarma
└── Resources/      Assets (icono), Sounds (alarm.wav, silence.wav)
DespiertameTests/   Pruebas unitarias (XCTest) de la lógica de disparo, persistencia y formato
DespiertameUITests/ Recorrido automático por la app en modo demostración, con capturas
```

Flujo de una alarma encendida:

1. `AlarmEngine.refreshMonitoring()` arranca `CLLocationManager` con
   `allowsBackgroundLocationUpdates` y el perfil de precisión que toque, registra la región
   de respaldo y pone la sesión de audio en modo "viva" (silencio en bucle, mezclado con
   otras apps, para que iOS permita arrancar el sonido en segundo plano).
2. Cada ubicación pasa por `AlarmEvaluator.evaluate`, que calcula una distancia *efectiva*:
   distancia real, menos la imprecisión GPS (acotada a 150 m), menos una anticipación por
   velocidad (5 s de trayecto, máx. 200 m). Es deliberadamente optimista: mejor despertar unos
   metros antes que pasarse.
3. Al entrar en el radio (o si iOS notifica la entrada en la región), la alarma pasa a
   `ringing`: audio en bucle a volumen máximo sin mezcla (pausa tu música), vibración,
   notificación con acción "Detener" y pantalla roja a tamaño completo, en una ventana propia
   por encima de cualquier hoja abierta. Si el audio no puede empezar (una llamada, por
   ejemplo), se reintenta cada 3 segundos.
4. Al detenerla, se apaga; si quedan otras alarmas encendidas, se vuelve al modo "viva". Si
   nadie la detiene en 15 minutos se apaga sola, y queda un aviso con la hora a la que sonó.

Si `store.json` no se puede leer entero, la app rescata cada elemento por separado, avisa y
guarda el original como `store-danado-<fecha>.json` en la misma carpeta.

## Desarrollo

El proyecto Xcode no se versiona: se genera con [XcodeGen](https://github.com/yonaskolb/XcodeGen)
a partir de `project.yml`.

```bash
brew install xcodegen
xcodegen generate
open Despiertame.xcodeproj

# Regenerar sonidos e icono (solo Python 3, sin dependencias)
python3 scripts/generate_assets.py
```

Para ver la app en el simulador con datos de ejemplo y sin pedir permisos, arráncala con el
argumento `--demo`; con `--demo --demo-ringing` abre directamente la alarma sonando y con
`--demo --demo-ringing-in=6` salta a los 6 segundos. Los datos de ejemplo van en un archivo
temporal aparte: tus alarmas no se tocan. El esquema `DespiertameDemo` recorre la app en ese
modo y guarda capturas de cada pantalla.

CI (`.github/workflows/build.yml`), en cada push a `main` y en cada pull request:

- **Pruebas unitarias** en simulador iPhone 17 (`xcodebuild test`).
- **Recorrido por la app** con UI tests; las capturas quedan como artefacto de la ejecución.

Ajustes relevantes: iOS 18.0 mínimo, Swift 5 con concurrencia mínima, solo iPhone, orientación
vertical, `UIBackgroundModes = location + audio`.

## Limitaciones conocidas

- **Firma de 7 días** con Apple ID gratuito (limitación de Apple, no de la app). Cuando caduca,
  vuelve a instalarla desde Xcode; tus alarmas y favoritos se conservan.
- **No cierres la app** desde el selector de apps con alarmas encendidas: iOS detiene la
  vigilancia. Bloquear la pantalla o usar otras apps es seguro. Con el permiso "Siempre", el
  geovallado puede relanzarla al llegar, pero en ese caso solo llegará la notificación
  (iOS no permite arrancar audio desde una app cerrada).
- **Sin señal GPS** (túneles, bus con vidrios muy tintados en el fondo) la alarma puede
  retrasarse; la app te avisa a los 2 minutos sin ubicación. Si solo estás parado no avisa:
  antes pide una posición a iOS para comprobar que hay señal.
- No usa *Critical Alerts* (requiere un permiso especial de Apple): por eso el sonido va por
  la sesión de audio y no por la notificación. Usa el volumen multimedia, no el de timbre.
- El **modo Bajo consumo** de iOS puede reducir la frecuencia de ubicaciones.
- Hasta **20 alarmas** con región de respaldo simultáneas (límite de iOS); las demás funcionan
  solo con las actualizaciones continuas.

## Privacidad

La ubicación se procesa únicamente en el dispositivo. La única salida a internet son las
búsquedas de lugares y la geocodificación inversa, que van a Apple Maps a través de MapKit.
