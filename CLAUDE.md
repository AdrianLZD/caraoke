# LetrasCar: contexto para Claude Code

App personal de iOS (SwiftUI, iOS 26+) que muestra la letra sincronizada de lo que suena en Spotify en una Live Activity, visible en la pantalla bloqueada y en CarPlay. Responde en español.

## Entorno
- El usuario trabaja en Windows, sin Mac. **No se puede compilar en local**: se compila en GitHub Actions.
- Repositorio: `AdrianLZD/caraoke` (público), rama `main`. Cada push a `main` compila.
- El workflow `.github/workflows/build.yml` genera el proyecto con XcodeGen, prueba `LRC.swift` y publica el artifact `Caraoke` con `Caraoke.ipa` sin firmar.
- Usa `macos-26-intel`: las Mac arm64 de GitHub (`macos-26`) están saturadas y se quedan en cola.
- El usuario instala el `.ipa` con Sideloadly. Contraseña de Apple, código 2FA, sesión de Spotify y pruebas en el iPhone las hace él. Nunca pidas esas credenciales.

## Ciclo de trabajo
1. Editar, commit y push (pide confirmación antes del push).
2. `gh run watch` y, si falla, `gh run view --log-failed`.
3. `gh run download -n Caraoke` y decirle dónde quedó el `.ipa`.

## Decisiones ya tomadas
- **No es una app CarPlay nativa.** Apple exige un entitlement por categoría y prohíbe letras en apps de audio. Se usa Live Activity con `.supplementalActivityFamilies([.small])`, que no lo necesita.
- Letras: LRCLIB directo; servidor Lyrica opcional como respaldo.
- Spotify: Web API con PKCE, sin Client Secret. Requiere Premium. Redirect `letrascar://callback`. El Client ID se escribe en la app; no lo pongas en el repo.
- La política de Spotify prohíbe integrar su contenido con letras de otros servicios. El usuario conoce el riesgo.
- El compilado y el nombre visible son Caraoke, pero el target y el bundle ID siguen siendo LetrasCar: cambiarlos instalaría otra app y perdería la sesión y las letras.
- Cambios al instante: SDK de Spotify (App Remote) con el permiso `app-remote-control`. `connect()` solo funciona después de saltar a Spotify con `authorizeAndPlayURI` (error -1000 / -2000 si no), y otra vez cada que Spotify se reinicia. Con avisos, la Web API se consulta cada 30 s; sin ellos, cada 5 s. Sin internet también se intenta reconectar y se acepta el primer estado que llegue.
- Con Wi-Fi se muestra la letra guardada y se actualiza por detrás; con datos solo se descarga si falta. "Sin letra" se recuerda un día.
- LRCLIB limita a unas 90 peticiones por minuto y exige respetar `Retry-After`; la predescarga va en serie, cada 0.8 s.
- Swift en modo de lenguaje 5. `*.xcodeproj` se genera; edita `project.yml`.

## Archivos
- `App/SyncEngine.swift`: consulta a Spotify, reloj local y envío a la tarjeta.
- `App/SpotifyEvents.swift`: avisos de la app de Spotify, con reintentos y datos de diagnóstico para Ajustes.
- `App/SilentAudio.swift`, `App/LocationKeepAlive.swift`: mantienen viva la app en segundo plano.
- `App/LyricsService.swift`, `App/LRC.swift`: búsqueda y lectura de letras.
- `App/LyricsStore.swift`, `App/Connection.swift`: letras guardadas y regla de Wi-Fi/datos.
- `App/LyricsDownloader.swift`: predescarga y estado de cada canción (con letra, sin letra o pendiente).
- `App/Library.swift`: playlists y canciones guardadas en el iPhone; usa `snapshot_id` para no repetir consultas.
- `App/LibraryView.swift`, `App/SavedLyricsView.swift`, `App/LyricsReaderView.swift`, `App/CoverView.swift`: pestaña Biblioteca.
- `App/LyricsSearch.swift`: búsqueda por título, artista o frase.
- `Widget/LyricsLiveActivity.swift`: diseño de la tarjeta.

## Estado actual
- La primera versión compiló, se instaló y la app funciona en el iPhone.
- La Live Activity se congelaba en segundo plano. Se corrigió con una sesión de ubicación de baja precisión y máximo una actualización por segundo; el usuario confirmó que funciona (27-dic-2026).
- El usuario confirmó también la predescarga de letras. La pestaña Biblioteca está sin probar en el iPhone.
- Los avisos de Spotify funcionan en el iPhone con pantalla bloqueada (14 avisos, 0 cortes) y en modo avión; el usuario lo confirmó (27-dic-2026). El SDK se queda.
- También debe estar activo Ajustes > Caraoke > Actividades en vivo > Actualizaciones más frecuentes.

## Si se vuelve a congelar
Preguntar cuánto tardó, si decía "Letras en pausa" (la app murió; `staleDate` de 90 s) o se quedó en una línea (iOS descarta actualizaciones), y si al abrir la app la letra iba en el punto correcto.
Siguiente opción: un widget con la línea de tiempo completa de la canción, que avanza aunque la app se suspenda.

## Pendiente
- Comprobar si la conexión con Spotify pasa de una hora, si acepta el token PKCE al reconectar y si se recupera de un corte sin internet.
- Verificar el diseño pequeño en CarPlay real y ajustar el adelanto por Bluetooth.
- Probar el atajo al conectar CarPlay; necesita ubicación en "Siempre".
