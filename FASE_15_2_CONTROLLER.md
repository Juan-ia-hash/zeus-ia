# Fase 15.2 · ZEUS Chat Control Center

## Instalación y ejecución local

En Windows, abre PowerShell 7 desde la carpeta ZEUS-Chat del Escritorio y ejecuta:

```powershell
pwsh -NoProfile -File .\controller\ZEUS-Chat.ps1
```

El controlador WinForms muestra los puertos **8801** (ZEUS), **8802** (Gateway Chat) y **4040** (inspección de ngrok), el estado de escucha, RAM y VRAM del equipo y la URL asignada. Sus botones abren el chat local, abren la URL HTTPS de Vercel indicada en ZEUS_CHAT_WEB_URL, muestran los registros en private y crean el acceso directo a petición. El motor utiliza los pesos GGUF existentes y el bloqueo original de GPU. Se bloquean los arranques al detectar puertos del original 8789 o 8790 en escucha. Ngrok también se bloquea si existe otro agente.

El controlador administra exclusivamente los procesos que lanzó en esa ventana. Conserva el handle de Windows y el momento de inicio, sin readoptar PIDs ni usar coincidencias por nombre para detenerlos. ZEUS y Gateway reciben una orden de parada por su entrada privada. Ngrok se detiene por su handle. Cerrar la ventana exige detener primero los procesos propios. Una instancia arrancada desde INICIAR_LOCAL.bat u otra consola aparece como externa. Ciérrala desde la consola que la inició si quieres transferir el control.

## Configuración privada

Genera tres secretos aleatorios distintos: ZEUS_CHAT_ENGINE_KEY, ZEUS_CHAT_GATEWAY_KEY y ZEUS_CHAT_ACCESS_KEY. El primero se usa en Windows y se valida mediante su hash SHA-256 hexadecimal en private/engine.keys, una línea por clave. El segundo debe coincidir entre el entorno privado de Windows y Vercel. El tercero reside en Vercel y se introduce en el navegador para autorizar la prueba privada. Ningún secreto va en el repositorio. Abre el controlador desde una consola que ya tenga las variables ZEUS_CHAT_ENGINE_KEY y ZEUS_CHAT_GATEWAY_KEY configuradas. Usar la vista local no requiere habilitar las credenciales remotas.

Para operar en modo remoto, primero detén NextYou y su túnel desde su propio controlador. Luego usa los botones de ZEUS Chat. El comando previsto para el agente es:

```powershell
ngrok http http://127.0.0.1:8802 --url=https://TU-DOMINIO.ngrok-free.dev --inspect=false
```

Solo se debe redirigir al Gateway, que rechaza las rutas de NextYou y Knowledge. El dominio buscado no se reasignó en esta sesión. La alternancia de ese dominio con la cuenta real y el streaming por el túnel quedan pendientes de prueba autorizada. [Dominios de desarrollo de ngrok](https://ngrok.com/docs/gateway/domains)

## GitHub y Vercel

1. Crea un repositorio **privado** nuevo en GitHub para ZEUS Chat. No uses el repositorio de NextYou.
2. Desde ZEUS-Chat, donde Git ya está inicializado, ejecuta los comandos siguientes después de revisar el listado preparado para Git.
3. Importa ese repositorio como proyecto nuevo en Vercel. Usa el preset Other, raíz del repositorio, comando npm run build y directorio de salida public. La función Node api/chat.mjs usa la configuración de vercel.json.
4. Carga ZEUS_CHAT_ACCESS_KEY, ZEUS_CHAT_GATEWAY_KEY y ZEUS_CHAT_GATEWAY_URL en el entorno del backend. La última es https://TU-DOMINIO.ngrok-free.dev. Mantén el acceso privado durante la prueba.
5. Publica solo tras autorizar esa operación y validar la sesión de ngrok. Configura localmente ZEUS_CHAT_WEB_URL con la URL HTTPS del proyecto nuevo para habilitar su botón.

```powershell
git add --all
git diff --cached --name-only
git commit -m "Prepara ZEUS Chat para pruebas privadas"
git remote add origin https://github.com/TU_USUARIO/ZEUS-Chat.git
git push -u origin main
```

El archivo .gitignore del repositorio permite únicamente las rutas de publicación conocidas. El estado inicial de Git se verificó y no incluyó private, archivos de credenciales, modelos, conversaciones ni documentos locales. El navegador remoto conserva el historial solamente en memoria de su pestaña y el botón Nuevo chat lo borra. El Gateway aplica una lista de campos que excluye sesiones persistentes y Knowledge, por lo que los turnos de usuarios remotos no se guardan como sesiones del motor. El cliente usa AbortController, Vercel propaga el cierre y el Gateway cierra su conexión cuando detecta desconexión. La latencia de cancelación de generación en toda la cadena resta por medir.

## Resultados comprobados

- ZEUS local existente en 8801 produjo 11 ante 8 + 3 en dos fragmentos de streaming reales. La sesión de prueba se eliminó desde la API.
- Qwen3-4B-Instruct-2507 Q4_K_M usó 37 de 37 capas CUDA. El primer texto tardó 0,172 s. La carga reportó 4,235 s, la generación 47,25 tokens/s, el proceso 682,6 MiB de RAM y la GPU 3545 MiB de uso total. Es una sola generación corta.
- Gateway en localhost devolvió 404 para /beta/nova y /api/knowledge, 401 para clave incorrecta y 400 para un campo Knowledge con clave válida. Una orden STOP cerró el Gateway con código 0.
- El modo -Check del controlador cargó WinForms y detectó los puertos. No se verificó con interacción visual cada botón ni se creó un acceso directo automáticamente. La prueba de streaming usó la instancia local que ya estaba abierta.
- El bloqueo alternado se observó en la fase anterior con 8789 ocupado. En esta fase no se detuvo ni reinició NextYou. Quedan por verificar el ciclo entero del motor desde WinForms, la cancelación remota, reinicios y pérdida de Internet con usuarios de prueba.
- npm run build validó sintaxis local. No se ejecutó un build en Vercel, no se abrió el túnel y no se publicó nada. No se contrataron servicios.
- Se cotejaron hashes de Gateway, controlador y vercel.json de NextYou. Solo se escribió en ZEUS Chat. No se inició Neural Lab.
