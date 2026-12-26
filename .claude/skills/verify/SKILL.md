---
name: verify
description: "Comprueba un cambio en Despiértame ejecutando la app en el simulador de iOS, simulando el viaje hasta que suena la alarma e intentando romperla. Úsala antes de dar por terminado cualquier cambio en lo que hace o muestra la app (Despiertame/, project.yml); no hace falta si solo cambian docs o tests."
user-invocable: true
---

Ejecuta todo desde la raíz del repositorio. Si `xcodebuild` o `simctl` no aparecen, antepón
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

`--demo` no usa GPS, geovallas, permisos ni notificaciones: sirve para ver pantallas, pero
no demuestra que la alarma suene. Eso solo lo prueba el viaje (paso 3).

1. **Compila y abre la app.** Abre el panel del simulador (`attach`). Si cambió `project.yml` o
   hay archivos nuevos o borrados, ejecuta `xcodegen generate`. Compila el esquema `Despiertame`,
   instala con `launch` y mira la pantalla.

2. **Tests**, los dos a la vez, en segundo plano y en dos simuladores apagados distintos del que
   usas (`xcrun simctl list devices available`). La demo borra los datos de la app en el suyo.

   ```bash
   xcodebuild test -project Despiertame.xcodeproj -scheme Despiertame -destination 'id=<UDID-A>' -derivedDataPath build/unit CODE_SIGNING_ALLOWED=NO
   TEST_RUNNER_SCREENSHOT_DIR=<carpeta> xcodebuild test -project Despiertame.xcodeproj -scheme DespiertameDemo -destination 'id=<UDID-B>' -derivedDataPath build/ui CODE_SIGNING_ALLOWED=NO
   ```

   Mira las capturas de la demo, no solo el resultado. Espera a que acaben antes del paso 3:
   con el Mac cargado la app tarda en arrancar y los tiempos engañan.

3. **Viaje con el motor real**, si el cambio puede afectar a la alarma, la ubicación, el sonido,
   las notificaciones o los datos guardados:

   ```bash
   .claude/skills/verify/viaje.sh <UDID> <carpeta-capturas>
   ```

   Pone un destino de prueba, manda la app a segundo plano, la acerca y comprueba pre-aviso,
   alarma y audio. Mira las tres capturas. Si faltan las notificaciones en un simulador nuevo,
   enciende una alarma a mano, acepta el permiso y repite. Detén la alarma en la app y ejecuta
   `viaje.sh <UDID> restaurar` para devolver los datos que había.

4. **Usa tu cambio en la app e intenta romperlo.** Elige lo que le afecte:
   - cerrar la app (`simctl terminate`) mientras vigila o mientras suena, y volver a abrirla;
   - encender una alarma estando ya dentro del radio;
   - dos alarmas sonando a la vez, y detenerlas;
   - nombre vacío o larguísimo, radio de 100 m y de 5 km, pre-aviso menor que el radio;
   - ubicación denegada: `simctl privacy <UDID> revoke location dev.leovelasqez.despiertame`;
   - sin GPS más de 2 minutos con una alarma encendida: `simctl location <UDID> clear`;
   - modo oscuro y texto enorme: `simctl ui <UDID> appearance dark`,
     `simctl ui <UDID> content_size accessibility-extra-extra-extra-large`.

   Al acabar, deja el simulador como estaba (permisos, apariencia, tamaño de texto, datos).

5. **Cuenta qué ejecutaste y qué viste**, con capturas. Si algo no compiló, no arrancó o falló,
   pega el error. Di también qué no se puede comprobar aquí: el simulador no reproduce la pantalla
   bloqueada real, el interruptor de silencio, la batería ni que iOS cierre la app; eso
   requiere un iPhone.
