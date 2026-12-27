# Caraoke

Letra sincronizada de lo que suena en Spotify, en una tarjeta (Live Activity) visible en CarPlay y en la pantalla bloqueada. Proyecto personal.

Necesitas: iPhone con iOS 26 o posterior, Spotify Premium, una cuenta de GitHub y una PC con Windows (o una Mac) para instalar.

## 1. Registrar la app en Spotify
1. Entra a https://developer.spotify.com/dashboard y crea una app con **Web API**.
2. En Redirect URIs agrega exactamente `letrascar://callback`.
3. Copia el **Client ID**. No uses ni compartas el Client Secret.
4. Si Spotify te niega el acceso (403), agrega tu correo en User Management.

## 2. Compilar en GitHub
1. Crea un repositorio **público**, donde las Mac estándar de GitHub son gratis. El código no contiene claves.
2. Sube el contenido de esta carpeta a la rama `main`, incluida `.github`.
   Si `.github` no se sube, usa Add file > Create new file, escribe `.github/workflows/build.yml` y pega el contenido.
3. Abre **Actions > Compilar IPA** y espera a que termine.
4. Descarga **Caraoke** en Artifacts y descomprímelo: dentro está `Caraoke.ipa`.

Si falla, copia el resumen de errores de esa misma página.

## 3. Instalar en el iPhone
1. Instala Sideloadly desde https://sideloadly.io (en Windows pide las versiones web de iTunes e iCloud).
2. Conecta el iPhone por USB, arrastra `Caraoke.ipa` y firma con tu Apple ID.
   No actives la opción de quitar extensiones: la tarjeta de CarPlay es una extensión.
3. En el iPhone: Ajustes > General > VPN y gestión de dispositivos > confía en tu Apple ID.
4. Activa Ajustes > Privacidad y seguridad > Modo de desarrollador.

Con un Apple ID gratuito la app caduca a los 7 días y hay que volver a firmarla.

## 4. Usar
1. Abre Caraoke, pega el Client ID y conecta Spotify.
2. Reproduce una canción, toca **Iniciar letras** y permite la ubicación **Al usar la app**. Sin ella, iOS congela la tarjeta. No se guarda ni se envía.
   Activa también Ajustes > Caraoke > Actividades en vivo > **Actualizaciones más frecuentes**.
3. Prueba primero con el iPhone bloqueado y después en CarPlay, con el coche estacionado.
4. Corrige el desfase en Ajustes > Adelanto.

Para automatizarlo: Atajos > Automatización > CarPlay > Se conecta > **Iniciar letras**. Para esto cambia la ubicación a **Siempre** en Ajustes > Caraoke. Si iOS no lo permite en segundo plano, inicia desde la app.

### Cambios al instante
La app puede recibir avisos de la app de Spotify del iPhone, en vez de consultar cada 5 segundos:
1. En https://developer.spotify.com/dashboard, edita tu app, marca **iOS SDK** y agrega el **Bundle ID** que aparece en Ajustes de Caraoke. Sideloadly puede cambiarlo al firmar, por eso conviene copiarlo de ahí.
2. En Ajustes de Caraoke toca **Dar permiso en Spotify**.
3. Reproduce música en el iPhone y toca **Conectar con Spotify**. Se abre Spotify un momento y vuelve a Caraoke; debe decir **Conectado**. Hay que repetirlo cuando Spotify se reinicia.

Ya conectada, la app sigue los cambios sin internet si las canciones están descargadas en Spotify y sus letras en Caraoke.

Si la conexión se corta o suena en otro dispositivo, la app vuelve a consultar cada 5 segundos.

### Biblioteca
En la pestaña **Biblioteca** ves tus Me gusta y tus playlists con cuántas letras tienes de cada una. Toca una canción para leer su letra sin reproducirla. **Letras descargadas** reúne todas, funciona sin conexión y busca por título, artista o frase. Desliza hacia abajo para actualizar las listas.

Para descargar por adelantado, abre una lista y toca **Descargar las que faltan**. La primera vez Spotify te pedirá permiso para leer tu biblioteca. Deja la app abierta; si se interrumpe, al repetir continúa donde quedó.

Con Wi-Fi, cada canción que suena actualiza su letra. Con datos se usa la guardada y solo se descarga si falta.

## Límites
- Sin los avisos de Spotify, los cambios de canción, pausas y saltos pueden tardar unos 5 segundos en reflejarse.
- Solo se descargan por adelantado tus Me gusta y tus propias playlists; Spotify no comparte las canciones de las ajenas.
- No todas las canciones tienen letra sincronizada.
- Una llamada o iOS pueden suspender la app; ábrela para reanudar.
- Reproduce silencio y usa ubicación de baja precisión para seguir activa, así que gasta batería y no serviría para la App Store.
- La política de Spotify prohíbe integrar su contenido con letras de otros servicios; podrían revocar el acceso.
- Al conducir, que la lea el copiloto.
