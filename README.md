# Asistente

Asistente de voz para macOS que sustituye a Siri y funciona **en local**: escucha, entiende, actúa y contesta hablando sin enviar tu voz ni tus peticiones a ningún servidor.

Vive en la barra de menús. Mantienes pulsada la tecla 🎤 del teclado, hablas, sueltas y te responde en voz alta.

## Qué sabe hacer

- **Responder preguntas** con el modelo de Apple Intelligence o, si la pregunta es compleja, con Qwen3 8B ejecutado en el Mac con MLX.
- **Abrir apps** por su nombre en castellano («abre la Calculadora», «abre Ajustes del Sistema»).
- **Música**: reproducir, pausar, pasar canción y decir qué suena (Música y Spotify). Busca y pone lo que pidas de tu biblioteca de Música; en Spotify abre la búsqueda, o lo pone directamente si configuras su API (ver más abajo).
- **Volumen** del Mac.
- **Recordatorios y calendario**: crear recordatorios con aviso, crear eventos y consultar la agenda de un día.
- **Atajos**: ejecutar cualquier atajo de la app Atajos por su nombre.
- **Temporizadores** que avisan en voz alta.
- **Mensajes de WhatsApp e iMessage** a tus contactos, siempre con confirmación por voz antes de enviar («¿Envío a Laura por WhatsApp: "llego en diez minutos"?» → «sí»).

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
| `Mensajes.swift` | WhatsApp e iMessage con confirmación |
| `Musica.swift` | Control de Música y Spotify por AppleScript |
| `Spotify.swift` | Búsqueda en la API de Spotify (opcional) y credenciales en el Llavero |
| `Voz.swift` | Texto a voz |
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

La primera vez macOS pedirá los permisos que hagan falta según lo que uses: micrófono, reconocimiento de voz, Calendario, Recordatorios, Contactos, control de Música/Spotify/Mensajes y Accesibilidad (solo para pulsar «Enviar» en WhatsApp).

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

Spotify no deja buscar por AppleScript, solo reproducir una URI. Para que el asistente ponga directamente lo que pides en Spotify:

1. Crea una app en [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) con la Web API marcada (la Redirect URI puede ser `http://127.0.0.1:8888/callback`; no se usa).
2. En el menú del asistente, pulsa **Configurar Spotify…** y pega el Client ID y el Client Secret. Se guardan en el Llavero del Mac.

Sin esto, al pedir algo en Spotify se abre su búsqueda y le das tú al play.

## Probar sin micrófono

Puedes lanzar una pregunta al arrancar y ver todo el flujo en la consola:

```sh
Asistente.app/Contents/MacOS/Asistente --preguntar "¿Cuál es la capital de Australia?"
```

## Lecciones aprendidas

- **Las instrucciones importan mucho con el modelo de Apple.** Con «usa la herramienta adecuada y confirma lo que has hecho» contestaba «hecho» sin llamar a nada. Con «llama SIEMPRE primero a la herramienta» y «si es una pregunta, contesta tú sin herramientas» acierta.
- **El modelo pequeño puede entrar en bucle** llamando herramientas sin fin. `Turno` limita las llamadas por petición y corta la respuesta si insiste.
- **Una herramienta con demasiadas opciones confunde al modelo pequeño.** Con buscar, pausar y «qué suena» juntas en una sola, perdía la canción pedida; separadas en `ponerMusica` y `controlarMusica` acierta. «¿Qué está sonando?» se contesta sin modelo.
- **El modelo dice que ha enviado un mensaje cuando solo lo ha preparado**, así que la pregunta de confirmación la redacta la app, no el modelo.
- **macOS solo deja registrar un atajo global a una app a la vez**: si quedaba otra copia abierta, el registro fallaba en silencio. Ahora la app espera a que la copia anterior se cierre antes de registrar F13.
- **`MLXLanguageModel.availability`** da el modelo por disponible en cuanto existe `config.json`, aunque los pesos estén a medias; el asistente comprueba los pesos por su cuenta.

## Licencia

[MIT](LICENSE).
