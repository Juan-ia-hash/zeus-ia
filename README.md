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
