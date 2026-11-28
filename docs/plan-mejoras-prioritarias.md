# Plan de desarrollo: mejoras de uso diario

Estado: histórico. Las cuatro mejoras descritas están implementadas. El [README actual](../README.md) documenta las funcionalidades, el uso y la arquitectura vigentes. Se conserva el plan original como referencia de alcance, decisiones y criterios de aceptación. Las descripciones del punto de partida y las instrucciones de delegación corresponden a esa etapa.

## 1. Objetivo y alcance

Implementar cuatro mejoras de prioridad alta manteniendo el flujo de copiar, consultar el historial y pegar:

1. Pegar sin formato.
2. Buscar en el texto completo guardado.
3. Acceder a una vista de elementos fijados.
4. Pausar temporalmente la captura desde la barra de menú.

Las nuevas acciones serán opcionales. Conservar el pegado normal, el orden cronológico predeterminado, los filtros actuales, los datos guardados y los límites de almacenamiento. Mantener macOS 13 y Swift 6 como base. Los textos visibles de la app deben continuar en inglés, como indica README.md.

Fuera de este alcance: alias, atajos globales configurables, selector de aplicaciones excluidas, deshacer borrados, OCR, búsqueda dentro de PDFs, sincronización y rediseño general. El texto completo para búsqueda y pegado se leerá internamente; ampliar la vista previa y corregir su contador de caracteres queda como tarea posterior.

## 2. Punto de partida que debe conocer cada responsable

- `Services/ClipboardCapture.swift`: conserva representaciones originales, pero limita el extracto visible a 180 caracteres. RTF se trata actualmente como UTF-8 en la creación del extracto; esa lectura no debe reutilizarse para obtener texto limpio.
- `Services/HistoryStore.swift`: guarda catálogo, representaciones y miniaturas; deduplica por fingerprint y conserva `isPinned`. Actualmente su interfaz está aislada a MainActor.
- `Views/ClipboardHistoryView.swift`: contiene el filtro compartido, la fila utilizada por las dos ventanas y el manejo de teclado del historial.
- `Views/QuickPastePanelView.swift`: utiliza el mismo filtro y la fila compartida; tiene su propio manejo de teclado.
- `Services/QuickPasteServices.swift`: restaura todas las representaciones al portapapeles y contiene el coordinador del panel rápido.
- `ClipboardAppModel.swift`: coordina captura, restauración del portapapeles y pegado a la aplicación anterior.
- `ClipboardSettings.swift`: persiste el interruptor de captura. No tiene todavía un estado de pausa temporal.
- `Views/MenuBarPopoverView.swift`: muestra el estado de captura como indicador; no ofrece un control para pausarla.
- `Services/AppPresentation.swift`: construye el popover y las ventanas; será necesario actualizar la inyección de dependencias.
- El proyecto utiliza Swift Package Manager y un proyecto Xcode con referencias explícitas. Todo archivo nuevo de código o pruebas debe registrarse también en el target correspondiente de Xcode.

Hay cambios locales previos en `LDClipboardApp.swift`, `ClipboardHistoryView.swift`, `QuickPastePanelView.swift`, `project.pbxproj` y un archivo nuevo `ClipboardRowClickTests.swift`. Antes de desarrollar, el integrador debe incorporarlos a una base acordada sin descartarlos. En particular, preservar: un clic selecciona inmediatamente; doble clic pega una sola vez al soltar; arrastrar o soltar fuera no pega.

## 3. Organización y dependencias

Los nombres siguientes identifican roles de trabajo; no se han creado agentes ni chats.

| Entregable | Responsable sugerido | Dependencia | Complejidad relativa |
| --- | --- | --- | --- |
| BASE: contratos y extracción de texto | Integrador | Base local acordada | Media |
| ALTA-01: pegado sin formato | Desarrollo A | BASE | Media |
| ALTA-02: búsqueda completa | Desarrollo B | BASE | Media/alta |
| ALTA-03: vista de fijados | Desarrollo B o integrador | ALTA-02 integrada | Baja/media |
| ALTA-04: pausa temporal | Desarrollo C | BASE | Media |
| Cierre: integración y regresión | Integrador | Las cuatro funcionalidades | Media |

Secuencia recomendada:

1. Registrar el estado inicial y ejecutar las pruebas existentes. Documentar cualquier fallo previo.
2. Integrar BASE y acordar firmas de los servicios compartidos.
3. Desarrollar en paralelo los servicios y pruebas de ALTA-01, ALTA-02 y ALTA-04 en ramas separadas, si se dispone de varios responsables.
4. Integrar los cambios de UI de ALTA-02 y después ALTA-01. Cada rama posterior debe actualizarse sobre la base integrada antes de modificar las vistas compartidas.
5. Implementar ALTA-03 sobre esas vistas ya actualizadas; integrar después ALTA-04 y ejecutar la regresión conjunta.

Usar una rama por entregable con prefijo `codex/`. No editar las mismas vistas simultáneamente en un checkout compartido. El integrador debe coordinar los cambios de `ClipboardAppModel.swift`, `AppPresentation.swift`, `project.pbxproj` y README.md. Cada entrega debe compilar y pasar sus pruebas de forma independiente sobre su base declarada.

## 4. BASE: contratos comunes

### Trabajo

1. Crear un servicio compartido, por ejemplo `Services/ClipboardTextService.swift`, para extraer texto de las representaciones existentes.
2. Priorizar texto plano; si no existe, decodificar RTF o HTML mediante un decodificador apropiado. Para enlaces, permitir la representación URL como último recurso. No convertir imágenes ni archivos a texto.
3. Conservar saltos de línea, Unicode, espacios y tabulaciones. No aplicar trim ni otras transformaciones silenciosas al texto que se pegará. La normalización para búsqueda será independiente.
4. Diseñar el acceso a payloads de modo que la búsqueda no haga lecturas de disco dentro de `body`, propiedades calculadas de SwiftUI o el hilo principal. Obtener descriptores inmutables desde HistoryStore y efectuar lectura/procesamiento mediante un servicio con aislamiento explícito compatible con Swift 6.
5. Si alguna API de decodificación exige aislamiento específico, respetarlo y medir su impacto. No silenciar advertencias de concurrencia con anotaciones inseguras.
6. Definir el contrato conceptual `PasteMode = original | plainText`, con valor original por defecto, y propagarlo por los callbacks de uso hasta el modelo. BASE debe conservar el comportamiento visible existente.
7. Definir resultados distinguibles: texto disponible, contenido no textual y error de lectura/decodificación. Un payload ausente no debe provocar un cierre ni borrar el elemento.

### Decisiones de compatibilidad

- Leer las representaciones guardadas sin introducir campos obligatorios en `ClipboardEntry` ni reconstruir el historial del usuario.
- Reutilizar el mismo extractor en ALTA-01 y ALTA-02. Un único responsable es dueño de este archivo; las ampliaciones se coordinan con él.
- Hacer inyectables la ubicación de almacenamiento, el portapapeles y las dependencias temporales que necesiten pruebas.

### Aceptación y pruebas

- Extraer texto completo de texto plano, RTF y HTML; preservar caracteres acentuados, emojis y saltos de línea.
- Extraer enlaces sin incluir etiquetas HTML o sintaxis RTF.
- Manejar representaciones vacías, corruptas y ausentes con resultados controlados.
- Abrir un catálogo anterior sin migración destructiva y mantener el pegado normal.

## 5. ALTA-01: pegar sin formato

### Experiencia esperada

- `Enter`, doble clic y las acciones actuales mantienen el pegado original.
- `Shift+Enter` ejecuta el pegado sin formato para un elemento textual seleccionado, tanto en historial como en Quick Paste.
- Añadir `Paste as Plain Text` al menú contextual y una acción secundaria junto al pegado del detalle. No añadir otro botón permanente a cada fila.
- Deshabilitar la acción para imágenes, PDFs y archivos, aunque tengan una representación auxiliar de texto. Habilitarla para textos y enlaces con texto extraíble.
- Si el pegado automático está desactivado o falta el permiso de Accesibilidad, copiar el texto limpio y mostrar el mismo tipo de indicación de pegado manual que ya utiliza la app.

### Tareas técnicas

1. Usar el extractor de BASE para obtener el contenido completo antes de modificar el portapapeles.
2. Ampliar `ClipboardPasteboardService.write` para seleccionar el modo. En modo plainText, escribir únicamente texto plano; en original, conservar la ruta actual de representaciones.
3. Propagar el modo por `ClipboardAppModel`, coordinadores, ambas vistas y acciones del detalle/menú contextual.
4. Actualizar los monitores de teclado para `Shift+Enter`, incluyendo Return y Enter numérico. Consumir el evento una sola vez y respetar los diálogos de confirmación.
5. Deshabilitar temporalmente la acción mientras se prepara el contenido para evitar dobles pegados. Mantener la aplicación destino capturada antes de presentar la UI.
6. Evitar que la escritura propia del texto transformado cree otra entrada o sustituya la procedencia del original. Registrar el changeCount de la escritura propia y omitir solo ese cambio al monitorizar; nunca ignorar una copia externa posterior.
7. Mantener `pasteCount` y `lastPastedAt` sobre la entrada original, actualizándolos una sola vez cuando la escritura al portapapeles se complete.
8. Si falla la extracción, conservar el portapapeles actual y mostrar un error. Si falla la escritura, no contabilizar el uso ni intentar el pegado automático.

### Criterios de aceptación

- Un fragmento con negritas, colores o enlaces se pega como texto limpio, con el contenido íntegro.
- Un texto de más de 180 caracteres se pega completo, también con saltos de línea y emojis.
- La entrada original conserva sus representaciones y puede pegarse posteriormente con formato.
- `Enter` y doble clic siguen funcionando igual. `Shift+Enter` no ejecuta además el pegado normal.
- Una imagen o archivo nunca se transforma accidentalmente en una ruta o descripción textual.
- El modo sin formato no genera duplicados por recaptura de una escritura propia.

### Pruebas requeridas

- Portapapeles de prueba aislado: comprobar tipos escritos en modo original y plainText, contenido completo y error antes de limpiar el portapapeles.
- Modelo/monitor: una actualización del contador por operación; omisión de una escritura propia y captura de una copia externa inmediatamente posterior.
- Prueba manual: aplicación destino con editor enriquecido; pegado automático activado/desactivado; permiso concedido/ausente; atajo en ambas ventanas.

### Archivos principales

`Services/QuickPasteServices.swift`, `ClipboardAppModel.swift`, `Services/AppPresentation.swift`, `Views/ClipboardHistoryView.swift`, `Views/QuickPastePanelView.swift` y, para evitar recapturas propias, `Services/ClipboardMonitor.swift`.

## 6. ALTA-02: búsqueda en texto completo

### Experiencia esperada

El buscador actual debe encontrar palabras en cualquier parte del texto guardado, también en entradas anteriores a esta versión. Conservar la búsqueda por título, aplicación, nombre/ruta de archivo y los filtros por tipo. Mantener coincidencia parcial sin distinguir mayúsculas y minúsculas; no introducir búsqueda aproximada ni nueva sintaxis.

### Tareas técnicas

1. Crear un servicio de búsqueda que combine metadatos actuales con el texto completo obtenido por BASE. Las vistas enviarán una consulta y recibirán resultados; no leerán payloads directamente.
2. Aplicar primero los filtros por tipo y, cuando exista ALTA-03, por fijados, para reducir candidatos.
3. Para consulta vacía, devolver inmediatamente las entradas en el orden actual sin cargar texto completo.
4. Añadir un debounce inicial de 150 ms para escritura, cancelar consultas anteriores y publicar resultados únicamente si la consulta y versión del historial siguen vigentes.
5. Usar una caché de texto derivado en memoria con presupuesto inicial de 32 MiB e invalidación por ID/fingerprint. Una expulsión de caché debe causar una nueva lectura cuando corresponda, nunca un falso resultado negativo.
6. Construir la caché de manera perezosa. No volcar el contenido completo en `history.json`, multiplicar el tamaño persistido ni leer todos los payloads al arrancar.
7. Actualizar resultados al capturar, eliminar, limpiar o cambiar fijados. Cancelar trabajos de una ventana cerrada y descartar resultados de elementos eliminados durante la búsqueda.
8. Reutilizar la lógica en las dos ventanas. Durante una búsqueda en curso, mostrar un indicador discreto y evitar que Enter pegue un resultado que pertenece a una consulta anterior.
9. Distinguir historial vacío, búsqueda en curso y ausencia de coincidencias. Si un payload está ausente/corrupto, conservar coincidencias por metadatos y comunicar de forma discreta que la búsqueda de contenido quedó incompleta.
10. Documentar que se busca solo en representaciones guardadas: los contenidos omitidos por límites de captura no pueden recuperarse con esta función.

### Criterios de aceptación

- Encontrar una palabra ubicada después del carácter 180 y otra cerca del final de un texto largo.
- Buscar correctamente en texto plano, RTF y HTML ya guardados, sin reescribir el catálogo ni volver a copiar cada elemento.
- Mantener coincidencias por aplicación y archivo, y el comportamiento actual del filtro Files que incluye PDF.
- Escribir rápidamente una consulta distinta sin ver resultados tardíos de la consulta anterior.
- No bloquear navegación, escritura o cierre de la ventana durante lecturas.
- No aumentar indefinidamente el consumo de memoria al explorar un historial grande.

### Pruebas requeridas

- Extender `ClipboardHistoryFilterTests` y añadir pruebas del servicio: texto completo, catálogo anterior, Unicode, mayúsculas, tipos combinados y consulta vacía.
- Forzar consultas que terminan fuera de orden y verificar que solo se publica la vigente; probar borrado durante una búsqueda y cierre/cancelación.
- Forzar expulsión de caché y comprobar que la entrada sigue siendo localizable.
- Payload ausente/corrupto: sin cierre, con búsqueda por metadatos y estado incompleto identificable.
- Medición con 200 y 2.000 entradas de tamaños representativos, más algunas cercanas al límite permitido. Registrar hardware, tamaños, latencia en frío/caliente y memoria. Objetivo inicial: respuesta caliente dentro de 300 ms, incluido debounce, en el conjunto representativo; las búsquedas en frío deben mantener la UI interactiva. Documentar resultados, sin asumir que el objetivo se cumple.

### Archivos principales

Nuevo `Services/ClipboardSearchService.swift`, extractor de BASE, acceso a payloads en `Services/HistoryStore.swift` y las dos vistas de historial. Extraer `ClipboardHistoryFilter` a un archivo propio si simplifica compartirlo, sin hacer una reorganización general del proyecto.

## 7. ALTA-03: vista de fijados

### Experiencia esperada

- Añadir un control `Pinned` independiente del filtro por tipo en historial y Quick Paste.
- Combinar filtros mediante intersección: fijados + tipo + búsqueda.
- Conservar el orden cronológico dentro de la vista de fijados. La vista general mantiene el orden actual.
- Mantener el filtro durante la sesión de la ventana y comenzar en la vista general al abrir una nueva sesión.
- Si todavía no hay fijados, explicar cómo fijar un elemento. Si hay fijados pero ninguno coincide con los filtros, mostrar ausencia de coincidencias.

### Tareas técnicas

1. Añadir el criterio `pinnedOnly` al contrato de búsqueda/filtro integrado por ALTA-02, con false por defecto.
2. Añadir el control con estado visible, accesibilidad y estilo consistente con la barra existente, sin ampliar las dimensiones de las ventanas.
3. Al cambiar de filtro, conservar la selección si sigue siendo visible; en caso contrario seleccionar la primera coincidencia, o ninguna si la lista queda vacía.
4. Al desfijar el elemento seleccionado desde la vista Pinned, retirarlo de esa vista y mover la selección a la siguiente posición válida. No eliminarlo del historial.
5. Reutilizar `isPinned` y `HistoryStore.setPinned`; no añadir otra lista persistida ni cambiar la retención.
6. Mantener la búsqueda enfocada y la navegación por flechas después de alternar el filtro.

### Criterios de aceptación y pruebas

- Un elemento fijado sigue fijado después de reiniciar y aparece en Pinned.
- Fijados + Text + una consulta devuelve únicamente la intersección correcta.
- Desfijar el último resultado produce un estado vacío correcto, sin selección inválida ni pegado de un elemento oculto.
- Limpiar no fijados conserva los fijados; limpiar todo sigue incluyendo fijados y conserva su confirmación actual.
- Agregar casos combinados a las pruebas de búsqueda/filtro y verificar selección al fijar/desfijar.
- Probar manualmente ambas ventanas, tema claro/oscuro y ancho mínimo del historial.

### Archivos principales

Filtro/servicio de búsqueda integrado por ALTA-02, `Views/ClipboardHistoryView.swift`, `Views/QuickPastePanelView.swift` y sus pruebas.

## 8. ALTA-04: pausa temporal desde el menú

### Experiencia esperada

- El indicador de captura del popover permite elegir `Pause for 5 Minutes`, `Pause for 15 Minutes` o `Pause for 1 Hour`.
- Durante la pausa, mostrar `Paused until …` y `Resume Now`, con hora local del sistema.
- La captura se reanuda automáticamente al vencer el plazo. Consultar historial y pegar continúa funcionando durante la pausa.
- La pausa se conserva al cerrar/reabrir la app. Si ya venció al abrirla, iniciar captura según el interruptor general.
- El interruptor `Save copied content` de Ajustes mantiene autoridad: desactivarlo cancela la pausa y deja la captura apagada indefinidamente. Las opciones temporales están deshabilitadas cuando ese interruptor está apagado.
- Ajustes debe mostrar también el estado temporal para que un interruptor activado no parezca contradecir la captura pausada.

### Estado y responsabilidades

Persistir un nuevo `capturePausedUntil: Date?` en ClipboardSettings. Ausencia de clave significa que no hay pausa. No reutilizar `isCaptureEnabled = false` para representar una pausa temporal.

La regla de captura efectiva será:

```text
isCaptureEnabled && (capturePausedUntil == nil || now >= capturePausedUntil)
```

Las exclusiones por aplicación se siguen aplicando después. Centralizar el cálculo y la reconciliación en el modelo o un coordinador específico para evitar estados contradictorios entre menú, ajustes y monitor.

### Tareas técnicas

1. Añadir fecha persistida, operaciones de pausa/reanudación y reloj/scheduler inyectables para pruebas.
2. Al pausar, persistir la fecha y detener ClipboardMonitor inmediatamente; al cambiar duración, sustituir el plazo y cancelar la programación anterior.
3. Programar una comprobación al vencimiento y reconciliar también al iniciar la app, despertar el Mac, volver a primer plano y recibir cambios de hora del sistema.
4. Antes de procesar capturas, asegurar que el estado efectivo está reconciliado. Un callback tardío no debe capturar contenido durante la pausa.
5. Al reanudar, establecer el changeCount actual como base antes de monitorizar. El contenido copiado durante la pausa no debe incorporarse retroactivamente.
6. `Resume Now` borra la fecha y solo inicia el monitor si el interruptor general está activado. Una reanudación programada obsoleta nunca debe ignorar una desactivación manual.
7. Añadir callbacks y estado observable en StatusBarController/MenuBarPopoverView; ajustar el tamaño del popover solo si el nuevo contenido lo requiere.
8. Comunicar el estado con texto e icono, sin depender únicamente de color. Actualizar la hora indicada cuando cambia el plazo.

### Criterios de aceptación y pruebas

- Pausar durante 5, 15 y 60 minutos establece el plazo correcto y detiene capturas; el historial sigue disponible.
- Con reloj controlado, no capturar antes del plazo y reanudar al vencer sin usar esperas reales en las pruebas.
- Reabrir antes del plazo mantiene la pausa; reabrir después la elimina y aplica el interruptor general.
- Si el Mac duerme durante el vencimiento, reconciliar al despertar y omitir el contenido previo a la reanudación.
- Desactivar captura manualmente durante una pausa impide que el timer viejo vuelva a iniciarla.
- Cambiar duración y reanudar manualmente cancela callbacks anteriores; no se acumulan timers.
- Mantener exclusiones de aplicaciones después de reanudar.
- Probar ajustes y popover simultáneos, cambios de hora y comportamiento con reinicio de la app.

### Archivos principales

`ClipboardSettings.swift`, `ClipboardAppModel.swift`, `Services/ClipboardMonitor.swift`, `Services/AppPresentation.swift`, `Views/MenuBarPopoverView.swift`, `Views/SettingsView.swift` y pruebas del estado temporal. Coordinar con ALTA-01 cualquier modificación del monitor para no perder la supresión de escrituras propias.

## 9. Validación conjunta y entrega

### Verificaciones automatizadas

- Ejecutar `make test` y conservar las pruebas existentes de clics de fila.
- Ejecutar `make xcode-test` para verificar registro de fuentes y pruebas en Xcode, además del comportamiento hospedado en la app.
- Ejecutar `make build` para comprobar compilación release.
- Si un comando falla por el entorno, registrar la causa y los checks pendientes; no presentar esa validación como aprobada.

### Recorrido manual de regresión

1. Iniciar con historial anterior que incluya texto largo, RTF/HTML, enlaces, imagen, PDF y archivo.
2. Abrir con `⌘⇧V`, buscar una palabra posterior al carácter 180 y navegar con flechas.
3. Pegar original con Enter y sin formato con Shift+Enter; repetir en historial y Quick Paste.
4. Comprobar un clic, doble clic y arrastre; verificar que cada pegado ocurre una sola vez.
5. Fijar, filtrar Pinned, combinar búsqueda/tipo y desfijar el elemento seleccionado.
6. Pausar captura y copiar contenido externo: no debe guardarse. Buscar y pegar una entrada previa durante la pausa.
7. Reanudar, copiar nuevo contenido y comprobar captura normal sin incorporar lo copiado durante la pausa.
8. Reiniciar con una pausa vigente y verificar que se conserva; comprobar una pausa vencida y captura desactivada manualmente.
9. Repetir pegado sin permiso de Accesibilidad y con pegado automático desactivado.
10. Verificar límites de retención, deduplicación, limpieza con/sin fijados, temas y exclusiones existentes.

### Entregables por responsable

- Cambio revisable limitado a su ticket y base/commit de partida identificado.
- Descripción del comportamiento añadido, decisiones relevantes y compatibilidad con datos anteriores.
- Pruebas añadidas, comandos ejecutados y resultados reales.
- Evidencia breve de UI para las acciones nuevas y lista de casos manuales comprobados.
- Limitaciones pendientes explícitas, si existen; no cerrar el ticket con criterios incumplidos.

El integrador actualiza README.md, registra los archivos nuevos en Xcode, resuelve conflictos de interfaces y comprueba el recorrido conjunto. La entrega de desarrollo queda completa con los cuatro tickets integrados, datos anteriores conservados y validaciones documentadas. Instalar en la ubicación habitual del usuario o publicar una versión queda fuera de este plan.

## 10. Instrucciones listas para delegar

Enviar a cada responsable el documento completo junto con el bloque correspondiente; el documento contiene los contratos y criterios vinculantes.

### Desarrollo A — ALTA-01

Implementa ALTA-01 sobre BASE integrada. Añade Paste as Plain Text y Shift+Enter en las dos ventanas utilizando el extractor compartido. Conserva el pegado original, la aplicación destino y las interacciones actuales de filas. Verifica copia manual sin permiso, integridad de las representaciones, contador único y ausencia de recaptura propia. Coordina los cambios en ClipboardMonitor con ALTA-04 y los de vistas con el integrador. Entrega código, pruebas y evidencia de los criterios del ticket.

### Desarrollo B — ALTA-02, después ALTA-03

Implementa primero ALTA-02 sobre BASE integrada: búsqueda completa local, compatible con payloads anteriores, asíncrona, cancelable y con caché acotada. Conserva los campos de búsqueda y filtros existentes. Entrega mediciones y pruebas de consultas fuera de orden, expulsión de caché y errores de payload. Después de integrar esa entrega y los cambios de UI de ALTA-01, implementa ALTA-03 reutilizando el contrato de filtros y preservando la selección. Entrega cada funcionalidad por separado.

### Desarrollo C — ALTA-04

Implementa ALTA-04 sobre BASE integrada. Usa un plazo persistido separado del interruptor general; centraliza el estado efectivo de captura. Añade control en el popover y estado coherente en Ajustes. Verifica vencimiento, reinicio, suspensión del Mac, desactivación manual y ausencia de captura retroactiva mediante reloj controlado. Coordina cambios de modelo, presentación y monitor con el integrador. Entrega código, pruebas y evidencia de los criterios del ticket.

### Integrador

Acuerda y preserva la base con cambios locales, implementa BASE y coordina los contratos compartidos. Integra en el orden de la sección 3, actualiza las ramas dependientes, registra fuentes/pruebas en Xcode y actualiza README.md. Ejecuta la validación automatizada y el recorrido conjunto. No des por completada una entrega con fallos de compatibilidad, pruebas pendientes sin documentar o criterios de aceptación incumplidos.
