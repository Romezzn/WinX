# WinX

Herramienta gráfica de administración para Windows 10/11 (PowerShell 5.1 + WPF), en la línea de WinUtil.

## Cómo se ejecuta

### Con una sola línea (recomendado)

Abre **PowerShell** y pega:

```powershell
irm romezzn.github.io/WinX | iex
```

(o la dirección completa: `irm https://raw.githubusercontent.com/Romezzn/WinX/main/install.ps1 | iex`)

Descarga la última versión, la instala en tu carpeta de usuario (`%LOCALAPPDATA%\WinX\app`, sin necesitar administrador), crea el acceso directo **WinX** en el escritorio y la abre; WinX pide los permisos de administrador al arrancar. Todo se ejecuta dentro de la consola en la que pegas la línea: no se lanza ningún proceso con "descargar y ejecutar" en su línea de comandos. Volver a ejecutar la línea reinstala WinX (se conservan registros, ajustes aplicados, copias de seguridad y `local\`).

**Actualización automática:** cada vez que se abre, WinX compara su versión (`version.txt`) con el último commit de GitHub. Si hay una nueva, la descarga, sustituye sus archivos y se reinicia ya actualizado. Sin conexión arranca con la versión que tiene. Para no actualizar: `WinX.ps1 -SinActualizar`. Las copias de desarrollo (con `.git`) nunca se actualizan solas. Qué cambia en cada versión: [CHANGELOG.md](CHANGELOG.md).

### Desde una copia local

Doble clic en **`Iniciar-WinX.bat`**: pide permisos de administrador y abre la ventana.
También: `powershell -ExecutionPolicy Bypass -File .\WinX.ps1`
Para depurar con la consola de PowerShell visible: `Iniciar-WinX.bat -Consola`

### Botones personales

El grupo **Sistema → Mis herramientas** carga, si existe, `local\MisHerramientas.ps1`: un script que devuelve botones creados con `New-WXButton`. La carpeta `local\` está en `.gitignore`, así que lo que pongas ahí no se publica.

## Pestañas

| Pestaña | Qué hace |
|---|---|
| **Instalar** | Catálogo de 100 apps con su icono oficial, incluida la categoría **IA y desarrollo con IA** (Claude, Claude Code, ChatGPT, Codex CLI, OpenCode, Antigravity, Gemini, Gemini CLI, Copilot CLI, Cursor, Windsurf, Kiro, Trae, Zed, Ollama, LM Studio...). winget y npm (instala Node.js si hace falta). |
| **Desinstalar** | Lista de programas Win32 y apps de la Tienda **con sus iconos**. Desinstalación por lotes (normal o silenciosa) y **búsqueda de restos** al estilo Revo/IObit: carpetas, accesos directos, claves de registro, servicios y tareas. "Forzar eliminación" para programas con desinstalador roto. |
| **Blindaje** | Puntuación de seguridad del sistema y perfiles **Básico / Recomendado / Máximo** (54 medidas basadas en Microsoft Security Baseline y CIS: credenciales, red, acceso remoto, Defender, auditoría, protección contra exploits, TLS...). "Deshacer blindaje" lo revierte todo. |
| **Debloat** | Eliminar apps preinstaladas (para todos los usuarios y de la imagen), OneDrive, Widgets, Copilot, Recall, Game DVR, servicios innecesarios, botones de la barra de tareas. |
| **Privacidad** | Telemetría (Windows, Office, PowerShell, Edge), ID de publicidad, anuncios/sugerencias, Bing en la búsqueda, Cortana, historial de actividad, ubicación... |
| **Seguridad** | Firewall, SMBv1, LLMNR, NetBIOS, RDP, UAC, cuenta Invitado, bloqueo de cuenta, SmartScreen, PUA, acceso controlado a carpetas, reglas ASR, LSA, HVCI, AutoRun, PowerShell 2.0, WSH, USB. Herramientas: auditoría rápida, Defender, puertos, inicio. |
| **Auditoría** | Auditoría de seguridad todo en uno: ~90 comprobaciones de solo lectura (actualizaciones, Secure Boot, TPM, BitLocker, VBS/HVCI, antivirus y Defender, firewall, puertos expuestos, SMB, RDP, carpetas compartidas, hosts, proxy, cuentas, UAC, credenciales, servicios sin comillas, programas de inicio y tareas sospechosas, registros de eventos e indicios de ataque, privacidad). Cada punto explica qué es, por qué importa y cómo corregirlo, con corrección automática cuando es posible. Nota A-F, filtros por gravedad e informe HTML (imprimible como PDF) o CSV. Subpestañas de investigación: **Inicios de sesión** (correctos, fallidos, bloqueos, RDP, origen e IP), **Cuentas y sesiones**, **Conexiones de red** (proceso, servicio, firma, destino, bloquear IP, terminar proceso), **Servicios** (editor, cuenta, avisos, iniciar/detener/deshabilitar), **Inicio y persistencia** (Run, carpeta Inicio, tareas, servicios, Winlogon, IFEO, AppInit, WMI; deshabilitar reversible), **Actividad y eventos** (cuentas, servicios instalados, Defender, firewall, RDP, scripts sospechosos, apagados, software) y **Dispositivos USB**. |
| **Directivas** | Tres subpestañas: **Frecuentes** (atajos), **Editor completo** con las ~3.600 directivas de todas las plantillas ADMX (Equipo y Usuario; habilitar, deshabilitar o no configurar, una a una o en lote, con sus opciones; escribe en Registry.pol, así que se ven en gpedit.msc, y funciona en Home) y **Directiva de seguridad local** (contraseñas, bloqueo, derechos de usuario, opciones de seguridad y auditoría avanzada, con copias y restauración). |
| **Ajustes** | Modo oscuro, extensiones, menú contextual clásico, barra de tareas, ratón, plan Máximo rendimiento, hibernación, inicio rápido... |
| **Sistema** | Punto de restauración, SFC, DISM, CHKDSK, limpieza, red/DNS, reparar Windows Update, características opcionales (WSL, Hyper-V, Sandbox, .NET 3.5...), accesos a herramientas clásicas. |
| **Medios** | Medios de instalación: ISO oficial de Windows (Herramienta de creación de medios verificada por firma de Microsoft o página oficial), **14 distribuciones Linux** (Ubuntu, Mint, Debian, Fedora, Arch, Kali, openSUSE, Rocky, AlmaLinux...) siempre en su última versión desde el servidor oficial y con **verificación SHA256**, o cualquier imagen por URL. Pendrive **Ventoy** (instalar/actualizar, copia de ISO), `ventoy.json` con saltar TPM/Secure Boot/RAM y cuenta local, y generador + **editor de `autounattend.xml`** (idioma, teclado, zona horaria, edición, cuenta local, privacidad, BitLocker, particionado, comando al primer inicio). |
| **Licencia** | Estado de activación de Windows/Office, clave OEM del firmware, instalar/activar una clave legítima. |

## Seguridad y reversibilidad

- **Punto de restauración** automático (una vez por sesión) antes de aplicar cambios, si la casilla de la cabecera está marcada.
- Antes de aplicar un ajuste se guardan los **valores originales** en `%ProgramData%\WinX\state.json`; *Deshacer seleccionados* los restaura.
- Los restos de programas van a la **Papelera**; cada clave de registro se exporta a `%ProgramData%\WinX\backups\*.reg` antes de borrarla.
- Registro diario en `%ProgramData%\WinX\logs`.
- Directivas: copia de `Registry.pol` antes de restablecer; la directiva de seguridad se exporta a `.inf` y la auditoría a `.csv` antes de cada cambio.
- Iconos del catálogo: se descargan una vez desde el servicio de favicons de Google/DuckDuckGo (solo se envía el dominio de cada app) y quedan en `%ProgramData%\WinX\icons`.
- Los ajustes con riesgo piden confirmación; ★ = recomendado, ⟳ = requiere reinicio.

## Estructura

```
WinX.ps1               Interfaz y lógica de pestañas
Iniciar-WinX.bat       Lanzador
ui\MainWindow.xaml     Ventana y estilos
modules\Core.ps1       Log, registro, servicios, tareas, Appx, motor de ajustes
modules\Apps.ps1       winget
modules\Uninstaller.ps1  Desinstalador y buscador de restos
data\tweaks.ps1        Catálogo de ajustes (añade los tuyos aquí)
data\apps.json         Catálogo de aplicaciones
data\bloatware.json    Lista de apps preinstaladas
```

### Añadir un ajuste

Añade una entrada en `data\tweaks.ps1` (el formato está documentado al principio del archivo). Aparece solo en la pestaña de su `Category`.
