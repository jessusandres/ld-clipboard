# Evaluación de rendimiento, memoria y empaquetado

Fecha: 2026-10-19. Estado original: evaluación previa a las optimizaciones. La implementación posterior por fases, sus pruebas y sus límites se registran en [Implementación y resultados](performance/implementacion-2026-10-19.md).

## Alcance y fiabilidad

Se revisaron captura, persistencia, búsqueda, pegado, vistas, ciclo de vida de ventanas, Swift Package Manager, Xcode y Makefile. Base Git: `7c4db8652046590afe0d9de2a0d5e90863901b2a`, **más los cambios locales presentes**, incluidos servicios y pruebas todavía sin seguimiento. El commit por sí solo no reproduce esta evaluación. Antes de implementar, volver a revisar `git status` y las interfaces reales; preservar esos cambios.

La evidencia procede de lectura del código y de inspección local con `du`, `stat`, `file` y `otool`. No se compiló, ejecutó la aplicación ni se hicieron nuevas mediciones de CPU, memoria o latencia. No se accedió al historial personal. Los costes algorítmicos descritos se deducen del código; su impacto real requiere medición. Las referencias de línea corresponden al estado revisado y pueden desplazarse.

Los documentos `plan-mejoras-prioritarias.md` y `plan-mejoras-prioridad-media.md` contienen planes anteriores: varias de sus propuestas ya existen en el árbol local. Este documento complementa esos planes y no debe utilizarse para reconstruir funcionalidades ya implementadas.

## Conclusión

La mayor oportunidad está en reducir trabajo síncrono del hilo principal y acotar los datos simultáneamente vivos durante captura, decodificación y pegado. El paquete observado ya es pequeño y usa frameworks del sistema. La búsqueda ya tiene actor, debounce, cancelación entre documentos y caché limitada: conviene corregir sus casos extremos antes de sustituir su arquitectura.

## Datos disponibles

| Dato | Evidencia | Interpretación |
| --- | --- | --- |
| Paquete existente: 3.000 KiB asignados, aproximadamente 2,93 MiB | `du -ak output/Clipboard.app` | Tamaño en disco del artefacto existente, no RAM ni tamaño comprimido |
| Ejecutable: 3.013.696 bytes, arm64 | `stat` y `file` sobre `output/Clipboard.app/Contents/MacOS/Clipboard` | No es universal; no prueba compatibilidad Intel |
| Icono incluido: 46.143 bytes | `stat` sobre el `.icns` del paquete | Optimizarlo tiene poco margen absoluto |
| Artefacto modificado el 15 de octubre de 2026 | `stat` | No se ha demostrado que corresponda al árbol actual |
| Dependencias | `Package.swift`, `otool -L` | Sin paquetes externos declarados; dependencias dinámicas observadas del sistema |
| Límites iniciales: 200 entradas y 250 MiB de payload | `HistoryStorageConfiguration`, `ClipboardSettings` | No son un presupuesto de memoria del proceso |
| UI permite hasta 2.000 entradas y 2.048 MiB | `Views/SettingsView.swift:213` | Escenario grande relevante para medir |
| Captura: 16 MiB por representación, 25 MiB por elemento | `Services/ClipboardCapture.swift:5` | No limita el total de elementos de una captura ni bytes decodificados |
| Caché de texto: 32 MiB contabilizados como UTF-8 | `Services/ClipboardTextService.swift:49`, `:190` | Excluye overhead, temporales, imágenes y resto del proceso |

`docs/search-performance.md` registra una corrida del 14 de octubre: 201 entradas, 48/42 ms de búsqueda fría/caliente; 2.001 entradas, 101/56 ms. Usó textos pequeños y uno de unos 15 MiB, en M4 Pro. No incluye renderizado ni los 150 ms de debounce, no mide pico de memoria y no cubre corpus mayor que la caché, imágenes o HTML patológico. No se repitió en esta evaluación.

## Priorización

P1: abordar primero por bloqueo potencial o pico sin cota global. P2: mejora relevante cuyo beneficio depende de carga y medición. P3: optimización secundaria. No se asignan porcentajes de ahorro sin un benchmark. Esfuerzo: bajo, medio o alto, relativo al alcance del cambio; riesgo: posibilidad de regresión funcional.

| ID | Mejora | Prioridad | Impacto esperado | Esfuerzo / riesgo | Confianza |
| --- | --- | --- | --- | --- | --- |
| PERF-00 | Establecer mediciones reproducibles | Previo | Permite decidir y comparar todas las mejoras | Medio / bajo | Faltan métricas actuales |
| PERF-01 | Sacar persistencia y procesamiento pesado del hilo principal | P1 | Fluidez al capturar, iniciar y pegar | Alto / alto | Ruta síncrona confirmada; duración pendiente |
| MEM-01 | Presupuesto global de captura y cola acotada | P1 | Evitar acumulación de payloads en capturas múltiples | Medio / medio | Ausencia de cota global confirmada |
| MEM-02 | Generar miniaturas sin rasterizar innecesariamente el original completo | P1 | Reducir picos con imágenes de muchos píxeles | Medio / medio | Ruta confirmada; pico pendiente |
| SEARCH-01 | Evitar escaneos cuadráticos del decodificador HTML | P1 | Evitar búsquedas/pegados bloqueados por entradas patológicas | Medio / medio | Deducible del algoritmo |
| MEM-03 | Preparar solo las representaciones necesarias al pegar texto | P2 | Menos I/O y memoria temporal por pegado | Medio / medio | Lectura de todas las representaciones confirmada |
| UI-01 | Cargar miniaturas fuera de `body` con caché acotada | P2 | Menos lecturas y trabajo durante scroll/selección | Medio / medio | Lectura en `body` confirmada |
| SEARCH-02 | Reducir recomputación y controlar caché/cancelación | P2 | Menos CPU al escribir y con corpus grandes | Medio / medio | Trabajo repetido confirmado; ganancia pendiente |
| STORE-01 | Optimizar retención y agrupar commits del catálogo | P2 | Menos CPU/I/O en lotes y reducción de límites | Medio / alto | Recorridos y escrituras repetidos confirmados |
| LIFE-01 | Revisar recursos retenidos al ocultar ventanas | P2 | Reducir memoria y actividad después de cerrar UI | Medio / medio | Retención intencional confirmada; fuga no demostrada |
| ENERGY-01 | Evaluar tolerancia del temporizador de captura | P3 | Menos despertares innecesarios en reposo | Bajo / medio | Intervalo confirmado; consumo no medido |
| PKG-01 | Hacer verificable e incremental el empaquetado | P2 | Builds coherentes, menos trabajo de empaquetado | Bajo/medio / bajo | Dependencias incompletas confirmadas |
| PKG-02 | Evaluar símbolos y optimización de tamaño en Release | P3 | Ahorro probablemente menor frente al trabajo de runtime | Medio / medio | Ajustes visibles; ahorro no medido |

## Tickets para implementación

### PERF-00 — Línea base y observabilidad

Instrumentar duraciones por etapa: lectura del pasteboard, fingerprint, miniatura, escritura de payloads, commit del catálogo, extracción, búsqueda, preparación del pegado y apertura del panel. Registrar únicamente tamaños, duración y contadores; no contenido del portapapeles.

Medir en Release: latencia p50/p95, tiempo ocupado del hilo principal, CPU, despertares, memoria física del proceso, pico y memoria retenida tras el escenario. Separar bytes contabilizados por cachés del consumo total. Registrar equipo, macOS, Swift/Xcode, arquitectura, commit, estado local y configuración efectiva. Medir por separado build limpio e incremental, tamaño lógico, disco asignado y archivo de distribución.

Criterio de aceptación: tabla reproducible antes/después para cada ticket implementado, con fixtures sintéticos y variación entre corridas. Un objetivo inicial a validar es búsqueda completa con UI por debajo de 300 ms p95 en el corpus representativo; no presentarlo como garantía para entradas máximas. Para memoria, fijar el presupuesto tras medir la línea base.

### PERF-01 — Procesamiento y persistencia fuera del hilo principal

**Evidencia:** `ClipboardMonitor.poll` llama a `ClipboardCapture.capture` y al handler en `@MainActor`. `ClipboardAppModel.startMonitoring` recorre las capturas y llama a `HistoryStore.record`. `HistoryStore` es `@MainActor` (`:62`); escribe payloads (`:489`), genera miniaturas (`:132`), serializa y escribe todo el JSON (`:712`). La inicialización carga JSON y comprueba referencias a archivos (`:446`). El pegado original carga datos síncronamente desde `ClipboardPasteboardService.write` (`QuickPasteServices.swift:37`). Declarar una función `async` no basta si sus operaciones siguen ejecutándose en el actor principal.

**Propuesta:** separar una fachada observable de un trabajador de almacenamiento serial. Mantener el acceso a AppKit/pasteboard en el contexto que corresponda y transferir snapshots `Sendable` al trabajador para hash, procesamiento y disco. Publicar el catálogo confirmado en el actor principal. Preparar payloads antes de la escritura final en pasteboard. No crear una tarea independiente e ilimitada por elemento.

**Restricciones:** preservar orden de captura, deduplicación, nombres, pin, estadísticas, errores, publicación después de persistir y rollback. Coordinar lecturas con borrado/deshacer; no ceder ejecución con URLs que puedan desaparecer sin una estrategia de snapshot o préstamo. Mantener la supresión de capturas propias y la aplicación de exclusiones antes de leer datos. Evitar que dos snapshots de catálogo compitan y pierdan cambios.

**Validación:** ráfaga de capturas mientras se navega con teclado; fallo de escritura; borrado durante preparación del pegado; reinicio y recuperación de borrado pendiente. Comparar ocupación del hilo principal y latencia de interacción. Dependencias: PERF-00 y contrato de cola de MEM-01.

### MEM-01 — Acotar captura completa y trabajo pendiente

**Evidencia:** `ClipboardCapture.capture(from:)` (`:15`) usa `compactMap` sobre todos los elementos y conserva el array hasta entregar el lote. Cada elemento puede guardar 25 MiB. `item.data(forType:)` (`:28`) materializa una representación antes de comprobar su tamaño. Como cálculo ilustrativo, 20 elementos de 25 MiB sumarían 500 MiB solo de payload retenido si la fuente los ofrece; no es una medición ni el máximo del proceso.

**Propuesta:** introducir presupuesto por evento y por cola en bytes, además del límite por elemento. Procesar y liberar por lotes pequeños, con concurrencia limitada y política explícita de saturación. No seguir solicitando representaciones cuando se agotó el presupuesto que permite almacenarlas. Registrar omisiones de manera coherente con `skippedTypeIdentifiers`. No eliminar formatos útiles ni descartar capturas silenciosamente para cumplir una cifra.

**Límite técnico:** el chequeo posterior a `data(forType:)` no puede garantizar que nunca se materialice una representación enorme. Distinguir memoria retenida bajo control de la app de memoria transitoria usada por el proveedor/pasteboard. Investigar capacidades reales de lectura antes de prometer una cota absoluta.

**Validación:** captura de 1, 10 y 20 elementos con varios formatos; representación superior a 16 MiB; cola saturada durante escritura lenta. Verificar orden, omisiones, ausencia de tareas crecientes y liberación después del lote. Coordinar con PERF-01.

### MEM-02 — Miniaturas y dimensiones decodificadas

**Evidencia:** `HistoryStore.swift:754`, `ThumbnailGenerator.makeThumbnail`, crea `NSImage` desde bytes, dibuja a un destino reducido y convierte el resultado a TIFF y luego PNG. El límite comprimido de 16 MiB no limita el número de píxeles que el decodificador puede necesitar. La miniatura final pequeña no demuestra que el pico intermedio sea pequeño.

**Propuesta:** evaluar downsampling desde la fuente con ImageIO, límite explícito de dimensiones/píxeles y generación fuera de la ruta UI. Evitar la conversión intermedia a TIFF cuando sea posible. Conservar el original para pegar y omitir únicamente la miniatura si supera el presupuesto o falla. Preservar proporción, orientación, transparencia y apariencia a escala Retina.

**Validación:** PNG/TIFF muy comprimibles de grandes dimensiones, imagen pequeña, orientación y alpha; comparar memoria máxima y tiempo con igual tamaño visual de salida. El presupuesto de trabajo de imágenes debe integrarse con MEM-01; paralelizar decodificaciones sin límite puede empeorar el pico.

### SEARCH-01 — HTML con coste cuadrático y cancelación lenta

**Evidencia:** `ClipboardTextService.swift:228` busca el siguiente `>` en todo el sufijo cada vez que encuentra `<`; `:256` hace lo mismo con `&` y `;`. Si no hay cierre, el cursor avanza solo un carácter. Para una cadena de N caracteres `<` sin `>`, se recorren sufijos de longitudes N, N−1, etc.: coste O(N²). Existe un caso equivalente con `&` sin `;`. La cancelación se consulta entre documentos (`:108`), no dentro de `HTMLTextDecoder.decode`. Búsqueda y extracción para pegar comparten el mismo actor.

**Propuesta:** parser de una pasada o con cursores que no vuelvan a recorrer sufijos, conservando semántica de entidades y etiquetas. Añadir puntos de cancelación durante procesamiento prolongado y distinguir cancelación de contenido realmente vacío o ilegible. Evitar cachear un texto parcial como completo. Revisar el tratamiento de entidades desconocidas y etiquetas incompletas sin imponer truncamiento silencioso del texto guardado.

**Validación:** series N, 2N, 4N de delimitadores sin cierre y HTML normal, Unicode, entidades, scripts/styles y saltos consecutivos. Comprobar crecimiento aproximadamente lineal, cancelación de consulta vieja y pegado sin formato mientras existía una búsqueda lenta. Reutilizar y ampliar `ClipboardTextServiceTests`; las pruebas existentes de HTML no cubren estos casos extremos.

### MEM-03 — Snapshot mínimo para pegado sin formato

**Evidencia:** `HistoryStore.snapshotTextDocument` (`:428`) lee todas las representaciones antes de llamar al servicio. Después `orderedTextPayloads` filtra y prioriza solo formatos de texto (`ClipboardTextService.swift:145`). El snapshot también se construye cuando la extracción posterior encuentra texto ya cacheado.

**Propuesta:** compartir una política de tipos elegibles y capturar solo representaciones textuales, preservando alternativas RTF/HTML/URL cuando la preferida no decodifique. Evaluar snapshot del texto cacheado sin releer archivos. Hacer preparación fuera del hilo principal mediante el contrato de PERF-01; mantener protección frente a borrado durante un `await`.

**Validación:** entrada con texto más payload binario grande, texto corrupto con fallback válido, cache hit y borrado concurrente. Comparar bytes leídos y pico. Evitar que la optimización convierta fallos de representación irrelevante en fallo del pegado textual.

### UI-01 — Miniaturas cargadas una vez por identidad

**Evidencia:** `ClipboardEntryArtwork.body` (`ClipboardHistoryView.swift:823`) llama a `NSImage(contentsOf:)`. Se utiliza desde historial, Quick Paste y popover; volver a evaluar la vista puede recrear la imagen y repetir trabajo de lectura/decodificación. Las listas ya usan `LazyVStack` y el popover limita sus entradas a cuatro.

**Propuesta:** cargador asíncrono con placeholder, cancelación e identidad de entrada/miniatura; caché compartida con presupuesto por coste decodificado y política de expulsión. Invalidar al borrar/limpiar y no mostrar resultados de una solicitud anterior en una fila reutilizada. No convertir la caché de miniaturas en una colección sin límite.

**Validación:** scroll repetido entre imágenes, selección con teclado, cambio de tema y borrado durante carga. Registrar lecturas/decodificaciones por miniatura, fluidez y memoria retenida. Comparar beneficio antes de ampliar el presupuesto.

### SEARCH-02 — Trabajo repetido y comportamiento de caché

**Evidencia:** `ClipboardSearchController.update` construye todos los documentos y lanza `retainCache` antes del debounce; esa tarea no está almacenada en `searchTask`. `search` vuelve a construir el conjunto de claves para invalidar. Ambas vistas reconstruyen `Set(matchingIDs)` y filtran el catálogo cada vez que se accede a `filteredEntries` (`ClipboardHistoryView.swift:23`, `QuickPastePanelView.swift:31`). Cualquier publicación de `history.$entries` refresca búsqueda, incluidas estadísticas de pegado. La caché expulsa buscando `min` sobre todo el diccionario (`ClipboardTextService.swift:194`). El singleton retiene texto aunque se cierre la ventana; una consulta vacía no ejecuta `retainCache`.

**Propuesta:** construir documentos después del debounce, mantener un snapshot/versionado por cambios relevantes y evitar invalidaciones duplicadas. Separar cambios que afectan búsquedas de estadísticas. Materializar resultados/indexación por ID una vez por versión, conservando orden y selección. Medir cache hit/miss con corpus superior a 32 MiB; evaluar una política que evite expulsión cíclica por barridos completos. Ofrecer purga en limpieza del historial y bajo presión de memoria. No asumir que una LRU O(1) sea necesaria para solo 200 entradas.

**Precaución:** al refactorizar `.onReceive(history.$entries)`, consumir una instantánea coherente de la publicación y no mezclar eventos nuevos con otra lectura del store. Preservar generación/cancelación y resultados actuales; eliminar el debounce por completo puede aumentar CPU e I/O.

**Validación:** escritura rápida, consulta sin coincidencias, pin/renombrado/pegado durante búsqueda, 200 y 2.000 entradas, corpus que cabe y que excede la caché. Contar búsquedas efectivas y snapshots, además de latencia. Verificar que limpiar historial libera texto cacheado y no se publican resultados obsoletos.

### STORE-01 — Retención, catálogo y contabilidad

**Evidencia:** `applyingRetention` (`HistoryStore.swift:519`) recalcula `reduce` y busca el último candidato en cada expulsión; reducir drásticamente límites puede costar O(N²). Cada captura del lote persiste el catálogo completo; también `recordPaste`. El encoder usa `prettyPrinted` y `sortedKeys` (`:737`). `totalSizeBytes` contabiliza representaciones, pero no miniaturas ni JSON. La retención deja de expulsar si solo quedan fijados, incluso si se superan límites.

**Propuesta:** acumulador de bytes y selección de víctimas en una pasada; operaciones por lote con un commit confirmado y publicación agrupada cuando sea compatible con la semántica existente. Evaluar JSON compacto antes de introducir una base de datos. Documentar la excepción de fijados y separar bytes de payload de ocupación real; no borrar fijados para cuadrar una métrica. La reducción de escrituras debe mantener la durabilidad acordada, especialmente para borrado/deshacer.

**Validación:** bajar de 2.000 a 10 entradas, lote múltiple, solo fijados, pendiente de deshacer, fallo de persistencia y reinicio. Comparar bytes escritos, número de commits y duración. No posponer indiscriminadamente todos los guardados con debounce: puede perder cambios al cerrar o romper recuperación.

### LIFE-01 — Recursos mientras las ventanas están ocultas

**Evidencia:** `ApplicationWindowCoordinator` conserva ventanas, usa `orderOut` y `isReleasedWhenClosed = false`; sustituye `NSHostingController` al presentar. `QuickPastePanelCoordinator.dismiss` también usa `orderOut`. Las vistas cancelan búsqueda y monitores en `onDisappear`; debe verificarse cuándo ocurre con esas rutas AppKit. `ApplicationIdentityService` mantiene un diccionario de iconos; `refresh` no elimina claves antiguas que ya no están en la lista.

**Propuesta:** medir retención de hosting controllers, imágenes y tareas tras cerrar. Hacer explícita la activación/cancelación según visibilidad; decidir entre reutilizar contenido o liberarlo al ocultarse con base en latencia y memoria. Podar identidades excluidas que ya no se usan. No describir ventanas retenidas como fuga sin evidencia de crecimiento.

**Validación:** 100 ciclos de abrir/cerrar historial, Quick Paste y ajustes; comprobar meseta de memoria y ausencia de búsquedas/monitores ocultos. Considerar que el proceso puede conservar páginas del allocator aunque se liberen objetos; complementar memoria del proceso con inspección de objetos vivos.

### ENERGY-01 — Captura en reposo

**Evidencia:** `ClipboardMonitor.start` usa un timer de 0,45 s en `.common`, sin tolerancia explícita; equivale nominalmente a unas 2,22 comprobaciones/s. Ya consulta `changeCount` antes de obtener datos y detiene el monitor al pausar.

**Propuesta:** medir coste real y evaluar tolerancia que permita agrupar despertares. No aumentar mucho el intervalo sin medir demora y copias intermedias perdidas; el muestreo del pasteboard no es un registro exhaustivo de eventos. Cualquier adaptación debe respetar la captura en segundo plano.

**Validación:** reposo de diez minutos, copia frecuente, pausa, suspensión/reactivación; comparar CPU/despertares y latencia de captura. Mantener P3 si su coste resulta marginal.

### PKG-01 — Dependencias de recursos y salida de distribución

**Evidencia:** `make app` depende de `build` e `Info.plist`, pero copia `Resources/AppIcon.icns` sin declararlo como dependencia ni generar el icono. `icon` es `.PHONY` y recompila siempre que se invoca. `output/` mezcla el `.app` con catálogos y productos intermedios (3.680 KiB asignados en total, frente a 3.000 KiB del `.app`). El paquete actual solo contiene el ejecutable, icono, plist y firma; los intermedios no están dentro del `.app`.

**Propuesta:** regla de archivo para el `.icns` con dependencias en fuentes y variantes PNG; separar intermedios de la salida distribuible; generar un archivo que contenga únicamente el `.app` y los documentos de distribución que correspondan. Mantener la firma como último paso tras todas las modificaciones. No confundir limpiar cachés locales con reducir el tamaño de la aplicación instalada.

**Validación:** construir desde checkout limpio con recursos disponibles; modificar un PNG y verificar regeneración; repetir sin cambios y comprobar que el icono no recompila. Inspeccionar contenido del paquete y verificar firma. Preservar identificadores y requisitos TCC distintos de la variante Xcode; no unificarlos como una supuesta optimización.

### PKG-02 — Ajustes Release y símbolos

**Evidencia:** SPM ya usa `-c release` en Makefile. Xcode Release ya declara `wholemodule` y `-O`, pero mantiene `ENABLE_TESTABILITY = YES` (`project.pbxproj:122`). No hay paso explícito de stripping en `make app`; esto no demuestra que el binario carezca de stripping ni qué opciones efectivas aplica el toolchain. `make run` y `xcode-build` usan Debug: no sirven como baseline de Release.

**Propuesta:** inspeccionar configuración efectiva y secciones del Mach-O antes de tocar flags. Evaluar desactivar testabilidad en la variante de distribución, conservar símbolos de diagnóstico fuera del paquete y comparar optimización de tamaño frente a velocidad. Verificar primero si las pruebas Release necesitan `@testable`. Medir arranque y rutas críticas además del tamaño.

**Validación:** matriz de configuración original/propuesta, mismo código y arquitectura; tamaño, arranque, búsquedas y captura; símbolos suficientes para diagnosticar fallos y firma válida después de empaquetar. Definir si se requiere arm64, Intel o universal según distribución; no adelgazar un universal eliminando soporte requerido. Por el paquete pequeño observado, posponer si no aporta ahorro material.

## Escenarios mínimos de medición posterior

| Escenario | Datos sintéticos / acción | Métricas principales |
| --- | --- | --- |
| Reposo | App iniciada, UI cerrada, diez minutos | CPU, despertares, memoria estable |
| Historial típico | 200 entradas de texto pequeño, algunas imágenes/enlaces | Apertura, selección y búsqueda p50/p95 |
| Historial grande | 2.000 entradas y consultas sin coincidencias | CPU, latencia, bytes leídos/escritos |
| Caché excedida | Texto extraído agregado por encima de 32 MiB | Hit/miss, tiempo frío/caliente y memoria |
| Captura múltiple | 1/10/20 elementos, cada uno cerca de límites | Pico de memoria, cola pendiente, UI |
| Imagen grande | Muchos píxeles con archivo comprimido bajo límite | Pico de decodificación, tiempo de miniatura |
| HTML extremo | Delimitadores sin cierre, N/2N/4N | Escalado, cancelación, espera del pegado |
| Limpieza/retención | Bajar límite, borrar y deshacer, solo fijados | Durabilidad, CPU, I/O y liberación de cachés |
| Ciclo UI | Abrir/cerrar 100 veces, navegar imágenes | Objetos vivos, memoria retenida, tareas activas |
| Distribución | Build Release limpio e incremental | Tiempo de build, tamaño, contenido y firma |

Usar directorios temporales, UserDefaults aislados y pasteboards de prueba. Para p95, reunir al menos 30 repeticiones de acciones cortas y reportar dispersión; para reposo y picos prolongados, al menos tres corridas. Diferenciar caché de la aplicación vacía de caché del sistema operativo fría. Mantener fixtures y configuración iguales antes/después.

## Orden y entrega a otros agentes

1. PERF-00: registrar línea base y estado exacto del árbol; revisar pruebas existentes sin asumir que están validadas por este documento.
2. SEARCH-01: mejora aislada de alta relevancia, con reproducción sintética del coste cuadrático.
3. PERF-01 + MEM-01 + MEM-02: acordar contratos de almacenamiento y presupuestos; integrar juntos para no desplazar el bloqueo a una cola ilimitada.
4. MEM-03 + STORE-01: ajustar lectura y commits sobre el contrato anterior; compartir responsable de `HistoryStore`.
5. UI-01 + SEARCH-02 + LIFE-01: reducir trabajo repetido y retención, medir antes de añadir cachés.
6. PKG-01: puede desarrollarse de manera independiente si se asignan agentes posteriormente; un integrador coordina cambios del proyecto Xcode.
7. ENERGY-01 y PKG-02: abordar solo si las mediciones justifican su coste.

Cada entrega debe incluir: archivos modificados, comportamiento preservado, benchmark antes/después, pruebas relevantes, riesgos pendientes y decisión de aceptar o descartar la optimización. Registrar fuentes y pruebas nuevas tanto en SPM como en el proyecto Xcode de referencias explícitas. Este documento no autoriza a sobrescribir trabajo local ni requiere crear agentes ahora.

## Opciones que conviene posponer

- Migrar a SQLite/FTS: evaluar solo si las mejoras de I/O y búsqueda no alcanzan los objetivos; implica migración, recuperación y revisar semántica de búsqueda por subcadena.
- Comprimir todos los payloads: intercambia disco por CPU, memoria y latencia; PNG/PDF y otros formatos pueden ofrecer poco ahorro adicional.
- Cachear todo el historial o todos los originales: contradice el objetivo de memoria acotada.
- Reescribir vistas o sustituir SwiftUI: las listas ya son lazy; primero eliminar I/O de `body` y medir.
- Reducir iconos o eliminar frameworks por intuición: el icono incluido es pequeño y enlazar frameworks del sistema no equivale a empaquetarlos completos.

## Estado de la evaluación original

Completado: inspección del código, configuración y artefactos existentes; priorización y tickets con criterios de aceptación. Pendiente para implementación: baseline actual de runtime y memoria, reproducción instrumentada de casos extremos, builds comparables y validación funcional. No hay ahorros medidos ni optimizaciones implementadas en esta entrega.


La descripción anterior conserva la evidencia y el estado de la evaluación inicial. Para el estado actualizado de cada ticket y las mediciones posteriores, consultar [Implementación por fases](performance/implementacion-2026-10-19.md).

La continuación con mediciones de memoria, búsquedas con UI, ciclos de ventanas y símbolos está en [Validación de runtime y símbolos](performance/validacion-runtime-y-simbolos.md).
