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
