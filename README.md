# Asistente

Asistente de voz para macOS que sustituye a Siri y funciona **en local**: escucha, entiende, actúa y contesta hablando sin enviar tu voz ni tus peticiones a ningún servidor.

Vive en la barra de menús. Mantienes pulsada la tecla 🎤 del teclado, hablas, sueltas y te responde en voz alta. También puedes **escribirle** (⌃⌥Espacio; contesta por escrito) o activar **«Oye, asistente»** en los ajustes. Las teclas se cambian en el menú → **Ajustes…**

## Qué sabe hacer

- **Responder preguntas**: las de saber («¿cuándo se aprobó…?») las contesta Qwen3 8B en el Mac, con MLX, tras leer varios artículos de la Wikipedia y titulares; para ello se envían las palabras de la búsqueda a Wikipedia y Google Noticias (y a la búsqueda de iTunes si preguntas quién canta algo). Los nombres y cifras que no salen en las fuentes se vuelven a buscar y, si no aparecen, se quitan o te avisa. Si le dices que se equivoca, vuelve a buscar. «Búscalo por internet» abre en Brave lo último que preguntaste. El resto lo lleva el modelo de Apple Intelligence.
- **Abrir apps** por su nombre en castellano («abre la Calculadora», «abre Ajustes del Sistema»).
- **Música**: reproducir, pausar, pasar canción y decir qué suena (Música y Spotify). Busca y pone lo que pidas de tu biblioteca de Música; en Spotify busca en todo su catálogo, sin claves.
- **Volumen** del Mac.
- **Recordatorios y calendario**: crear recordatorios con aviso, crear eventos y consultar la agenda de un día.
- **Atajos**: ejecutar cualquier atajo de la app Atajos por su nombre.
- **Temporizadores** que avisan en voz alta («¿cuánto queda?», «cancela el temporizador»). Se pierden si cierras la app.
- **Cambiar lo que hay**: «borra el recordatorio del pan», «mueve la cita del dentista al viernes a las cinco». Siempre pide confirmación antes.
- **Texto seleccionado**: «resume esto», «tradúcelo al inglés», «corrige este texto»; después, «cópialo» o «sustitúyelo».
- **El Mac**: modo oscuro, brillo, wifi, bloquear la pantalla, cerrar apps, colocar ventanas, batería, espacio libre y qué está gastando procesador. macOS no deja cambiar Bluetooth ni No molestar: abre su ajuste.
- **Archivos**: «abre el PDF que descargué ayer», «busca el archivo presupuesto».
- **El día a día**: «buenos días» (tiempo, agenda y recordatorios), titulares, «¿cuánto tardo en llegar a…?», «apunta que…» en Notas y correo sin leer de Mail.
- **Spotify**: «pon mis me gusta», «pon mi lista de rock».
- **Memoria**: «recuerda que soy celíaco», «¿qué sabes de mí?», «olvida que…». Se guarda en `~/Library/Application Support/Asistente/memoria.json`.
- **Varias cosas a la vez**: «pon música, baja el brillo y avísame en 25 minutos».
- **El tiempo**, ahora y a quince días, con [Open-Meteo](https://open-meteo.com) (sin clave). Usa tu ubicación; sin ella, la ciudad del menú.
  Lo contesta la app directamente, sin modelo.
- **Sitios cerca** («una farmacia por aquí») con los mapas de Apple.
- **Buscar en internet** (noticias, resultados…) con titulares y Wikipedia, o con la API de Brave Search si pones una clave, y **abrir webs**.
- **Buscar en Brave sin claves**: «búscame en Brave quién ganó el Mundial» abre la búsqueda, lee la página por Accesibilidad y te la resume. Solo cuando lo pides así; si Brave muestra un captcha, lo resuelves tú.
- **Mensajes de WhatsApp e iMessage** a tus contactos, siempre con confirmación por voz antes de enviar («¿Envío a Laura por WhatsApp: "llego en diez minutos"?» → «sí»).

Habla con una **voz neuronal en castellano** generada en el propio Mac (Pocket TTS de Kyutai; hay ocho voces para elegir en el menú); mientras se descarga la primera vez, o si falla, usa la voz de Apple.

Al activarse, **el notch se despliega**: ves tu frase escrita según la dices, unas ondas que siguen la voz y la respuesta en texto mientras la lee. Se recoge sola unos segundos después (no mientras tengas el ratón encima); un clic la calla y la cierra. En pantallas sin notch baja del borde superior.

Mientras le hablas pausa la música y la reanuda cuando termina de contestar.

## Cómo funciona

```
Tecla 🎤 (remapeada a F13)
   │
   ▼
Transcriptor ── SpeechAnalyzer (es-ES, en el Neural Engine)
   │
   ▼
Cerebro ──┬── Foundation Models (Apple) ── por defecto: rápido y ya instalado
          └── Qwen3 8B 4-bit (MLX) ──────── preguntas complejas o si Apple falla
   │              (los dos comparten las mismas herramientas)
   ▼
Herramientas ── apps, música, volumen, EventKit, Atajos, temporizador, mensajes
   │
   ▼
Voz ── AVSpeechSynthesizer
```

Los dos modelos se usan a través de la misma `LanguageModelSession` gracias al adaptador `MLXFoundationModels` de [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm), así que las herramientas se escriben una sola vez.

Una pregunta va al modelo grande cuando es larga o pide razonar o redactar («explícame…», «compara…», «redacta…», «piensa a fondo…»). El modelo grande se descarga en segundo plano la primera vez (~4,3 GB en `~/.cache/huggingface`) y se saca de memoria tras 15 minutos sin usarlo.

| Fichero | Qué hace |
|---|---|
| `AsistenteApp.swift` | Menú de la barra de menús |
| `AppState.swift` | Flujo completo: escuchar → transcribir → pensar → hablar |
| `Trancriptor.swift` | Voz a texto con SpeechAnalyzer |
| `Microfono.swift` | Fija el micrófono integrado (evita que los AirPods pasen a modo llamada) |
| `Cerebro.swift` | Elige modelo, instrucciones y sesiones de conversación |
| `Herramientas.swift` | Las acciones que puede hacer el modelo y el freno contra bucles |
| `Ordenes.swift` | Lo que se entiende por código, sin modelo: confirmaciones, temporizadores, memoria y extensiones |
| `Mac.swift` | Aspecto, brillo, wifi, ventanas, archivos y estado del Mac |
| `Seleccion.swift` | Trabajar con el texto seleccionado (modelo sin herramientas) |
| `Resumen.swift` | Resumen del día, noticias, rutas, notas y correo |
| `AgendaOrdenes.swift` | Consultar, mover y borrar eventos y recordatorios |
| `Activacion.swift` | «Oye, asistente» |
| `Ajustes.swift` | Ventana de ajustes |
| `Calculos.swift` | Cuentas, unidades, la hora en otras ciudades y días que faltan, sin modelo |
| `Conversacion.swift` | Micro abierto mientras contesta y unos segundos después, sin oírse a sí mismo |
| `Recomendaciones.swift` | Películas, series, libros y juegos: una lista editable, porque los modelos se inventan títulos |
| `Lectura.swift` | Pasa a palabras cifras, unidades y abreviaturas, y quita los signos que la voz no sabe leer |
| `Saber.swift` | Reconoce preguntas de saber, quejas y «búscalo», y elige qué frases de cada fuente valen |
| `BraveVentana.swift` | Buscar en Brave y leer los resultados sin claves |
| `Mensajes.swift` | WhatsApp e iMessage con confirmación |
| `Musica.swift` | Control de Música y Spotify por AppleScript |
| `Spotify.swift` | Búsqueda en la API de Spotify (opcional) y credenciales en el Llavero |
| `SpotifyVentana.swift` | Buscar en la app de Spotify sin claves |
| `Voz.swift` | Texto a voz |
| `Tiempo.swift` | Previsión del tiempo |
| `Ubicacion.swift` | Dónde está el Mac y sitios cercanos |
| `Registro.swift` | Registro en `~/Library/Logs/Asistente` (menú → **Ver registro**) |
| `Isla.swift` | Ventana que sale del notch: cuándo se abre, dónde y los clics |
| `VistaIsla.swift` | Dibujo y animación de la isla |
| `Medidor.swift` | Volumen del micro y de la voz para mover las ondas |
| `Sistema.swift` | Instancia única, remapeo de la tecla 🎤 y abrir al iniciar sesión |

## Requisitos

- Mac con Apple Silicon y **macOS 27** o posterior.
- **Apple Intelligence** activado y en castellano.
- **Xcode 27** con el componente Metal Toolchain (lo necesita MLX).
- Unos 5 GB libres para el modelo grande.

## Instalación

1. Clona el repositorio y abre `Asistente.xcodeproj`.
2. Instala el Metal Toolchain si no lo tienes:
   ```sh
   xcodebuild -downloadComponent MetalToolchain
   ```
3. En **Signing & Capabilities**, elige tu equipo de desarrollo.
4. Al compilar, Xcode pedirá permiso para las macros de `mlx-swift-lm`: pulsa **Trust & Enable**.
5. Ejecuta con ⌘R. El icono aparece en la barra de menús.

La primera vez macOS pedirá los permisos que hagan falta según lo que uses: micrófono, reconocimiento de voz, ubicación, Calendario, Recordatorios, Contactos, control de Música/Spotify/Mensajes y Accesibilidad (para pulsar «Enviar» en WhatsApp y leer los resultados de Spotify).

Para que la voz suene natural, descarga una voz española «mejorada» o «premium» en **Ajustes del Sistema → Accesibilidad → Contenido leído → Voz del sistema → Gestionar voces**.

### La tecla 🎤

Al arrancar, la app remapea la tecla de dictado (🎤) a **F13** con `hidutil`, y el atajo de escuchar es F13. Activa **Abrir al iniciar sesión** en el menú para que el remapeo sobreviva a los reinicios.

### El ID de equipo y git

El repositorio guarda el ID de equipo vacío. Si quieres conservar el tuyo en local sin subirlo, el `.gitattributes` usa un filtro llamado `equipo`:

```sh
git config equipo.id TU_ID_DE_EQUIPO
git config filter.equipo.clean "sed -E 's/\"DEVELOPMENT_TEAM\": \"[A-Z0-9]*\"/\"DEVELOPMENT_TEAM\": \"\"/'"
git config filter.equipo.smudge "sed -E \"s/\\\"DEVELOPMENT_TEAM\\\": \\\"\\\"/\\\"DEVELOPMENT_TEAM\\\": \\\"\$(git config equipo.id)\\\"/\""
```

### Spotify (opcional)

No hace falta configurar nada: el asistente abre la búsqueda en la app de Spotify, lee los resultados con el permiso de **Accesibilidad** y reproduce el que toca. Si Spotify cambia su ventana y deja de encontrarlos, quien tenga Premium puede usar la API con sus propias claves:

1. Crea una app en [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) con la Web API marcada (la Redirect URI puede ser `http://127.0.0.1:8888/callback`; no se usa).
2. En el menú del asistente, pulsa **Claves de Spotify…** y pega el Client ID y el Client Secret. Se guardan en el Llavero del Mac.

### Búsqueda web (opcional)

Para buscar en internet hace falta una clave de la [API de Brave Search](https://api-dashboard.search.brave.com) (tiene plan gratuito). Pégala en el menú, en **Configurar búsqueda web…**; se guarda en el Llavero. Sin clave usa titulares recientes de Google Noticias y la Wikipedia.

### Extensiones

Añade órdenes propias sin tocar el código: menú → **Extensiones…** abre la carpeta. Cada orden es un `.json` con las frases que la activan y lo que hace:

```json
{"frases": ["modo estudio"], "atajo": "Modo estudio"}
{"frases": ["abre el aula virtual"], "abrir": "https://ejemplo.org"}
{"frases": ["haz la copia"], "script": "copia.sh"}
```

Los scripts tienen que estar en esa misma carpeta, y se dice en voz alta lo que impriman. Se ejecutan con tus permisos: pon solo los que conozcas. Con un atajo puedes manejar también la casa (Casa/HomeKit) o los modos de concentración.

### «Oye, asistente»

Desactivado por defecto porque deja el micrófono abierto. Todo se procesa en el Mac: solo se transcribe cuando hay sonido, y lo que se oye antes de la palabra no se guarda ni se registra.

En Ajustes puedes ponerle nombre («oye, Delamain»); también de voz: «te vas a llamar…». El transcriptor rompe los nombres raros, así que se comparan por parecido, y con «Enséñale a reconocerlo» guarda cómo le suena dicho por ti.

### Voz neuronal

La primera vez que arranca descarga el modelo `spanish_24l` de [kyutai/pocket-tts-without-voice-cloning](https://huggingface.co/kyutai/pocket-tts-without-voice-cloning) (~650 MB, a `~/Library/Application Support/Asistente/voz-es`) y lo adapta a mlx-audio-swift. Compílala en **Release** para el uso diario: en Debug MLX genera la voz unas 2-3 veces más despacio y tarda más en empezar a hablar.

## Probar sin micrófono

Puedes lanzar una pregunta al arrancar y ver todo el flujo en la consola:

```sh
Asistente.app/Contents/MacOS/Asistente --preguntar "¿Cuál es la capital de Australia?"
```

Para probar respuestas sin voz ni micro y sin cerrar la copia abierta, `--contestar "pregunta" "otra"`.

Para comparar voces, `--probar-voces <carpeta con .safetensors> <carpeta de salida>` graba la misma frase con cada una.

Para ver solo la animación del notch, sin sonido ni modelos y sin cerrar la copia que tengas abierta, usa `--demo-isla`.

## Diagnóstico

- **«Esto ha ido mal…»** (menú, o de voz: «eso ha estado mal, era el 47») guarda la última respuesta con sus fuentes, su registro y su audio en `~/Library/Application Support/Asistente/Diagnostico/fallos`.
- **Guardar el audio** (Ajustes, apagado por defecto): lo que oye en cada petición, corte o ruido ignorado. Solo en el Mac, siete días.
- **Batería**: `Asistente.app/Contents/MacOS/Asistente --bateria Pruebas/bateria.json` repasa lo que alguna vez ha fallado; `--rapida`, solo lo que decide el código; `--solo "texto"`, unas pocas. Las herramientas no se ejecutan, solo se apuntan, pero las órdenes que resuelve el código (volumen, ventanas…) sí: no las pongas. Si existe `Diagnostico/bateria.json`, se pasa también: ahí van tus audios y lo que no quieras publicar.

## Lecciones aprendidas

- **Las instrucciones importan mucho con el modelo de Apple.** Con «usa la herramienta adecuada y confirma lo que has hecho» contestaba «hecho» sin llamar a nada. Con «llama SIEMPRE primero a la herramienta» y «si es una pregunta, contesta tú sin herramientas» acierta.
- **El modelo pequeño puede entrar en bucle** llamando herramientas sin fin. `Turno` limita las llamadas por petición y corta la respuesta si insiste.
- **Una herramienta con demasiadas opciones confunde al modelo pequeño.** Con buscar, pausar y «qué suena» juntas en una sola, perdía la canción pedida; separadas en `ponerMusica` y `controlarMusica` acierta. «¿Qué está sonando?» se contesta sin modelo.
- **El modelo dice que ha enviado un mensaje cuando solo lo ha preparado**, así que la pregunta de confirmación la redacta la app, no el modelo.
- **macOS solo deja registrar un atajo global a una app a la vez**: si quedaba otra copia abierta, el registro fallaba en silencio. Ahora la app espera a que la copia anterior se cierre antes de registrar F13.
- **`MLXLanguageModel.availability`** da el modelo por disponible en cuanto existe `config.json`, aunque los pesos estén a medias; el asistente comprueba los pesos por su cuenta.

- **mlx-audio-swift aún no soporta los modelos multilingües de Pocket TTS.** Sobran el codificador de Mimi y `bos_before_voice` (solo sirven para clonar voces) y las voces vienen como caché de atención en vez de embedding: `VozNeural` adapta los pesos al descargarlos y carga la caché a mano.
- **Qwen3-TTS habla castellano con acento chino**, con cualquier voz, incluso describiéndola como española.

## Licencia

[MIT](LICENSE).

La voz usa el modelo Pocket TTS de [Kyutai](https://kyutai.org) (`spanish_24l`), con licencia [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/); sus pesos se descargan de Hugging Face y se adaptan en local para mlx-audio-swift.
