# ZEUS Chat

Chat independiente para Windows. El servidor local reutiliza Qwen3-4B-Instruct-2507 Q4_K_M y llama.cpp CUDA de la instalación existente de ZEUS-LLM.

## Desarrollo local

1. Instala PowerShell 7 y Node.js y prepara ZEUS-LLM con su entorno .venv-qlora y el GGUF original.
2. Si ZEUS-LLM está en otra ubicación, configura ZEUS_ENGINE_DIR con su ruta absoluta.
3. Ejecuta INICIAR_LOCAL.bat o abre el controlador con pwsh -NoProfile -STA -File .\controller\ZEUS-Chat.ps1.
4. Abre http://127.0.0.1:8801/. Usa el mismo lanzador para detener tu instancia. El controlador administra exclusivamente sus propios procesos.
5. Ejecuta npm run build para comprobar la sintaxis del frontend y del proxy.

La interfaz local usa el motor y Knowledge en loopback. Para una futura prueba privada, el navegador remoto se comunica con el proxy de Vercel y este con el Gateway local de ZEUS Chat. El Gateway sirve solo el chat en 8802. .env.example enumera la configuración y FASE_15_2_CONTROLLER.md documenta los pasos. El repositorio no activa un túnel ni un despliegue por sí solo.

## Voz local

En el chat local, pulsa Micrófono para permitir la captura. Un turno de voz dura como máximo 30 segundos. Whisper.cpp Tiny multilingüe y Piper procesan audio en CPU. Los binarios y las voces se instalan por separado en private/voice. Se necesita ggml-tiny.bin, whisper-cli.exe bajo whisper, Piper bajo piper y el modelo es_ES-sharvard-medium.onnx con su configuración .onnx.json. Consulta las licencias de cada componente antes de redistribuirlo.

La voz usa pulsar para hablar y depende de los permisos del navegador y la RAM disponible. Piper lee hasta 400 caracteres. La respuesta completa queda en el chat. El acceso remoto de voz y Knowledge permanece fuera del Gateway.

## Acceso web anónimo

La interfaz web no pide una clave. El proxy exige el origen HTTPS configurado y la IP verificada por Vercel. Emite una cookie __Host-zeus firmada, HttpOnly, Secure y SameSite=Strict, válida por 24 horas. El historial permanece en la pestaña. El Gateway guarda en SQLite solamente marcas de tiempo, identificadores aleatorios y HMAC de IP, sin mensajes ni IP en claro. Depura los registros anteriores al día UTC corriente al admitir solicitudes. Las peticiones admitidas consumen cuota aunque el motor falle posteriormente.

El Gateway admite una generación a la vez, 3 solicitudes por minuto por navegador, 6 por IP, 12 globales por minuto y 120 globales por día UTC por defecto. La cuota central persiste entre reinicios. Una IP compartida comparte cuota. Los límites no sustituyen una protección contra tráfico volumétrico de plataforma. Se aceptan hasta 24 mensajes, 3000 caracteres por mensaje, 12000 en el historial y 24000 bytes por solicitud. El proxy cancela la espera a los 75 segundos y la función se configura con un máximo de 90. Voz y Knowledge siguen en localhost.

Configura exactamente estas variables en **Vercel**, del lado servidor:

| Variable | Valor |
|---|---|
| ZEUS_CHAT_SESSION_SECRET | Secreto aleatorio de al menos 32 caracteres, distinto de las claves internas. |
| ZEUS_CHAT_GATEWAY_KEY | Clave interna aleatoria de al menos 32 caracteres. Debe coincidir con la del Gateway local. |
| ZEUS_CHAT_GATEWAY_URL | URL HTTPS base del túnel de ZEUS Chat. |
| ZEUS_CHAT_WEB_ORIGIN | Origen HTTPS exacto del proyecto Vercel, sin ruta ni barra final. |

VERCEL y x-forwarded-for los proporciona la plataforma. No copies estas claves a variables públicas. ZEUS_CHAT_DAILY_LIMIT se configura en Windows para el Gateway, no en Vercel. El controlador conserva dos botones. Solo inicia ngrok si ZEUS_CHAT_REMOTE_ENABLED vale 1 y ZEUS_CHAT_NGROK_DOMAIN está configurado en Windows. Déjalo en 0 para iniciar exclusivamente en local. Detener o cerrar el controlador sigue cerrando los procesos que administra.

[Encabezados de Vercel](https://vercel.com/docs/headers/request-headers)

Las pruebas aisladas comprobaron firma y manipulación de cookies, origen, tamaño, ausencia de IP verificable, rechazo por cuota, desconexión y las cuatro cuotas de SQLite. No se abrió un túnel ni se probó el recorrido remoto real.

## Fase 18 · Configuración de producción

1. En el proyecto independiente zeus-ia en Vercel, consulta su dominio de producción y su Project ID en Settings. Usa el dominio canónico que abrirán los usuarios. El proxy exige que coincidan exactamente el host de la solicitud, el encabezado Origin y ZEUS_CHAT_WEB_ORIGIN. Los dominios de preview y alias distintos quedan bloqueados por diseño.
2. Desde esta carpeta, con la CLI de Vercel autenticada, ejecuta vercel link y selecciona zeus-ia. En Windows se usa vercel.cmd. Se admite .vercel/repo.json (entrada raíz directory con valor punto) o .vercel/project.json. Si existen ambos, ambos deben coincidir con el nombre zeus-ia y el Project ID de Settings. Añade -CheckVercelLink al comando para verificar el vínculo sin enviar la clave.
3. Ejecuta el comando siguiente sustituyendo prj_TU_ID. Crea o recupera la clave de Windows y la envía por entrada estándar a la CLI como secreto de Production. Usa alta inicial. Si la variable ya existe, revisa su configuración antes de cambiarla. El comando no despliega.

```powershell
pwsh -NoProfile -File .\controller\ZEUS-Chat.ps1 -SyncVercelProjectId prj_TU_ID
```

La clave local se conserva en private/gateway.dpapi cifrada con DPAPI para el usuario de Windows que la creó. Si ya existe ZEUS_CHAT_GATEWAY_KEY en el entorno en el primer arranque, se importa. El controlador rechaza una variable que discrepe del valor guardado. Usa la misma cuenta de Windows para sincronizar y operar ZEUS Chat. Conserva el directorio private fuera de Git.

Configura en Production las otras tres variables de la tabla anterior. ZEUS_CHAT_SESSION_SECRET es un secreto distinto. ZEUS_CHAT_WEB_ORIGIN es el origen HTTPS exacto de producción, sin barra final. ZEUS_CHAT_GATEWAY_URL es el origen HTTPS asignado a ZEUS Chat para cuando se autorice el túnel. ZEUS_CHAT_GATEWAY_KEY queda cubierta por el comando de alta. Mantén ZEUS_CHAT_REMOTE_ENABLED=0 en Windows.

Una vez autorizado el despliegue, abre el dominio canónico y envía un mensaje de prueba con el túnel apagado. En la pestaña Red del navegador, revisa POST /api/chat. Si llega la respuesta 503 de ZEUS apagado junto con X-Zeus-Network-Family: IPv4 o IPv6, el proxy aceptó el origen y la IP, sin exponer la dirección. Un 403 indica un origen o host distinto. Un 503 de red sin ese encabezado indica que Vercel no entregó una IP única válida. Repite la prueba con el túnel autorizado y comprueba el streaming y 429 al alcanzar una cuota. El parser admite una sola IPv4 o IPv6 y rechaza cadenas con múltiples IP. Usa x-forwarded-for suministrado por Vercel sin proxies adicionales.

- [Encabezados de Vercel](https://vercel.com/docs/headers/request-headers)
- [Gestión de variables mediante Vercel CLI](https://vercel.com/docs/cli/env)

## Fase 19 · Prueba remota restringida

La sonda de producción a zeus-ia-alpha.vercel.app devolvió HTTP 404 con X-Zeus-Network-Family: IPv4. El proxy procesó la solicitud y el servidor aguas abajo devolvió 404. Esto no demuestra si el túnel estaba apagado o apuntaba a otro servicio. El proxy ahora distingue ese fallo del rechazo de la clave interna.

El controlador genera un archivo de hash de motor exclusivo por ejecución y lo retira al detener los servicios. Conserva private/engine.keys para el lanzador anterior. Para preparar la alternancia, private/remote.json admite {"enabled":false,"domain":"TU-DOMINIO.ngrok-free.dev"}. Déjalo desactivado hasta autorizar una prueba supervisada. El controlador comprueba que el agente confirme el dominio y destino 8802 antes de completar el arranque.

Para una prueba remota autorizada, configura ZEUS_CHAT_TRIAL_KEY como secreto temporal independiente de al menos 32 caracteres en la consola del controlador. La API de Vercel reenvía X-Zeus-Trial. El Gateway rechaza solicitudes sin ese valor antes de admitirlas. Envía el encabezado desde un cliente de prueba supervisado, usando el origen HTTPS ya configurado. La prueba no requiere añadir otra variable en Vercel. El navegador general no recibe la clave de prueba. No se confirmó una respuesta remota del modelo en esta fase.

### Verificación de la conexión remota

Al dirigir ngrok al Gateway Chat en 8802, Vercel recibió seis respuestas reales con SSE y cierre [DONE] en dos ciclos de prueba. Una solicitud sin clave recibió 403. La primera tanda produjo tres respuestas «7.». La segunda produjo «Claro, ¿en qué consiste tu pregunta o solicitud?», «Azul.» y «5». Una respuesta incumplió la instrucción y la cuarta solicitud de cada tanda recibió 429. Fueron turnos individuales.

Se invocó el botón de arranque de WinForms y luego Form.Close, que ejecuta el evento de la X. Después quedaron libres los puertos 8801, 8802 y 4040, sin ngrok ni llama-server. Se midieron 1590 MiB de RAM libre y 5115 MiB de VRAM libre después del cierre. No se obtuvo una medición antes y durante comparable en ese ciclo.

En Windows, ABRIR_ZEUS_CHAT.bat abre el controlador con doble clic. El dominio queda en private/remote.json con acceso remoto desactivado. La clave de prueba se guarda cifrada en private/trial.dpapi para la cuenta local de Windows. El Gateway requiere esa clave durante una sesión remota supervisada.

## Fase 20 · Autorización por arranque

INICIAR ZEUS ofrece una confirmación de prueba remota si hay dominio configurado. La opción «No» inicia solo en local y es la opción predeterminada. Sí pide la autorización de un operador adulto para esa sesión y abre el túnel con la clave de prueba. Esa confirmación no verifica la edad ni la identidad del operador. El dominio permanece en private/remote.json y las claves se protegen con DPAPI. Un valor enabled guardado ya no autoriza futuros arranques.

La sonda de inicio consulta Vercel con la credencial de prueba y confirma que el Gateway puede obtener el estado autenticado del motor. No genera texto ni consume la cuota de generaciones. El indicador corresponde a la comprobación de arranque. No verifica una respuesta real nueva ni se actualiza de forma continua. Los visitantes sin credencial de prueba siguen bloqueados durante el arranque remoto, hasta la revisión de seguridad y autorización de un operador adulto.

### Visitantes durante una sesión

Abre ABRIR_ZEUS_CHAT.bat, pulsa INICIAR ZEUS y confirma el acceso remoto y los visitantes sin registro. La opción de visitantes solo dura ese arranque. Las claves internas y cuotas siguen activas. La sonda de estado conserva la clave de prueba. Pulsa DETENER ZEUS o cierra el controlador para apagar el túnel. La prueba temporal desde Vercel obtuvo HTTP 200, la respuesta 7 mediante SSE y el marcador [DONE] sin clave de visitante.
