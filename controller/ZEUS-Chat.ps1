param([switch]$Check, [switch]$TestCycles, [string]$SyncVercelProjectId, [switch]$CheckVercelLink)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$engine = $env:ZEUS_ENGINE_DIR
if (!$engine) { $engine = Join-Path (Split-Path $root -Parent) 'AsistenteIA - copia\ZEUS-LLM' }
if (!(Test-Path -LiteralPath $engine)) { $engine = Join-Path (Split-Path $root -Parent) 'ZEUS-LLM' }
$python = Join-Path $engine '.venv-qlora\Scripts\python.exe'
$controllerPath = $PSCommandPath
$private = Join-Path $root 'private'
$domain = $env:ZEUS_CHAT_NGROK_DOMAIN
$env:ZEUS_CHAT_REMOTE_ENABLED = '0'
$env:ZEUS_CHAT_VISITORS_SESSION = '0'
$configPath = Join-Path $private 'remote.json'
if (Test-Path -LiteralPath $configPath) {
    $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    if ($config.enabled -isnot [bool] -or $config.domain -cnotmatch '^[a-z0-9-]+\.ngrok-free\.dev$') {
        throw 'Configuración remota inválida en private/remote.json.'
    }
    $domain = $config.domain
}
$ports = @{ ZEUS=8801; Gateway=8802; ngrok=4040 }
$owned = @{}
function Listening([int]$port) {
    $listeners = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    return [bool]($listeners | Where-Object Port -eq $port)
}
function Assert-Alternation {
    foreach ($port in 8789,8790) {
        if (Listening $port) { throw "Puerto $port ocupado por el servicio original. Cierralo desde su propio controlador." }
    }
}
function Get-Owned([string]$name) {
    $record = $owned[$name]
    if (!$record -or $record.Process.HasExited) { return $null }
    if ($record.Process.StartTime.Ticks -ne $record.Start -or $record.Process.Handle -ne $record.Handle) {
        throw "Identidad del proceso no verificable: $name"
    }
    return $record.Process
}
function Start-ServiceOwned([string]$name) {
    Assert-Alternation
    if (Get-Owned $name) { return }
    if (Listening $ports[$name]) { throw "Puerto ocupado por otra instancia: $($ports[$name])." }
    $exe = $python
    $arguments = @()
    switch ($name) {
        ZEUS {
            $arguments = @('-u',(Join-Path $root 'backend\local.py'),'--engine',$engine)
            $keys = $script:localKeyFile
            if ($keys -and (Test-Path -LiteralPath $keys)) { $arguments += @('--keys',$keys) }
        }
        Gateway {
            if (!(Get-Owned 'ZEUS') -or !(Listening 8801)) { throw 'Inicia ZEUS desde este controlador primero.' }
            $arguments = @('-u',(Join-Path $root 'gateway\server.py'))
        }
        ngrok {
            if (!$domain) { throw 'Configura ZEUS_CHAT_NGROK_DOMAIN.' }
            if (!(Get-Owned 'Gateway') -or !(Listening 8802)) { throw 'Inicia el Gateway desde este controlador primero.' }
            if (Get-Process ngrok -ErrorAction SilentlyContinue) { throw 'Hay un agente ngrok activo. Alterna desde su controlador original.' }
            $exe = (Get-Command ngrok -CommandType Application).Source
            $arguments = @('http','http://127.0.0.1:8802',"--url=https://$domain",'--inspect=false')
        }
    }
    $info = [Diagnostics.ProcessStartInfo]::new($exe)
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.WorkingDirectory = $root
    foreach ($arg in $arguments) { $info.ArgumentList.Add($arg) }
    # El proceso conserva un handle propio para evitar confundir un PID reutilizado.
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $log = Join-Path $private ("$name-" + [guid]::NewGuid().ToString('N') + '.log')
    $sink = [IO.File]::Open($log,'CreateNew','Write','Read')
    try {
        $p = [Diagnostics.Process]::Start($info)
        $handle = $p.Handle
        $start = $p.StartTime.Ticks
        # Drenar ambas tuberias sin bloquear WinForms. Los errores se guardan aparte.
        $err = [IO.File]::Open($log + '.err','CreateNew','Write','Read')
        $outTask = $p.StandardOutput.BaseStream.CopyToAsync($sink)
        $errTask = $p.StandardError.BaseStream.CopyToAsync($err)
        $owned[$name] = @{Process=$p;Handle=$handle;Start=$start;Sink=$sink;Err=$err;OutTask=$outTask;ErrTask=$errTask}
    } catch {
        $sink.Dispose()
        throw
    }
}
function Stop-ServiceOwned([string]$name) {
    $p = Get-Owned $name
    if (!$p) { return }
    if ($name -ne 'ngrok') {
        $p.StandardInput.WriteLine('STOP')
        $p.StandardInput.Flush()
        if (!$p.WaitForExit(25000)) { throw "$name sigue activo. Revisa sus registros." }
    } else {
        $p.Kill()
        [void]$p.WaitForExit(3000)
    }
}
function Clear-Exited {
    foreach ($name in @($owned.Keys)) {
        $r = $owned[$name]
        if ($r.Process.HasExited -and $r.OutTask.IsCompleted -and $r.ErrTask.IsCompleted) {
            $r.Sink.Dispose(); $r.Err.Dispose(); $r.Process.Dispose()
            $owned.Remove($name)
        }
    }
}

function Get-ProtectedKey([string]$name, [string]$provided) {
    New-Item -ItemType Directory -Force -Path $private | Out-Null
    $path = Join-Path $private $name
    if (!(Test-Path -LiteralPath $path)) {
        $value = $provided
        if (!$value) { $value = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)) }
        if ($value.Length -lt 32 -or $value -match '[^!-~]') { throw 'La clave Gateway debe tener al menos 32 caracteres ASCII visibles.' }
        $cipher = ConvertFrom-SecureString (ConvertTo-SecureString $value -AsPlainText -Force)
        $file = [IO.File]::Open($path,'CreateNew','Write','None')
        try { $file.Write([Text.Encoding]::ASCII.GetBytes($cipher)) } finally { $file.Dispose() }
    }
    $value = ConvertFrom-SecureString (ConvertTo-SecureString (Get-Content -LiteralPath $path -Raw)) -AsPlainText
    if ($value.Length -lt 32 -or $value -match '[^!-~]') { throw 'Clave Gateway guardada inválida.' }
    if ($provided -and $provided -cne $value) {
        throw 'La variable Gateway no coincide con la clave protegida de ZEUS Chat.'
    }
    return $value
}
function Get-GatewayKey { Get-ProtectedKey 'gateway.dpapi' $env:ZEUS_CHAT_GATEWAY_KEY }
if ($CheckVercelLink -and !$SyncVercelProjectId) {
    throw 'Indica el Project ID con -SyncVercelProjectId.'
}
if ($SyncVercelProjectId) {
    if ($SyncVercelProjectId -cnotmatch '^prj_[A-Za-z0-9]+$') { throw 'Project ID inválido.' }
    $repoPath = Join-Path $root '.vercel/repo.json'
    $legacyPath = Join-Path $root '.vercel/project.json'
    $linked = $false
    if (Test-Path -LiteralPath $repoPath) {
        $repo = Get-Content -LiteralPath $repoPath -Raw | ConvertFrom-Json
        $projects = @($repo.projects | Where-Object { $_.directory -ceq '.' })
        if ($projects.Count -ne 1 -or $projects[0].id -cne $SyncVercelProjectId -or
            $projects[0].name -cne 'zeus-ia') {
            throw 'repo.json debe vincular un único proyecto zeus-ia en la raíz con el ID indicado.'
        }
        $linked = $true
    }
    if (Test-Path -LiteralPath $legacyPath) {
        $project = Get-Content -LiteralPath $legacyPath -Raw | ConvertFrom-Json
        if ($project.projectId -cne $SyncVercelProjectId -or $project.projectName -cne 'zeus-ia') {
            throw 'project.json no coincide con el proyecto zeus-ia y el ID indicado.'
        }
        $linked = $true
    }
    if (!$linked) { throw 'Vincula primero esta carpeta al proyecto independiente zeus-ia.' }
    $cli = Get-Command vercel.cmd -CommandType Application -ErrorAction Stop
    if ($CheckVercelLink) {
        & $cli.Source --version
        if ($LASTEXITCODE -ne 0) { throw 'No se pudo ejecutar vercel.cmd.' }
        Write-Output 'Vínculo verificado. No se envió ninguna clave.'
        return
    }
    Get-GatewayKey | & $cli.Source env add ZEUS_CHAT_GATEWAY_KEY --environment production --type secret --yes --project $SyncVercelProjectId --cwd $root
    if ($LASTEXITCODE -ne 0) { throw 'Vercel no guardó la clave. Revisa el vínculo y si la variable ya existe.' }
    return
}
function Initialize-LocalKeys {
    $keyFile = Join-Path $private ("engine-controller-" + [guid]::NewGuid().ToString("N") + ".keys")
    if (!$env:ZEUS_CHAT_ENGINE_KEY) {
        $env:ZEUS_CHAT_ENGINE_KEY = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
    }
    $env:ZEUS_CHAT_GATEWAY_KEY = Get-GatewayKey
    if ($env:ZEUS_CHAT_ENGINE_KEY.Length -lt 32 -or $env:ZEUS_CHAT_GATEWAY_KEY.Length -lt 32 -or
        $env:ZEUS_CHAT_ENGINE_KEY -ceq $env:ZEUS_CHAT_GATEWAY_KEY) { throw 'Las dos claves deben ser independientes y tener al menos 32 caracteres.' }
    $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($env:ZEUS_CHAT_ENGINE_KEY))).ToLowerInvariant()
    if (Test-Path -LiteralPath $keyFile) {
        if ($digest -notin (Get-Content -LiteralPath $keyFile)) { throw 'La clave del motor no coincide con engine.keys.' }
    } else {
        $script:localKeyFile = $keyFile
        $file = [IO.File]::Open($keyFile,'CreateNew','Write','None')
        try { $file.Write([Text.Encoding]::ASCII.GetBytes($digest)) } finally { $file.Dispose() }
    }
}
function Wait-Ready([string]$name) {
    $deadline = [datetime]::UtcNow.AddSeconds(20)
    do {
        if (!(Get-Owned $name)) { throw "$name termino durante el arranque. Revisa los registros en private." }
        if (Listening $ports[$name]) {
            if ($name -eq 'Gateway') { return }
            if ($name -eq 'ngrok') {
                try {
                    $tunnels = (Invoke-RestMethod 'http://127.0.0.1:4040/api/tunnels' -TimeoutSec 2).tunnels
                    if ($tunnels | Where-Object { $_.public_url -ceq "https://$domain" -and
                        $_.config.addr -in 'http://127.0.0.1:8802','127.0.0.1:8802' }) { return }
                } catch {}
            } else {
            try {
                $result = Invoke-RestMethod 'http://127.0.0.1:8801/v1/status' -TimeoutSec 2 -Headers @{Authorization="Bearer $env:ZEUS_CHAT_ENGINE_KEY"}
                if ($result.ready) { return }
            } catch {}
        }
        }
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 180
    } while ([datetime]::UtcNow -lt $deadline)
    throw "$name no estuvo disponible a tiempo."
}
function Stop-All {
    $failures = foreach ($service in 'ngrok','Gateway','ZEUS') {
        try { Stop-ServiceOwned $service } catch { $_.Exception.Message }
    }
    Clear-Exited
    if ($failures) { throw ($failures -join ' ') }
    if ($script:localKeyFile) {
        Remove-Item -LiteralPath $script:localKeyFile -ErrorAction Stop
        $script:localKeyFile = $null
    }
}
function Start-All {
    Assert-Alternation
    foreach ($service in 'ZEUS','Gateway') {
        if (Listening $ports[$service]) {
            $listener = Get-NetTCPConnection -State Listen -LocalPort $ports[$service] -ErrorAction SilentlyContinue | Select-Object -First 1
            $process = if ($listener) { Get-Process -Id $listener.OwningProcess -ErrorAction SilentlyContinue }
            $detail = if ($process) { "PID $($process.Id), $($process.ProcessName)" } else { 'propietario no verificable' }
            throw "Puerto $($ports[$service]) ocupado ($detail). Cierra la instancia desde su consola original."
        }
    }
    $mem = Get-CimInstance Win32_OperatingSystem
    if ($mem.FreePhysicalMemory -lt 850 * 1024) { throw 'ZEUS necesita al menos 850 MiB de RAM disponible.' }
    $free = & nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits
    if ($LASTEXITCODE -ne 0 -or @($free).Count -ne 1) { throw 'No se pudo verificar la VRAM de la GPU.' }
    $model = Get-ChildItem (Join-Path $engine 'models\phase9') -Recurse -File -Filter 'Qwen3-4B-Instruct-2507-Q4_K_M.gguf' | Select-Object -First 1
    if (!$model -or [int]$free -lt ($model.Length / 1MB + 650 + 2048 / 8)) { throw 'Modelo no disponible o VRAM insuficiente.' }
    if ($env:ZEUS_CHAT_REMOTE_ENABLED -ceq '1') {
        $env:ZEUS_CHAT_TRIAL_KEY = Get-ProtectedKey 'trial.dpapi' $env:ZEUS_CHAT_TRIAL_KEY
        if ($env:ZEUS_CHAT_TRIAL_KEY -ceq (Get-GatewayKey)) {
            throw 'La clave de prueba debe ser independiente.'
        }
    }
    Initialize-LocalKeys
    try {
        foreach ($service in 'ZEUS','Gateway') { Start-ServiceOwned $service; Wait-Ready $service }
        if ($env:ZEUS_CHAT_REMOTE_ENABLED -ceq '1') {
            Start-ServiceOwned 'ngrok'
            Wait-Ready 'ngrok'
        }
    } catch {
        $reason = $_.Exception.Message
        Stop-All
        throw $reason
    }
}
if ($Check) {
    if (!(Test-Path -LiteralPath $python)) { throw "Python no encontrado: $python" }
    Add-Type -AssemblyName System.Windows.Forms
    foreach ($service in 'ZEUS','Gateway','ngrok') { "$service puerto $($ports[$service]): $(Listening $ports[$service])" }
    return
}
Add-Type -AssemblyName System.Windows.Forms
New-Item -ItemType Directory -Force -Path $private | Out-Null
if ($TestCycles) {
    for ($cycle = 1; $cycle -le 3; $cycle++) {
        try {
            Start-All
            $body = @{ messages = @(@{role='user'; content='Responde solo con el resultado de 3 + 4.'}); max_tokens=32 } | ConvertTo-Json -Depth 5
            $answer = Invoke-RestMethod 'http://127.0.0.1:8802/zeus-chat/chat' -Method Post -ContentType 'application/json' -Headers @{Authorization="Bearer $env:ZEUS_CHAT_GATEWAY_KEY"; "X-Zeus-Browser"=[guid]::NewGuid().ToString("N"); "X-Zeus-Network"=("0"*64)} -Body $body -TimeoutSec 90
            if ($answer.choices[0].message.content.Trim() -ne '7') { throw 'Respuesta inesperada.' }
            "Ciclo ${cycle}: respuesta 7; VRAM durante uso $($answer.zeus.metrics.gpu_total_used_mib) MiB"
        } finally { Stop-All }
        if ((Listening 8801) -or (Listening 8802)) { throw 'Quedo un puerto en escucha.' }
        if (Get-Process llama-server -ErrorAction SilentlyContinue) { throw 'Sigue activo un proceso llama-server.' }
        "Puertos libres; VRAM libre: $(& nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits) MiB"
    }
    return
}
$form = [Windows.Forms.Form]::new()
$form.Text = 'ZEUS Chat Control Center'
$form.ClientSize = [Drawing.Size]::new(540,320)
$form.StartPosition = 'CenterScreen'
$form.BackColor = [Drawing.Color]::FromArgb(22,23,33)
$form.ForeColor = [Drawing.Color]::WhiteSmoke
$form.Font = [Drawing.Font]::new('Segoe UI',11)
$title = [Windows.Forms.Label]::new()
$title.SetBounds(24,20,492,44)
$title.Font = [Drawing.Font]::new('Segoe UI',23)
$title.Text = 'ZEUS Chat'
$state = [Windows.Forms.Label]::new()
$state.SetBounds(26,79,485,88)
$status = [Windows.Forms.Label]::new()
$status.SetBounds(26,241,485,65)
$start = [Windows.Forms.Button]::new()
$stop = [Windows.Forms.Button]::new()
$start.SetBounds(26,180,235,47)
$stop.SetBounds(275,180,235,47)
$start.Text = 'INICIAR ZEUS'
$stop.Text = 'DETENER ZEUS'
foreach ($button in $start,$stop) { $button.FlatStyle = 'Flat' }
$start.BackColor = [Drawing.Color]::FromArgb(76,57,162)
$stop.BackColor = [Drawing.Color]::FromArgb(42,44,61)
$form.Controls.AddRange(@($title,$state,$status,$start,$stop))
$script:busy = $false
function Invoke-Action([scriptblock]$action) {
    if ($script:busy) { return }
    $script:busy = $true
    $start.Enabled = $stop.Enabled = $false
    try { & $action } catch { $status.Text = $_.Exception.Message }
    finally { $script:busy = $false; $start.Enabled = $stop.Enabled = $true }
}
$start.add_Click({ Invoke-Action {
    $status.Text = 'Iniciando…'
    $env:ZEUS_CHAT_REMOTE_ENABLED = '0'
    $env:ZEUS_CHAT_VISITORS_SESSION = '0'
    if ($domain) {
        $choice = [Windows.Forms.MessageBox]::Show($form,
            '¿Un operador adulto autoriza el acceso remoto para este arranque? No inicia solo en local.',
            'Autorización de esta sesión', 'YesNoCancel', 'Question', 'Button2')
        if ($choice -eq 'Cancel') { $status.Text = 'Arranque cancelado.'; return }
        if ($choice -eq 'Yes') {
            $env:ZEUS_CHAT_REMOTE_ENABLED = '1'
            $visitors = [Windows.Forms.MessageBox]::Show($form,
                '¿Permitir visitantes sin registro durante esta sesión? La opción No mantiene la clave de prueba.',
                'Acceso a visitantes', 'YesNo', 'Question', 'Button2')
            if ($visitors -eq 'Yes') { $env:ZEUS_CHAT_VISITORS_SESSION = '1' }
        }
    }
    Start-All
    Start-Process 'http://127.0.0.1:8801/'
    $status.Text = 'ZEUS listo. Acceso local.'
    if (Get-Owned ngrok) {
        $origin = 'https://zeus-ia-alpha.vercel.app'
        try {
            $probe = Invoke-RestMethod "$origin/api/chat" -Method Post -TimeoutSec 10 -ContentType 'application/json' -Body '{"probe":"status"}' -Headers @{Origin=$origin; 'X-Zeus-Trial'=$env:ZEUS_CHAT_TRIAL_KEY}
            $status.Text = if ($probe.ready -eq $true) {'Vercel confirmó el motor. El modo de acceso es el elegido para esta sesión.'} else {'Vercel no confirmó el motor.'}
        } catch { $status.Text = 'Motor local listo. Vercel no confirmó el motor.' }
    }
} })
$stop.add_Click({ Invoke-Action { Stop-All; $status.Text = 'Servicios propios detenidos.' } })
$form.add_FormClosing({
    param($sender,$event)
    if ($script:busy) { $event.Cancel = $true; return }
    try { Stop-All } catch { $event.Cancel = $true; $status.Text = $_.Exception.Message }
})
$timer = [Windows.Forms.Timer]::new()
$timer.Interval = 3000
$timer.add_Tick({
    if ($script:busy) { return }
    try {
        Clear-Exited
        $lines = foreach ($service in 'ZEUS','Gateway') {
            $ready = Listening $ports[$service]
            $label = if (Get-Owned $service) { if ($ready) {'Disponible'} else {'Iniciando'} } elseif ($ready) {'Externo'} else {'Detenido'}
            "$service · $($ports[$service]) · $label"
        }
        $ram = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024)
        $gpu = (& nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits 2>$null) -join ', '
        $state.Text = ($lines -join "`n") + "`nngrok · $(if ($env:ZEUS_CHAT_REMOTE_ENABLED -ceq '1') { if (Get-Owned ngrok) { 'Agente iniciado' } else { 'Detenido' } } else { 'Acceso remoto desactivado' })`nLibre: RAM $ram MiB · VRAM $gpu MiB"
    } catch { $state.Text = 'Estado no disponible: ' + $_.Exception.Message }
})
$timer.Start()
try { [void]$form.ShowDialog() } finally { $timer.Dispose(); $form.Dispose() }
