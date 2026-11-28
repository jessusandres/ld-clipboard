# Continuación: memoria, búsqueda con UI y símbolos

Esta fase continúa la [primera entrega](implementacion-2026-10-19.md) y sustituye sus decisiones pendientes para MEM-01, SEARCH-02 y PKG-02. Se preservó el trabajo local previo. No se instaló la aplicación ni se modificó el contenido del portapapeles general.

## Cambios aceptados

**Captura:** el presupuesto de lectura cuenta también bytes de representaciones rechazadas. Al agotarse deja de pedir formatos y elementos adicionales, registra las omisiones y conserva los límites de payload anteriores. Se drenan pools de autorelease y se sueltan referencias a cada `NSPasteboardItem` al terminar de procesarlo. Esto corrige un pico observado, no solo un coste supuesto: AppKit puede cachear los datos leídos aunque nuestra política los descarte.

**Búsqueda:** se compila una búsqueda KMP por consulta para contenido y consulta enteramente ASCII. Se comprueba el contenido antes de usarla; Unicode, consultas grandes y las reglas especiales de turco/azerí conservan el camino de Foundation. Se mantienen búsqueda por subcadena, debounce, cancelación entre documentos y presupuesto de caché. Las pruebas comparan con Foundation, incluidos Unicode, secuencias combinadas, NUL y prefijos repetidos.

**Distribución:** `make app`/`make dist` retiran símbolos locales con `strip -x` antes de firmar. Se genera `output/symbols/Clipboard.dSYM` a partir del ejecutable original. El UUID del ejecutable empaquetado coincide con el dSYM. Este permanece fuera de la app y de `Clipboard.zip`; conservarlo junto con los artefactos de cada versión para diagnosticar fallos. Se puede construir sin stripping con `make dist STRIP_LOCAL_SYMBOLS=NO`; el cambio de opción invalida el paquete incremental. Se mantienen `-O`, arquitecturas y configuración de testabilidad anteriores.

Para realizar las mediciones se añadieron preferencias/almacenamiento inyectables y presentación de ventanas inyectable. La ejecución normal mantiene sus valores originales. Los perfiles usan ventanas AppKit fuera de pantalla sin activar la app, preferencias aisladas y almacenamiento temporal. El modo explícito `--diagnostic-smoke` utiliza sus propios directorios y pasteboard, y termina tras verificar funcionalidades; evita arrancar el modelo de producción.

## Método y límites

Entorno: MacBook Pro M4 Pro, 48 GB, arm64, macOS 27.0.1 y Swift 6.4, compilación Release. Cada corrida de perfil se ejecuta en un proceso XCTest nuevo. Se usan contadores `proc_pid_rusage` v4 del kernel: footprint físico, residente, CPU, interrupciones, despertares del paquete y disco. Los tiempos de CPU se convierten desde ticks con `mach_timebase_info`; se contrastó la conversión contra 200 ms de CPU medidos por `process_time_ns`. El resultado es consumo del proceso medido, con infraestructura XCTest, no del sistema completo ni una medición de batería.

Se muestrea cada 20 ms en escenarios cortos y cada segundo en reposo. Los picos de fase muestreados pueden perder picos más breves; se conservan también los máximos de vida del proceso proporcionados por el kernel. Estos últimos incluyen la generación de fixtures, por lo que no se atribuyen indiscriminadamente al decodificador. Memoria física, payload retenido y cachés son métricas distintas.

El proveedor de las capturas grandes se ejecuta en un proceso separado. Sus buffers sintéticos de hasta 500 MiB no se cargan en el heap del receptor medido. Las pruebas comprueban que se guardó contenido real: capturas vacías no cuentan como una medición válida.

Los resultados antes/después usan el mismo fixture y arquitectura; describen este equipo y estas corridas. El sistema y sus cachés no se reinician entre acciones. No se deduce compatibilidad de runtime con Intel a partir de las corridas arm64.

## Captura múltiple: pico encontrado y corregido

Cada elemento ofrece 16 MiB de texto y 9 MiB de HTML. El lote conserva 25 MiB y una entrada en todos los casos siguientes; las representaciones que exceden el presupuesto se reportan como omitidas. Tres procesos independientes por celda.

| Elementos ofrecidos | Pico físico antes (MiB) | Pico físico final (MiB) | Tiempo final del lote (ms) |
| ---: | ---: | ---: | ---: |
| 1 | 88,6 | 88,6 | 77–81 |
| 10 | 450,8–517,1 | 120,6–120,7 | 80–81 |
| 20 | 970,4–1.061,1 | 120,7 | 80–82 |

Los pools por sí solos redujeron parte del pico, pero no evitaron que los bytes rechazados se acumularan en cachés de AppKit. Por eso también se limita el trabajo de lectura, sin alterar el pasteboard del origen. [Antes](runtime-capture/report.json), [solo pools](runtime-capture-after/report.json), [presupuesto completo](runtime-capture-bounded/report.json).

Una segunda prueba repite diez lotes de 20 elementos en el mismo receptor y limpia el historial entre lotes, en tres procesos: picos entre **120,8 y 121,4 MiB**, sin la acumulación de cientos de MiB por lote del caso inicial. [Datos de repetición](runtime-capture-repeat/report.json). Las páginas que conserva el allocator y los caches internos de AppKit pueden mantener el footprint después de liberar los payloads; esto no equivale a objetos vivos de ese tamaño.

El tamaño de una representación se conoce después de solicitarla. Un proveedor todavía puede materializar una representación enorme antes de comprobar su límite; se deja de solicitar el resto al consumir el presupuesto. Los 32 MiB no son una garantía absoluta sobre RAM ni sobre bytes transitorios entregados por el proveedor.

## Búsqueda con UI y corpus mayor que la caché

200 documentos de 256 KiB, o 2.000 de 32 KiB: **50 y 62,5 MiB** de texto ASCII, frente a 32 MiB de caché. Tres procesos por tamaño, cada uno con 30 consultas sin coincidencias. p95 por rango más cercano, por corrida. Se incluye el debounce de 150 ms, publicación del controlador y un layout/display AppKit forzado de la vista real de historial.

| Documentos | Antes p50 (ms) | Antes p95 (ms) | Después p50 (ms) | Después p95 (ms) |
| ---: | ---: | ---: | ---: | ---: |
| 200 | 314–316 | 361–365 | 199–213 | 208–218 |
| 2.000 | 402–412 | 475–504 | 268–269 | 274–278 |

La caché se mantiene en 33.554.432 bytes. El footprint de fase anterior observado era de unos 64 MiB para 200 documentos y 92 MiB para 2.000. Los valores posteriores y muestras completas están en [el reporte final](runtime-search-after/report.json); los anteriores, en [el reporte de referencia](runtime-stress/report.json).

Las consultas se entregan al controlador compartido con la vista. No se mide el despacho de un evento físico de teclado ni la presentación de un frame por el compositor/GPU. El objetivo de 300 ms se cumple en estos fixtures; no se garantiza para todo Unicode, HTML, hardware, historial máximo o resultados con otro coste de renderizado.

## Imágenes y ventanas

ImageIO generó miniaturas de 24 millones de píxeles en unos 50–51 ms, con picos muestreados de fase cercanos a **16,4 MiB** en tres corridas. Con 26 millones de píxeles se omite la miniatura y se conserva el original, verificado byte a byte. El pico de vida incluye crear la imagen sintética, fuera de esa fase. [Datos](runtime-stress/report.json).

Con 200 notas, tres procesos completaron cien ciclos de historial, Quick Paste y ajustes: **cero hosting controllers vivos** después de cerrar, tres ventanas AppKit retenidas y footprint de los puntos 10/25/50/100 en el rango **44,0–46,5 MiB**. Esto respalda la liberación de contenido y una meseta en ese ensayo, sin exigir que el allocator devuelva todas sus páginas al sistema.

También se repitieron los ciclos incluyendo tres imágenes y sus miniaturas, en tres procesos: cero hosting controllers vivos y footprint de los puntos de control entre **50,9–57,4 MiB**. El [reporte de imágenes y ventanas](runtime-windows-images/report.json) conserva los contadores de objetos y memoria por punto. Las ventanas se renderizan fuera de pantalla: no se afirma haber auditado visualmente cien animaciones ni cada interacción de scroll.

## Reposo y decisión ENERGY-01

Tres periodos de **600 segundos** con un pasteboard privado sin cambios:

| Corrida | Comprobaciones | CPU del proceso (s) | CPU media de un núcleo | Footprint final (MiB) |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 1.333 | 1,331 | 0,222 % | 5,92 |
| 2 | 1.333 | 1,148 | 0,191 % | 5,88 |
| 3 | 1.333 | 1,200 | 0,200 % | 5,89 |

Se registraron 45/51/45 despertares de paquete y 6.654/6.666/6.663 interrupciones, sin I/O de disco de la fase. No se equiparan estos contadores del proceso a despertares totales del equipo. El monitor y XCTest forman este proceso pequeño; la app completa con menús, preferencias y UI puede tener otros costes. [Datos crudos](runtime-idle/report.json).

Se mantiene el intervalo de 0,45 s y tolerancia efectiva cero: el coste observado es pequeño y no justifica introducir más demora de captura sin una comparación de energía del equipo. El banco admite tolerancia configurable para repetir esa comparación; no se activó en producción. La medición se realizó con otras tareas posibles en el equipo y no demuestra un ahorro de batería.

## Símbolos, tamaño y decisión PKG-02

Mismas fuentes y arquitectura, 30 ejecuciones por variante con orden rotativo. Cada ejecución verifica persistencia, pin/nombre, búsqueda, texto Unicode/HTML, pegado original y plano en un pasteboard privado, miniatura, layout SwiftUI y borrar/deshacer/reabrir. Todas las **90 comprobaciones** pasan. El tiempo externo es de lanzamiento a salida e incluye todo el diagnóstico; no se presenta como arranque en frío de la app normal.

| Variante | Ejecutable (bytes) | Diagnóstico interno p50/p95 (ms) | Lanzamiento a salida p50/p95 (ms) | Búsqueda p50/p95 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Release `-O` | 3.512.240 | 181,16 / 194,99 | 245,55 / 260,31 | 14,98 / 16,63 |
| `-O` y `strip -x` | 1.343.216 | 180,60 / 194,14 | 241,97 / 268,22 | 15,07 / 16,70 |
| `-Osize` y `strip -x` | 1.180.160 | 180,66 / 195,26 | 242,84 / 275,81 | 14,92 / 17,54 |

Se acepta stripping: unos **2,17 MB menos de ejecutable**, sin pérdida funcional en el diagnóstico y con UUID preservado para simbolicación. Las diferencias pequeñas de tiempo no se consideran una mejora estadísticamente demostrada. Se conserva `-O`: el ahorro adicional de `-Osize` es 163.056 bytes y el p95 externo/búsqueda fue algo mayor en esta corrida. No se deshabilita testabilidad ni se quitan arquitecturas. [Muestras y UUID](runtime-symbols/report.json).

El ejecutable final empaquetado mide **1.343.280 bytes**; el ZIP, **571.583 bytes**. La pequeña diferencia frente al ejecutable comparado procede de la firma y el empaquetado final. La app ocupa 1.368 KiB asignados. Su dSYM, separado, ocupa unos 8,6 MiB. No se confunde el tamaño de estos símbolos de desarrollo con el de la app distribuida.

Se verificaron firma, UUID del dSYM, contenido exclusivo de la app en el ZIP y diagnóstico funcional sobre el ejecutable exacto empaquetado. Una repetición de `make dist` no regenera app, ZIP ni dSYM; la comprobación incremental de SwiftPM tardó 0,19 s. No se midió una matriz comparable de build limpio: los 17,21 s de la compilación temporal `-Osize` no son un antes/después válido frente a una caché Release existente.

## Reproducción y comprobaciones

```sh
swift test --scratch-path .swift-build -c release
xcrun swiftc Scripts/pasteboard-fixture.swift -o .swift-build/fixture-producer
Scripts/profile-runtime.py idle --repeats 3 --idle-seconds 600
Scripts/profile-runtime.py stress --repeats 3
# Variante de tamaño, sin cambiar la configuración de producción:
swift build --scratch-path .swift-build/size -c release -Xswiftc -Osize
Scripts/compare-symbols.py --size-binary .swift-build/size/release/LDClipboard
make dist
output/Clipboard.app/Contents/MacOS/Clipboard --diagnostic-smoke
```

SwiftPM Release y Xcode Debug: **68 pruebas, cinco escenarios opt-in omitidos por defecto, cero fallos**. Los perfiles anteriores ejecutaron esos escenarios por separado. Los nuevos servicios y pruebas están incluidos en Xcode. [Estado final, fuentes y artefactos](runtime-environment.json) permite verificar los inputs actuales; los reportes anteriores corresponden a los algoritmos indicados en sus comparaciones, no a un único commit limpio.

Quedan fuera de esta aceptación: suspensión/reactivación física del equipo, consumo de batería del sistema, timestamp real del compositor/GPU, benchmark comparable de build limpio y una auditoría exhaustiva de todos los objetos vivos con Allocations/Leaks. No se simulan como mediciones hechas. No se encontró crecimiento sostenido que justifique sustituir SwiftUI, añadir una base de datos o ampliar las cachés.
