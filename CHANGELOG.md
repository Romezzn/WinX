# Registro de cambios

Todos los cambios importantes de WinX. Las fechas son las de publicación en GitHub.
Las copias instaladas con `irm romezzn.github.io/WinX | iex` se actualizan solas al abrirse (desde 2026-11-27).

## 2026-11-27

### Novedades
- **Actualización automática.** Al abrirse, WinX compara su versión (`version.txt`) con el último commit de GitHub. Si hay una nueva, la descarga, comprueba que el código no tiene errores, sustituye los archivos (conserva `local\`) y se reinicia ya actualizado. Sin conexión arranca con la versión que tiene. Se desactiva con `-SinActualizar`; las copias de desarrollo (con `.git`) nunca se actualizan solas.
- **Barras de progreso por elemento.**
  - **Instalar:** cada app que se instala muestra su barra bajo el nombre.
  - **Estado del sistema → Actualizaciones:** nueva columna *Progreso* en la fila de cada programa o actualización.
  - **Estados:** en cola (gris), descargando con porcentaje y MB (cian, avance suave), instalando (animación continua), terminado (verde) o error con su código (rojo).
  - **Porcentaje de descarga:** winget no da su progreso cuando WinX lee su salida, así que se calcula con los bytes que recibe la tarjeta de red frente al tamaño total del instalador. Es real, pero aproximado si hay otras descargas a la vez.
  - **Windows Update:** muestra sus fases (en cola, descargando, instalando, instalada o error), sin porcentaje.
- **SYS.STATUS real.** El indicador del menú lateral muestra el nivel y la puntuación del sistema (por ejemplo, `● ÓPTIMO · 90`), con el color del nivel y tantas barras encendidas como el nivel (1-5). Se actualiza con cada análisis; al pulsarlo se abre *Estado del sistema → Resumen*.

### Rendimiento
Todo lo que es independiente y de solo lectura se hace en paralelo (motor `Invoke-WXParallel`). Las instalaciones siguen de una en una, porque Windows solo admite un instalador a la vez. Tiempos medidos en un equipo real:

| Tarea | Antes | Ahora |
|---|---|---|
| Análisis del estado (Resumen) | 31 s | 14 s |
| Búsqueda de actualizaciones | ~28 s | 12 s |
| Conexiones de red | 14 s | 6 s |
| Auditoría de seguridad | 10 s | 8 s |

- **Búsqueda de actualizaciones:** Windows Update, winget y controladores se consultan a la vez.
- **Catálogo de Microsoft Update:** se consulta para 4 dispositivos a la vez.
- **Resumen:** las actualizaciones se buscan en segundo plano mientras se hacen el resto de comprobaciones.
- **Conexiones de red:** la ruta de cada proceso se lee una sola vez y las firmas digitales se comprueban en paralelo.
- **Auditoría:** se reparte en 3 hilos.

### Cambios
- **Botón ONLINE eliminado** de la barra inferior: era decorativo.
- **"Actualizar seleccionado" en un programa** usa los mismos reintentos automáticos que *Solo programas* (carpeta de instalación, origen winget, cambio de tipo de instalador).
- **Instalador (`install.ps1`):** guarda la versión instalada en `version.txt` y, al reinstalar, conserva `local\`.

### Correcciones
- **Apps en varias categorías** (p. ej. Discord): muestran su barra en todas.
- **Caché del catálogo:** si no se podía guardar, se perdían también los resultados descargados.
- **Auditoría sin permisos de administrador:** el aviso salía repetido.

> **Copias instaladas antes de esta versión:** no tienen `version.txt`, así que vuelve a ejecutar `irm romezzn.github.io/WinX | iex` una vez para activar la actualización automática.

## 2026-11-26

### Instalador sin relanzar `irm | iex`
- **Sin falsos positivos:** Microsoft Defender marcaba como `Trojan:Win32/Commando.B!ml` el proceso nuevo con `powershell -ExecutionPolicy Bypass -Command irm … | iex` con el que el instalador pedía permisos de administrador. Ahora todo se ejecuta en la consola donde se pega la línea.
- **Sin administrador:** WinX se instala en `%LOCALAPPDATA%\WinX\app`, crea el acceso directo en el escritorio y se abre como archivo (`-File`); es WinX quien pide los permisos al arrancar.

### Lanzador corto
- **Comando corto:** `irm romezzn.github.io/WinX | iex`, servido desde GitHub Pages (`docs/`), que descarga el instalador oficial del repositorio.

### Primera versión pública
- **Herramienta completa** de administración para Windows 10/11 (PowerShell 5.1 + WPF):
  - Estado del sistema con puntuación y asistente de configuración;
  - instalar y desinstalar apps, con búsqueda de restos;
  - controladores oficiales por dispositivo (fabricante del chip, NVIDIA, ASUS, Dell, Lenovo, HP);
  - blindaje, privacidad, seguridad, auditoría e investigación, y directivas;
  - ajustes, sistema, medios (ISO, Ventoy, `autounattend.xml`), emulación y licencia.
