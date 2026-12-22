# Practica 7 - Certificados SSL en Windows Server

Administracion de Sistemas - UAS Facultad de Ingenieria Mochis
Alumna: Melanie Trujillo Espinoza

Script de PowerShell que genera un certificado autofirmado y lo aplica a HTTPS (IIS, Apache y Nginx) y a FTPS (IIS FTP).

## Servicios y puertos

| Servicio | Protocolo | Puerto |
|---|---|---|
| IIS (Default Web Site) | HTTPS | 8443 |
| Nginx | HTTPS | 8444 |
| Apache | HTTPS | 8445 |
| IIS FTP (FTP_Servidor) | FTPS (TLS explicito) | 21 |

## Requisitos

- Windows Server con IIS, IIS FTP (sitio `FTP_Servidor`), Apache en `C:\Apache24` (se usa su `openssl.exe`) y Nginx en `C:\nginx`.
- PowerShell como Administrador.

## Uso

```powershell
cd C:\Users\Administrador\practica7-ssl
powershell -ExecutionPolicy Bypass -File .\configurar_ssl_windows.ps1
```

| Opcion | Accion |
|---|---|
| 1 | Genera el certificado (RSA 2048, SHA-256, 2 anios) con SAN del nombre y las IP del servidor |
| 2 | HTTPS en IIS (8443) |
| 3 | HTTPS en Apache (8445) |
| 4 | HTTPS en Nginx (8444) |
| 5 | FTPS en IIS FTP (requerir o permitir SSL) |
| 6 | Reglas de firewall |
| 7 | Verificacion |
| 8 | Todo lo anterior |

Los archivos se guardan en `C:\Certificados` (`servidor.crt`, `servidor.key`, `servidor.pfx`, `servidor.cer`).

## Cliente

Copiar `servidor.cer` al cliente y agregarlo a las raices de confianza:

```powershell
scp Administrador@192.168.100.20:C:/Certificados/servidor.cer .
certutil -addstore -f Root servidor.cer
```

Probar con `https://192.168.100.20:8443`, `:8444`, `:8445` y `curl.exe --ssl-reqd ftp://192.168.100.20/`.
