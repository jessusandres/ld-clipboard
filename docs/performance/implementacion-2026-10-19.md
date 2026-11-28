# Implementación por fases: rendimiento, memoria y distribución

Estado: registro de la primera entrega. La [validación posterior de runtime y símbolos](validacion-runtime-y-simbolos.md) actualiza métricas y decisiones pendientes.

Fecha: 2026-10-19. Referencia: [evaluación inicial](../evaluacion-rendimiento-memoria-empaquetado.md). Se conservaron los cambios locales previos; no se creó un commit ni se instaló la aplicación.

## Fases entregadas

| Fase | Tickets | Implementación y alcance de validación |
| --- | --- | --- |
| 1 | PERF-00, SEARCH-01 | Signposts por etapa, contadores de almacenamiento y banco sintético reproducible. HTML sin recorridos repetidos de sufijos, cancelación durante los recorridos y resultado `.cancelled` separado de texto vacío. Validado con N/2N/4N, entidades desconocidas, Unicode, saltos y elementos omitidos. Falta el perfil prolongado con Instruments. |
| 2 | PERF-01, MEM-01, MEM-02 | Fachada observable en el actor principal y almacenamiento serial en una cola dedicada, con drenaje al terminar. Lectura del pasteboard en el actor principal; clasificación, hash, payloads, miniaturas, JSON, recuperación y preparación de originales en el trabajador. Presupuestos de captura y miniaturas descritos abajo. Pruebas de cola saturada, orden y actividad del actor principal mientras se escriben 2.000 entradas. |
| 3 | MEM-03, STORE-01 | Snapshot de formatos textuales elegibles, fallback ante representaciones ilegibles y consulta de caché antes de leer archivos al pegar sin formato. Lecturas coordinadas con borrado en la misma cola. Un commit por lote, JSON compacto y selección de víctimas de retención en una pasada. Pruebas de rollback del lote, deduplicación, nombres, fijados, deshacer, reinicio y snapshots tras borrado. |
| 4 | UI-01, SEARCH-02, LIFE-01 | Miniaturas fuera de `body`, cargadas por URL inmutable y caché compartida limitada por coste decodificado. Documentos de búsqueda después del debounce; resultados materializados, publicación coherente y estadísticas de pegado sin reiniciar búsquedas. Los barridos de búsqueda no expulsan hits anteriores para admitir cada miss sucesivo. Purga al limpiar y bajo presión de memoria. Ventanas con estado explícito de actividad: cancelan búsqueda/monitores al ocultar o minimizar y liberan hosting controllers al cerrar/ocultar. El popover libera su contenido al cerrar; se poda la caché de identidades. Falta validar 100 ciclos visuales y memoria retenida. |
| 5 | PKG-01 | Icono como objetivo de archivo con dependencias en SVG, JSON y todos los PNG. Intermedios nuevos en `.swift-build/packaging`. Paquete incremental, configuración de firma/versionado como dependencia, ZIP que contiene únicamente `Clipboard.app`, firma posterior a las modificaciones y verificación de firma también después de extraer. |

Los nuevos servicios y `ThumbnailTests` están registrados tanto en SwiftPM como en las referencias explícitas de Xcode. El host de pruebas Xcode evita iniciar la captura y el modelo de producción; las pruebas usan directorios y pasteboards aislados.

## Contratos y presupuestos

- Captura: 16 MiB por representación, 25 MiB por elemento, 32 MiB y 64 elementos por evento. La cola admite hasta 64 MiB y ocho eventos **incluido el evento en proceso**. Hay un único consumidor; no se crea una tarea por elemento. Se reserva capacidad para un evento completo antes de solicitar sus datos. Si la cola se llena, se posterga la lectura sin consumir el `changeCount`; al drenar se puede leer el valor todavía disponible. El muestreo puede perder cambios intermedios sobrescritos por otras aplicaciones.
- Se registran los formatos omitidos de los elementos conservados y se muestra en el menú el número de elementos/representaciones omitidos o la espera por almacenamiento. Una representación se materializa antes de poder conocer su tamaño: estos límites acotan payload retenido por la aplicación, no la memoria transitoria del proveedor ni toda la RAM del proceso.
- Miniaturas: una generación a la vez en el trabajador; ImageIO inspecciona dimensiones sin cachear el original. Se rechazan miniaturas de fuentes mayores de 24 millones de píxeles o de 16.384 píxeles por lado. Se preservan originales para pegado, orientación y alpha; salida de hasta 640 × 400 píxeles para 320 × 200 puntos a 2x. Se evita la conversión intermedia a TIFF. Un límite de píxeles tampoco equivale a una garantía absoluta sobre las asignaciones internas del decodificador.
- Cachés: texto, 32 MiB contabilizados como UTF-8; miniaturas, 8 MiB por `bytesPerRow × height` y hasta 256 claves. Las lecturas fallidas no se cachean, para permitir la restauración con deshacer. No son presupuestos del proceso completo. Borrado/retención invalidan identidades; una carga cancelada no publica una imagen en otra fila. La limpieza explícita y la presión de memoria purgan ambas cachés.
- Persistencia: todas las mutaciones y snapshots se serializan. La fachada publica únicamente snapshots confirmados y descarta revisiones anteriores. Cada captura múltiple se confirma como lote; si falla el commit, se restaura el catálogo en memoria y se eliminan los nuevos artefactos. La finalización de un borrado pendiente al necesitar capacidad conserva la semántica anterior. Los cambios de nombres, fijados y estadísticas siguen teniendo commits inmediatos. El cierre normal espera el trabajo aceptado; una terminación forzada del sistema conserva las limitaciones de durabilidad de una escritura interrumpida.
- Retención: se conserva la excepción de fijados aunque superen límites. `totalSizeBytes` sigue contabilizando payload; miniaturas, JSON, metadatos del sistema de archivos y RAM son magnitudes diferentes. Esto se aclara en ajustes. Se conserva el formato de fechas del catálogo y su compatibilidad con los historiales anteriores.

## Mediciones reproducibles

Entorno: MacBook Pro M4 Pro, 48 GB, arm64; macOS 27.0.1 (26A434); Swift 6.4.0.34.1. Compilación SwiftPM **Release**, sin UI. Base Git `7c4db8652046590afe0d9de2a0d5e90863901b2a` más el árbol local. [Entorno, estado y hashes](results-2026-10-19/environment.txt) registra las entradas exactas del banco; el commit por sí solo no reproduce los cambios locales.

Ejecutar desde la raíz:

```sh
Scripts/benchmark.sh
# También permite escoger el directorio de resultados:
Scripts/benchmark.sh .swift-build/performance-otra-corrida
```

### HTML: misma prueba antes y después

30 extracciones por celda, caché desactivada, delimitadores sin cierre, igualdad exacta del texto resultante. p95 por rango más cercano: muestra 29 de 30 ordenadas. El fichero del payload es un snapshot sintético en memoria; no se incluye I/O ni debounce.

| Entrada | N | Antes p50 / p95 (ms) | Después p50 / p95 (ms) |
| --- | ---: | ---: | ---: |
| `<` | 1.000 | 4,532 / 4,766 | 0,038 / 0,048 |
| `<` | 2.000 | 18,181 / 18,575 | 0,084 / 0,094 |
| `<` | 4.000 | 72,711 / 78,396 | 0,161 / 0,179 |
| `&` | 1.000 | 4,670 / 4,785 | 0,060 / 0,061 |
| `&` | 2.000 | 18,291 / 18,864 | 0,120 / 0,133 |
| `&` | 4.000 | 74,780 / 98,983 | 0,233 / 0,243 |

El crecimiento observado pasa de aproximadamente cuadrático a aproximadamente lineal en estas series. [Datos anteriores](results-2026-10-19/html-before.txt) y [datos posteriores con mínimos/máximos](results-2026-10-19/synthetic.log). No se extrapola una garantía para todos los documentos HTML ni para toda la interacción de UI.

### Escrituras por lote

200 notas sintéticas con un payload cada una, tres directorios nuevos por variante. Ambas variantes usan el código nuevo, JSON compacto y el trabajador: la comparación **aísla registrar individualmente frente a registrar el lote**, no es una medición completa del runtime anterior.

| Variante | Tiempo de las tres corridas (ms) | Commits por corrida | Bytes de catálogo escritos por corrida |
| --- | --- | ---: | ---: |
| Individual | 221,09 / 216,38 / 217,28 | 200 | 9.577.085 |
| Lote | 40,46 / 40,83 / 42,82 | 1 | 95.471 |

Los contadores se incrementan después de escribir el catálogo. No incluyen payloads, miniaturas, I/O de metadatos ni amplificación del sistema de archivos. Las pruebas de snapshot textual verifican además que un binario irrelevante no se lee y que se utiliza HTML válido aunque falte el texto preferido.

### Búsqueda representativa

Mismo fixture previo: textos de 1.056 bytes más una entrada de unos 15 MiB. Una búsqueda fría y otra caliente por tamaño: resultados descriptivos, **sin suficiente muestra para inferir p95 ni una mejora estadística**.

| Entradas | Antes frío/caliente (ms) | Después frío/caliente (ms) |
| --- | ---: | ---: |
| 201 | 49 / 42 | 47 / 42 |
| 2.001 | 107 / 53 | 99 / 53 |

No incluyen UI ni los 150 ms de debounce. El corpus que excede la caché se cubre funcionalmente con un presupuesto pequeño y documentos equivalentes: se conservan los hits iniciales y se libera el texto al purgar. Falta medir latencia y memoria con un corpus realista mayor de 32 MiB.

## Validaciones y distribución

- SwiftPM Release: **61 pruebas, cero fallos**.
- Xcode Debug: **61 pruebas, cero fallos**, proyecto con referencias explícitas. Xcode avisa que los frameworks de XCTest del SDK instalado requieren macOS 14 aunque el producto tiene mínimo 13; es una advertencia de la infraestructura de pruebas, no una ampliación del mínimo del producto.
- Miniaturas: fuente 4.000 × 2.000, alpha, imagen pequeña, orientación TIFF y fallback desde representación corrupta. Caché probada por coste decodificado, reutilización y purga.
- Cola: bloqueo controlado del consumidor, límites de bytes/eventos, espera, orden y retorno a cero. También se verifica que el proveedor no recibe solicitudes adicionales tras agotar el presupuesto del elemento.
- Almacenamiento: actividad del actor principal durante 2.000 registros, reducción a diez conservando fijados, commit agrupado, rollback con fallo de catálogo, reinicio y recuperación de borrados pendientes.
- `make dist`: compilación Release local arm64, firma ad hoc y requisitos TCC locales preservados. ZIP comprobado para contener solo la aplicación y firma válida tras extracción. Los identificadores de la variante Xcode se conservan separados.
- Incremental: repetir `make dist` sin cambios no ejecuta `actool`, no reconstruye el bundle ni el ZIP y conserva sus fechas. SwiftPM completó su comprobación incremental en 0,15 s; esto no es una medición del build limpio.
- Icono: generado desde PNG/JSON/SVG en copia temporal sin `.icns`; repetición sin cambios no ejecuta `actool`; modificar la fecha de un PNG regenera el icono. No se alteraron los recursos originales para esta prueba.

Artefacto final observado: ejecutable de 3.428.656 bytes arm64, aplicación de 3.478.130 bytes lógicos de archivos y 3.408 KiB asignados; ZIP de 826.395 bytes. El artefacto antiguo de la evaluación no correspondía necesariamente al código inicial y **no se usa para afirmar una reducción de tamaño**. No se midió un build limpio comparable; las comprobaciones de generación limpia del icono y repetición incremental no sustituyen ese benchmark.

## Decisiones y validación pendiente

PERF-00 queda implementado como instrumentación y banco sintético, con aceptación de runtime pendiente. Abrir Instruments en una compilación Release, seleccionar Points of Interest, Time Profiler y Allocations/VM Tracker, y repetir los escenarios de la evaluación. Los signposts usan únicamente nombres fijos, duración, bytes y contadores: `pasteboard.read`, `capture.prepare`, `capture.fingerprint`, `thumbnail.generate`, `payload.write`, `catalog.commit`, `catalog.load`, `payload.read`, `text.extract`, `text.search`, `paste.prepare`, `thumbnail.load`, `panel.present` y `window.present`.

Faltan: p50/p95 de búsqueda **con UI** en al menos 30 acciones, pico y memoria física antes/después con imágenes grandes y 1/10/20 elementos cercanos al límite, tres corridas de retención tras los escenarios, reposo de diez minutos, cien ciclos de ventanas, suspensión/reactivación y arranque/build limpio. La evidencia sintética y la liberación por identidad no demuestran por sí solas una meseta de RAM ni ausencia de objetos vivos ocultos. No se ha fijado una promesa sobre el presupuesto total del proceso ni sobre p95 menor de 300 ms.

**ENERGY-01:** se mantiene el intervalo y la tolerancia existentes. No hay medición de CPU/despertares que justifique cambiar la captura; se difiere la decisión hasta medir reposo y copias frecuentes.

**PKG-02:** se inspeccionaron ajustes efectivos de Xcode Release y `LC_SYMTAB` del Mach-O. Xcode solicita arm64 y x86_64, `wholemodule`, `-O`, testabilidad habilitada y no aplica stripping de instalación; las pruebas usan `@testable`. No se modificaron estos ajustes ni se eliminó soporte de arquitectura. La evaluación de stripping/`-Osize`, dSYM externo y testabilidad en distribución queda pendiente de una matriz de tamaño, arranque y rutas críticas; no hay evidencia de runtime suficiente para aceptar ese intercambio ahora.
