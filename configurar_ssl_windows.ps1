#Requires -RunAsAdministrator
<#
 configurar_ssl_windows.ps1
 Practica 7 - Certificados SSL/TLS en Windows Server
 Administracion de Sistemas - UAS Facultad de Ingenieria Mochis

 Genera un certificado autofirmado y lo aplica a:
   IIS    -> HTTPS 8443
   Nginx  -> HTTPS 8444
   Apache -> HTTPS 8445
   IIS FTP -> FTPS (TLS explicito en el puerto 21)
 Es idempotente: se puede ejecutar varias veces.
#>

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

# ---------------- Configuracion ----------------
$PuertoIIS    = 8443
$PuertoNginx  = 8444
$PuertoApache = 8445
$DirCert      = "C:\Certificados"
$DirApache    = "C:\Apache24"
$DirNginx     = "C:\nginx"
$SitioFTP     = "FTP_Servidor"
$NombreCN     = "srv-win-sistemas"
$IPs          = @("192.168.89.129", "192.168.100.20", "127.0.0.1")
$ClavePFX     = "P7Certificado"
$Marca1       = "# >>> P7 SSL >>>"
$Marca2       = "# <<< P7 SSL <<<"

# ---------------- Utilidades ----------------
function Escribir-Mensaje {
    param([string]$Tipo, [string]$Texto)
    switch ($Tipo) {
        "OK"    { $c = "Green" }
        "ERROR" { $c = "Red" }
        "WARN"  { $c = "Yellow" }
        default { $c = "Cyan" }
    }
    Write-Host "[$Tipo] $Texto" -ForegroundColor $c
}

function Crear-Pagina {
    param([string]$Ruta, [string]$Servidor, [string]$PuertoHttp, [string]$PuertoHttps)
    $html = "<html><head><meta charset=`"utf-8`"><title>$Servidor</title></head><body>" +
            "<h1>$Servidor funcionando</h1><p>HTTP: $PuertoHttp</p><p>HTTPS: $PuertoHttps</p>" +
            "<p>Servidor: $Servidor en Windows Server</p></body></html>"
    Set-Content -Path $Ruta -Value $html -Encoding ASCII
}

function Obtener-Certificado {
    Get-ChildItem Cert:\LocalMachine\My |
        Where-Object { $_.Subject -like "*CN=$NombreCN*" -and $_.NotAfter -gt (Get-Date) } |
        Sort-Object NotAfter | Select-Object -Last 1
}

function Quitar-Bloque {
    param([string]$Texto)
    return [regex]::Replace($Texto, "(?s)\r?\n?[ \t]*" + [regex]::Escape($Marca1) + ".*?" + [regex]::Escape($Marca2) + "[ \t]*\r?\n?", "`r`n")
}

# ---------------- 1. Certificado ----------------
function Generar-Certificado {
    Write-Host ""
    Write-Host "=== Certificado autofirmado ===" -ForegroundColor Yellow
    $openssl = "$DirApache\bin\openssl.exe"
    if (-not (Test-Path $openssl)) {
        throw "No se encontro $openssl (se usa el openssl que incluye Apache). Instale Apache primero."
    }
    New-Item -ItemType Directory -Path $DirCert -Force | Out-Null
    $crt = "$DirCert\servidor.crt"; $key = "$DirCert\servidor.key"; $pfx = "$DirCert\servidor.pfx"

    if ((Test-Path $crt) -and (Test-Path $key) -and (Obtener-Certificado)) {
        Escribir-Mensaje "OK" "El certificado ya existe, se reutiliza."
    } else {
        $env:OPENSSL_CONF = "$DirApache\conf\openssl.cnf"
        $san = "subjectAltName=DNS:$NombreCN,DNS:localhost," + (($IPs | ForEach-Object { "IP:$_" }) -join ",")
        Escribir-Mensaje "INFO" "Generando clave privada y certificado (RSA 2048, SHA-256, 2 anios)..."
        $r = cmd /c "`"$openssl`" req -x509 -nodes -newkey rsa:2048 -sha256 -days 730 -keyout $key -out $crt -subj /C=MX/O=UAS-FIM/CN=$NombreCN -addext $san 2>&1"
        if ($LASTEXITCODE -ne 0) { throw "openssl fallo: $r" }
        $r = cmd /c "`"$openssl`" pkcs12 -export -out $pfx -inkey $key -in $crt -passout pass:$ClavePFX 2>&1"
        if ($LASTEXITCODE -ne 0) { throw "No se pudo crear el PFX: $r" }
        $clave = ConvertTo-SecureString $ClavePFX -AsPlainText -Force
        Import-PfxCertificate -FilePath $pfx -CertStoreLocation Cert:\LocalMachine\My -Password $clave | Out-Null
        Escribir-Mensaje "OK" "Certificado creado e importado al almacen Personal del equipo."
    }
    # Confiar en el certificado en este mismo servidor y dejar una copia .cer para el cliente
    Copy-Item $crt "$DirCert\servidor.cer" -Force
    Import-Certificate -FilePath "$DirCert\servidor.cer" -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
    $c = Obtener-Certificado
    Write-Host ""
    Write-Host ("  Sujeto      : {0}" -f $c.Subject)
    Write-Host ("  Huella      : {0}" -f $c.Thumbprint)
    Write-Host ("  Valido hasta: {0}" -f $c.NotAfter)
    Write-Host ("  Archivos    : {0}" -f $DirCert)
    Escribir-Mensaje "OK" "Copia para el cliente: $DirCert\servidor.cer"
}

# ---------------- 2. IIS HTTPS ----------------
function Configurar-IIS {
    Write-Host ""
    Write-Host "=== IIS HTTPS (puerto $PuertoIIS) ===" -ForegroundColor Yellow
    $cert = Obtener-Certificado
    if (-not $cert) { throw "No hay certificado. Ejecute primero la opcion 1." }
    Import-Module WebAdministration
    $sitio = "Default Web Site"
    Get-WebBinding -Name $sitio -Protocol https -ErrorAction SilentlyContinue | Remove-WebBinding
    New-WebBinding -Name $sitio -Protocol https -Port $PuertoIIS -IPAddress "*"
    $b = Get-WebBinding -Name $sitio -Protocol https
    $b.AddSslCertificate($cert.Thumbprint, "My")
    Crear-Pagina "C:\inetpub\wwwroot\index.html" "IIS" "8080" "$PuertoIIS"
    Escribir-Mensaje "OK" "IIS atiende HTTPS en el puerto $PuertoIIS."
}

# ---------------- 3. Apache HTTPS ----------------
function Configurar-Apache {
    Write-Host ""
    Write-Host "=== Apache HTTPS (puerto $PuertoApache) ===" -ForegroundColor Yellow
    if (-not (Test-Path "$DirApache\bin\httpd.exe")) { throw "Apache no esta instalado en $DirApache." }
    if (-not (Test-Path "$DirCert\servidor.crt")) { throw "No hay certificado. Ejecute primero la opcion 1." }
    $conf = "$DirApache\conf\httpd.conf"
    $c = Quitar-Bloque (Get-Content $conf -Raw)
    $modulo = ""
    if ($c -notmatch '(?m)^LoadModule\s+ssl_module') { $modulo = "LoadModule ssl_module modules/mod_ssl.so`r`n" }
    $bloque = @"

$Marca1
$modulo
Listen $PuertoApache
SSLSessionCache none
<VirtualHost *:$PuertoApache>
    ServerName ${NombreCN}:$PuertoApache
    DocumentRoot "C:/Apache24/htdocs"
    SSLEngine on
    SSLCertificateFile "C:/Certificados/servidor.crt"
    SSLCertificateKeyFile "C:/Certificados/servidor.key"
</VirtualHost>
$Marca2
"@
    Set-Content -Path $conf -Value ($c.TrimEnd() + $bloque) -Encoding ASCII
    Crear-Pagina "$DirApache\htdocs\index.html" "Apache" "8081" "$PuertoApache"
    $r = cmd /c "`"$DirApache\bin\httpd.exe`" -t 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "La configuracion de Apache tiene errores: $r" }
    Restart-Service Apache24
    Escribir-Mensaje "OK" "Apache atiende HTTPS en el puerto $PuertoApache."
}

# ---------------- 4. Nginx HTTPS ----------------
function Configurar-Nginx {
    Write-Host ""
    Write-Host "=== Nginx HTTPS (puerto $PuertoNginx) ===" -ForegroundColor Yellow
    if (-not (Test-Path "$DirNginx\nginx.exe")) { throw "Nginx no esta instalado en $DirNginx." }
    if (-not (Test-Path "$DirCert\servidor.crt")) { throw "No hay certificado. Ejecute primero la opcion 1." }
    $conf = "$DirNginx\conf\nginx.conf"
    $c = Quitar-Bloque (Get-Content $conf -Raw)
    $bloque = @"
    $Marca1
    server {
        listen       $PuertoNginx ssl;
        server_name  $NombreCN;
        ssl_certificate      C:/Certificados/servidor.crt;
        ssl_certificate_key  C:/Certificados/servidor.key;
        ssl_protocols        TLSv1.2 TLSv1.3;
        location / {
            root   html;
            index  index.html;
        }
    }
    $Marca2

"@
    $i = $c.LastIndexOf("}")
    $c = $c.Substring(0, $i) + $bloque + $c.Substring($i)
    Set-Content -Path $conf -Value $c -Encoding ASCII
    Crear-Pagina "$DirNginx\html\index.html" "Nginx" "8082" "$PuertoNginx"
    $r = cmd /c "`"$DirNginx\nginx.exe`" -t -p `"$DirNginx`" 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "La configuracion de Nginx tiene errores: $r" }
    Stop-Process -Name nginx -Force -ErrorAction SilentlyContinue
    Start-ScheduledTask -TaskName "Nginx"
    Start-Sleep -Seconds 2
    Escribir-Mensaje "OK" "Nginx atiende HTTPS en el puerto $PuertoNginx."
}

# ---------------- 5. FTPS ----------------
function Configurar-FTPS {
    param([string]$Politica = "SslRequire")
    Write-Host ""
    Write-Host "=== FTPS en IIS FTP (politica: $Politica) ===" -ForegroundColor Yellow
    $cert = Obtener-Certificado
    if (-not $cert) { throw "No hay certificado. Ejecute primero la opcion 1." }
    Import-Module WebAdministration
    if (-not (Get-Website -Name $SitioFTP -ErrorAction SilentlyContinue)) { throw "No existe el sitio FTP '$SitioFTP'." }
    $appcmd = "$env:windir\system32\inetsrv\appcmd.exe"
    $r = cmd /c "`"$appcmd`" set site `"$SitioFTP`" /ftpServer.security.ssl.serverCertHash:$($cert.Thumbprint) /ftpServer.security.ssl.controlChannelPolicy:$Politica /ftpServer.security.ssl.dataChannelPolicy:$Politica /ftpServer.security.ssl.ssl128:true 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "appcmd fallo: $r" }
    Restart-Service ftpsvc
    Escribir-Mensaje "OK" "FTPS configurado en el sitio $SitioFTP (puerto 21, TLS explicito)."
}

function Menu-PoliticaFTPS {
    Write-Host "  a) Requerir SSL  (solo FTPS, rechaza FTP sin cifrar)"
    Write-Host "  b) Permitir SSL  (acepta FTP y FTPS)"
    $x = Read-Host "Politica"
    if ($x -eq "b") { Configurar-FTPS "SslAllow" } else { Configurar-FTPS "SslRequire" }
}

# ---------------- 6. Firewall ----------------
function Configurar-Firewall {
    Write-Host ""
    Write-Host "=== Firewall ===" -ForegroundColor Yellow
    $reglas = @(
        @{ Nombre = "HTTPS Practica7 - IIS";    Puerto = $PuertoIIS },
        @{ Nombre = "HTTPS Practica7 - Nginx";  Puerto = $PuertoNginx },
        @{ Nombre = "HTTPS Practica7 - Apache"; Puerto = $PuertoApache }
    )
    foreach ($r in $reglas) {
        Get-NetFirewallRule -DisplayName $r.Nombre -ErrorAction SilentlyContinue | Remove-NetFirewallRule
        New-NetFirewallRule -DisplayName $r.Nombre -Direction Inbound -Protocol TCP -LocalPort $r.Puerto -Action Allow | Out-Null
        Escribir-Mensaje "OK" "Regla '$($r.Nombre)' (TCP $($r.Puerto))."
    }
}

# ---------------- 7. Verificacion ----------------
function Verificar-Todo {
    Write-Host ""
    Write-Host "=== Verificacion ===" -ForegroundColor Yellow
    $c = Obtener-Certificado
    if ($c) {
        Write-Host ("Certificado : {0}" -f $c.Subject)
        Write-Host ("Huella      : {0}" -f $c.Thumbprint)
        Write-Host ("Vigencia    : {0:yyyy-MM-dd} a {1:yyyy-MM-dd}" -f $c.NotBefore, $c.NotAfter)
    } else { Escribir-Mensaje "WARN" "No hay certificado generado." }
    Write-Host ""
    Write-Host "Puertos en escucha:"
    $p = 21, 8443, 8444, 8445
    Get-NetTCPConnection -State Listen -LocalPort $p -ErrorAction SilentlyContinue | Sort-Object LocalPort -Unique | ForEach-Object {
        $n = (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName
        Write-Host ("  {0,-6} {1}" -f $_.LocalPort, $n)
    }
    Write-Host ""
    Write-Host "Respuesta HTTPS (codigo HTTP):"
    foreach ($pt in $PuertoIIS, $PuertoNginx, $PuertoApache) {
        $cod = cmd /c "curl.exe -k -s -o NUL -w %{http_code} https://localhost:$pt/ 2>&1"
        Write-Host ("  https://localhost:{0}  ->  {1}" -f $pt, $cod)
    }
    Write-Host ""
    try {
        Import-Module WebAdministration
        $s = Get-ItemProperty "IIS:\Sites\$SitioFTP" -Name ftpServer.security.ssl
        Write-Host "FTPS ($SitioFTP):"
        Write-Host ("  Canal de control: {0}" -f $s.controlChannelPolicy)
        Write-Host ("  Canal de datos  : {0}" -f $s.dataChannelPolicy)
        Write-Host ("  Certificado     : {0}" -f $s.serverCertHash)
    } catch { Escribir-Mensaje "WARN" "No se pudo leer la configuracion FTPS." }
}

# ---------------- Menu principal ----------------
function Mostrar-Menu {
    Write-Host ""
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host "   CERTIFICADOS SSL - WINDOWS SERVER      " -ForegroundColor Cyan
    Write-Host "==========================================" -ForegroundColor Cyan
    Write-Host "  1) Generar certificado autofirmado"
    Write-Host "  2) HTTPS en IIS      (puerto $PuertoIIS)"
    Write-Host "  3) HTTPS en Apache   (puerto $PuertoApache)"
    Write-Host "  4) HTTPS en Nginx    (puerto $PuertoNginx)"
    Write-Host "  5) FTPS en IIS FTP   (puerto 21)"
    Write-Host "  6) Configurar firewall"
    Write-Host "  7) Verificar"
    Write-Host "  8) Hacer todo (1 al 6) y verificar"
    Write-Host "  0) Salir"
}

$esAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $esAdmin) { Escribir-Mensaje "ERROR" "Ejecute este script como Administrador."; exit 1 }

do {
    Mostrar-Menu
    $op = Read-Host "Seleccione una opcion"
    try {
        switch ($op) {
            "1" { Generar-Certificado }
            "2" { Configurar-IIS }
            "3" { Configurar-Apache }
            "4" { Configurar-Nginx }
            "5" { Menu-PoliticaFTPS }
            "6" { Configurar-Firewall }
            "7" { Verificar-Todo }
            "8" { Generar-Certificado; Configurar-IIS; Configurar-Apache; Configurar-Nginx; Configurar-FTPS "SslRequire"; Configurar-Firewall; Verificar-Todo }
            "0" { Escribir-Mensaje "INFO" "Saliendo..." }
            default { Escribir-Mensaje "WARN" "Opcion invalida." }
        }
    } catch {
        Escribir-Mensaje "ERROR" $_.Exception.Message
    }
    if ($op -ne "0") { Read-Host "Presione Enter para continuar" | Out-Null }
} while ($op -ne "0")
