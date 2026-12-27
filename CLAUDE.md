# LetrasCar: contexto para Claude Code

App personal de iOS (SwiftUI, iOS 26+) que muestra la letra sincronizada de lo que suena en Spotify en una Live Activity, visible en la pantalla bloqueada y en CarPlay. Responde en español.

## Entorno
- El usuario trabaja en Windows, sin Mac. **No se puede compilar en local**: se compila en GitHub Actions.
- Repositorio: `AdrianLZD/caraoke` (público), rama `main`. Cada push a `main` compila.
- El workflow `.github/workflows/build.yml` genera el proyecto con XcodeGen, prueba `LRC.swift` y publica el artifact `LetrasCar` con un `.ipa` sin firmar.
- Usa `macos-26-intel`: las Mac arm64 de GitHub (`macos-26`) están saturadas y se quedan en cola.
- El usuario instala el `.ipa` con Sideloadly. Contraseña de Apple, código 2FA, sesión de Spotify y pruebas en el iPhone las hace él. Nunca pidas esas credenciales.

## Ciclo de trabajo
1. Editar, commit y push (pide confirmación antes del push).
2. `gh run watch` y, si falla, `gh run view --log-failed`.
3. `gh run download -n LetrasCar` y decirle dónde quedó el `.ipa`.

## Decisiones ya tomadas
- **No es una app CarPlay nativa.** Apple exige un entitlement por categoría y prohíbe letras en apps de audio. Se usa Live Activity con `.supplementalActivityFamilies([.small])`, que no lo necesita.
- Letras: LRCLIB directo; servidor Lyrica opcional como respaldo.
- Spotify: Web API con PKCE, sin Client Secret. Requiere Premium. Redirect `letrascar://callback`. El Client ID se escribe en la app; no lo pongas en el repo.
- La política de Spotify prohíbe integrar su contenido con letras de otros servicios. El usuario conoce el riesgo.
- Swift en modo de lenguaje 5. `*.xcodeproj` se genera; edita `project.yml`.

## Archivos
- `App/SyncEngine.swift`: consulta a Spotify, reloj local y envío a la tarjeta.
- `App/SilentAudio.swift`, `App/LocationKeepAlive.swift`: mantienen viva la app en segundo plano.
- `App/LyricsService.swift`, `App/LRC.swift`: búsqueda, caché y lectura de letras.
- `Widget/LyricsLiveActivity.swift`: diseño de la tarjeta.

## Estado actual
- La primera versión compiló, se instaló y la app funciona en el iPhone.
- **Problema abierto:** la Live Activity avanzaba bien un momento y luego se congelaba.
- Causa probable, sin confirmar: iOS no deja actualizar Live Activities a apps que siguen vivas solo por audio.
- Corrección escrita, **sin compilar ni probar**: sesión de ubicación de baja precisión y máximo una actualización por segundo.
- También debe estar activo Ajustes > Letras > Actividades en vivo > Actualizaciones más frecuentes.

## Si se vuelve a congelar
Preguntar cuánto tardó, si decía "Letras en pausa" (la app murió; `staleDate` de 90 s) o se quedó en una línea (iOS descarta actualizaciones), y si al abrir la app la letra iba en el punto correcto.
Siguiente opción: un widget con la línea de tiempo completa de la canción, que avanza aunque la app se suspenda.

## Pendiente
- Verificar el diseño pequeño en CarPlay real y ajustar el adelanto por Bluetooth.
- Probar el atajo al conectar CarPlay; necesita ubicación en "Siempre".
