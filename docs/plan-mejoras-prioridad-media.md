# Plan de desarrollo: mejoras de prioridad media

Estado: histórico. Las cuatro mejoras descritas están implementadas. El [README actual](../README.md) documenta las funcionalidades, el uso y la arquitectura vigentes. Se conserva el plan original como referencia de alcance, decisiones y criterios de aceptación. Las descripciones del punto de partida y las instrucciones de delegación corresponden a esa etapa.

## 1. Objetivo y alcance

Implementar las cuatro mejoras de prioridad media identificadas en la revisión:

1. Nombres personalizados para elementos fijados.
2. Atajo global configurable.
3. Selector de aplicaciones excluidas de la captura.
4. Deshacer la eliminación individual de una entrada.

Mantener el flujo actual de copiar, buscar y pegar, macOS 13, Swift 6, almacenamiento local y textos de interfaz en inglés. Conservar las mejoras de prioridad alta: pegado sin formato, búsqueda completa, filtro Pinned y pausa temporal. El plan anterior está en `docs/plan-mejoras-prioritarias.md`.

Fuera de alcance: carpetas, etiquetas múltiples, expansión automática de abreviaturas, varios atajos globales, escaneo del contenido para detectar secretos, borrado retroactivo al excluir aplicaciones, papelera permanente, deshacer limpieza masiva, recuperación de archivos originales eliminados en Finder, sincronización y rediseño general.

## 2. Base actual y preparación

La inspección actual encuentra código local de las mejoras de prioridad alta, incluyendo `ClipboardTextService`, `ClipboardSearchController`, `CapturePauseCoordinator`, callbacks de pegado asíncronos y el filtro Pinned. Eso identifica interfaces existentes; no certifica aquí que la implementación esté validada ni publicada.

Antes de iniciar:

1. Revisar `git status` y acordar una base que preserve todos los cambios locales, incluidos archivos nuevos de servicios, pruebas y documentación. No sobrescribirlos ni reconstruir funcionalidades a partir de la descripción antigua.
2. Ejecutar las pruebas existentes y documentar fallos previos. Registrar el commit/base de cada entrega.
3. Confirmar las interfaces reales del plan de prioridad alta y resolver sus pendientes de integración antes de modificar las mismas áreas.
4. Usar carpetas temporales, UserDefaults de prueba y portapapeles aislados para pruebas; no usar el historial personal como fixture.
5. Registrar cada fuente y prueba nueva en Xcode además de Swift Package Manager. El proyecto Xcode utiliza referencias explícitas.

Puntos de extensión existentes:

| Área | Situación actual | Consecuencia |
| --- | --- | --- |
| `Models/ClipboardEntry.swift` | Tiene `isPinned`; no tiene nombre personalizado | Añadir metadato opcional compatible con catálogos antiguos |
| `Services/HistoryStore.swift` | `delete` elimina inmediatamente representaciones y miniatura | Deshacer requiere cambiar el ciclo de vida del almacenamiento |
| `Services/QuickPasteServices.swift` | `GlobalHotKeyManager.register()` fija Command+Shift+V | Parametrizar registro y tratamiento de errores |
| `ClipboardSettings.swift` | Persiste habilitación del atajo y lista de bundle IDs | Conservar ambas preferencias y añadir configuración compatible |
| `Views/SettingsView.swift` | Excluir apps exige escribir un bundle ID | Añadir selección nativa y resolver nombre/icono |
| Búsqueda | Usa metadatos, texto completo y caché derivada | Incorporar nombre personalizado sin invalidar innecesariamente texto |
| Vistas de historial | Cada ventana maneja selección, teclado y borrados | Compartir estado de deshacer y respetar campos de edición |

Preservar las interacciones de filas: un clic selecciona inmediatamente; doble clic pega una vez al soltar; arrastrar o soltar fuera no pega. Mantener Enter, Shift+Enter, Escape y los atajos de eliminación fuera de los nuevos editores.

## 3. Reparto del trabajo y orden

Los responsables son roles sugeridos para delegación posterior.

| Ticket | Responsable sugerido | Dependencia | Complejidad relativa |
| --- | --- | --- | --- |
| MEDIA-01: nombres personalizados | Desarrollo A | Búsqueda y Pinned de prioridad alta integrados | Media |
| MEDIA-02: atajo configurable | Desarrollo B | Base acordada | Media |
| MEDIA-03: selector de exclusiones | Desarrollo C | Configuración y pausa integradas | Baja/media |
| MEDIA-04: deshacer eliminación | Desarrollo A o integrador | MEDIA-01 integrada | Alta |
| Cierre: integración y regresión | Integrador | Cuatro tickets | Media |

Secuencia recomendada:

1. Acordar base, contratos y pruebas iniciales.
2. Desarrollar MEDIA-01 y los servicios de MEDIA-02/MEDIA-03 en paralelo si hay responsables disponibles, mediante ramas/checkouts separados.
3. Integrar MEDIA-01. Integrar después MEDIA-02 y actualizar la rama de MEDIA-03 antes de editar conjuntamente `SettingsView.swift` y `ClipboardSettings.swift`.
4. Implementar MEDIA-04 sobre la base con nombres ya integrados, para que deshacer conserve el nuevo metadato desde el inicio.
5. Ejecutar regresión conjunta y actualizar documentación.

Usar ramas con prefijo `codex/`. Un integrador coordina archivos compartidos, registro Xcode, README y contratos. Si se usa un solo checkout, editar de forma secuencial; no asignar las mismas vistas a varios responsables simultáneamente.

## 4. MEDIA-01: nombres personalizados para fijados

### Comportamiento de producto

- En un elemento fijado, ofrecer `Set Name…` o `Rename…` desde el menú contextual y el detalle.
- Mostrar un editor breve con `Save` y `Cancel`, limitado a una línea y 80 caracteres de Swift, contando caracteres compuestos, no bytes.
- Recortar espacios al inicio/final. Rechazar saltos de línea. Un nombre vacío elimina el nombre personalizado y recupera el título generado; hacer explícita esa acción con `Remove Name` cuando ya exista un nombre.
- Mostrar el nombre como título principal en listas, detalle y popover. Conservar el extracto/contenido original accesible en el detalle.
- Buscar tanto por nombre como por contenido original. Cambiar el nombre no modifica lo que se pega ni el destino de Open Link/Show in Finder.
- Al desfijar, conservar el nombre y permitir editarlo/eliminarlo si ya existe. Para crear un nombre por primera vez, el elemento debe estar fijado.
- Permitir nombres repetidos: identifican entradas para el usuario, no son claves de almacenamiento.

### Tareas técnicas

1. Añadir `customName: String?` a ClipboardEntry con ausencia/nil compatible con el JSON anterior. Definir una propiedad de presentación compartida equivalente a `customName ?? preview.title`.
2. Añadir una operación de HistoryStore para validar, guardar y quitar nombres. No utilizar `preview.title` para almacenar el alias: actualmente también sirve para abrir enlaces.
3. Mantener ID, fingerprint, tipo, payloads, fecha de captura, pin y estadísticas al renombrar. Si falla la persistencia, conservar el estado anterior en memoria y mostrar el error.
4. Incluir `customName` en `ClipboardHistoryFilter.metadataMatches` y la ruta de búsqueda completa mediante documentos actualizados. Renombrar debe refrescar resultados de ambas ventanas sin reextraer el texto si su fingerprint no cambia.
5. Aplicar el título de presentación en ClipboardHistoryRow, detalles y CompactClipboardEntryRow. Revisar componentes realmente utilizados; no implementar solo en una fila antigua sin uso.
6. Compartir validación y editor entre historial y Quick Paste. Evitar nuevas dependencias externas para un formulario pequeño.
7. Mientras el editor esté activo, Enter guarda, Escape cancela y los monitores del historial no ejecutan pegar/borrar. Los atajos estándar de edición deben pertenecer al campo.
8. Mantener el nombre al volver a capturar contenido con el mismo fingerprint, al reiniciar y, después de MEDIA-04, al deshacer su eliminación.

### Criterios de aceptación

- Fijar una dirección, nombrarla `Home address` y encontrarla por ese nombre y por una palabra del contenido.
- Renombrar un enlace y comprobar que Open Link abre la URL original; el texto pegado conserva la URL original.
- Cancelar no cambia datos; quitar el nombre recupera el título automático.
- Reiniciar y recapturar el mismo contenido mantiene nombre, ID y pin sin duplicados.
- Renombrar con búsqueda activa actualiza coincidencias y selección correctamente, sin pegar una fila que dejó de ser visible.
- Catálogo sin `customName`, Unicode, límite de 80 caracteres y errores de guardado se manejan correctamente.

### Pruebas

- Codable y persistencia: catálogo anterior, round trip con/sin nombre y duplicado por fingerprint.
- Validación: espacios, vacío, nueva línea, 80/81 caracteres, emojis y caracteres combinados.
- Búsqueda: nombre + texto completo + tipo + Pinned; cambio de nombre durante consulta asíncrona.
- Interacciones: editor con Enter/Escape y ausencia de pegado/borrado por los monitores de fondo.
- Manual: ambas ventanas, popover, Open Link y pegado original/sin formato.

### Archivos principales

`Models/ClipboardEntry.swift`, `Services/HistoryStore.swift`, filtro y servicios de búsqueda, `Views/ClipboardHistoryView.swift`, `Views/QuickPastePanelView.swift`, `Views/MenuBarPopoverView.swift` y un editor compartido si resulta necesario.

## 5. MEDIA-02: atajo global configurable

### Comportamiento de producto

- En General, mostrar `Open Quick Paste` con el atajo vigente y una acción `Change…`.
- Conservar Command+Shift+V como valor inicial y la preferencia existente de habilitar/deshabilitar el atajo.
- Al editar, capturar únicamente la siguiente combinación mientras el control tiene foco. Mostrar símbolos y nombre de tecla legibles.
- Exigir una tecla válida acompañada de Command o Control; permitir Option y Shift adicionales. Rechazar modificadores solos, combinaciones de escritura normal y combinaciones reservadas conocidas.
- `Escape` cancela; `Reset to Default` propone el valor inicial y pasa por la misma validación/registro que cualquier cambio.
- Un conflicto o fallo de registro muestra un mensaje y mantiene el atajo anterior siempre que siga disponible. No prometer detectar todos los atajos de todas las aplicaciones.
- Cambiar el atajo no modifica Enter/Shift+Enter dentro del historial ni el Command+V utilizado para pegar en la aplicación destino.

### Contrato técnico

Definir un valor serializable `ShortcutConfiguration` con código físico de tecla y modificadores normalizados. Resolver la etiqueta visible según el layout de teclado actual; no persistir solo la cadena decorativa. Documentar que la posición física de la tecla es la identidad del atajo y probar el comportamiento al cambiar de layout.

Separar el valor en edición del valor confirmado. Conservar `isShortcutEnabled` como preferencia independiente. Si el atajo está apagado, validar sintaxis y guardar la propuesta sin registrarla; al activarlo, intentar registro y mostrar cualquier conflicto sin afirmar que quedó activo.

### Tareas técnicas

1. Persistir la configuración nueva en ClipboardSettings. Sin clave nueva, usar Command+Shift+V. Ante configuración corrupta, recuperar ese valor y registrar un diagnóstico, sin impedir el arranque.
2. Parametrizar GlobalHotKeyManager y sus errores. El mensaje debe identificar la combinación intentada en lugar de fijar el texto Command+Shift+V.
3. Crear un adaptador de registro inyectable para simular éxito, conflicto, baja y rollback sin capturar atajos del usuario en pruebas.
4. Definir reemplazo transaccional: validar primero, intentar el nuevo registro y confirmar preferencias solo al tener éxito. Preferir registrar el candidato antes de retirar el anterior si la API y los identificadores lo permiten; si es necesario retirarlo, restaurarlo ante fallo.
5. Hacer que intentar guardar la misma combinación sea una operación sin cambios. Liberar referencias y handlers anteriores correctamente; ignorar repeticiones de tecla que provoquen varias aperturas.
6. Si también falla restaurar el registro anterior, conservar la preferencia anterior pero mostrar que no existe un atajo activo. La app debe seguir accesible por la barra de menú.
7. Suspender la activación del atajo propio mientras se graba uno nuevo, y restaurarla al cancelar, perder foco o cerrar Ajustes. No instalar un capturador global permanente ni exigir un permiso nuevo para grabar una combinación local.
8. Actualizar los textos que muestran el atajo vigente en Settings, ayudas, accesibilidad y otras vistas. README explicará que Command+Shift+V es el predeterminado.

### Criterios de aceptación y pruebas

- Registrar una combinación válida abre Quick Paste una sola vez; la anterior deja de abrirlo tras confirmar.
- Cancelar, usar la misma combinación o cerrar el grabador no pierde el registro vigente.
- Simular conflicto al reemplazar y comprobar rollback, preferencias y mensaje correcto. Simular también fallo de rollback.
- Desactivar/activar y reiniciar conserva la combinación elegida y un estado activo/error veraz.
- Recuperar configuración ausente/corrupta de forma compatible y restablecer el valor inicial mediante la ruta normal.
- Probar validación de combinaciones, modificadores, teclado numérico y etiquetas en layouts español e inglés.
- Manual: foco del grabador, atajo mientras otra app está activa, repetición de tecla y pegado normal/sin formato.

### Archivos principales

`ClipboardSettings.swift`, `ClipboardAppModel.swift`, `Services/QuickPasteServices.swift`, `Views/SettingsView.swift`, modelo de combinación y componente de grabación nuevos. Extraer GlobalHotKeyManager a su propio archivo si facilita el cambio, sin reorganizar los demás servicios.

## 6. MEDIA-03: seleccionar aplicaciones excluidas

### Comportamiento de producto

- Sustituir la entrada técnica principal por `Add Application…`, que abre un selector nativo limitado a bundles `.app` y permite selección múltiple.
- Mostrar cada exclusión con icono y nombre; dejar el bundle ID como información secundaria o accesible desde un detalle.
- Conservar `Add by Bundle ID…` como opción avanzada para aplicaciones no instaladas o sin ruta resoluble.
- Persistir y comparar por bundle ID. No convertir la ruta, el nombre visible o el icono en la identidad de una exclusión.
- Si una app se desinstala o mueve, conservar la exclusión; mostrar nombre disponible o bundle ID y un icono genérico. La política sigue vigente si se reinstala con el mismo ID.
- Añadir/quitar una exclusión se aplica a las próximas capturas sin reiniciar. No borra entradas anteriores ni modifica el portapapeles actual.
- Explicar brevemente que la exclusión usa la aplicación que la app identifica como origen; no garantiza identificar extensiones de navegador, procesos auxiliares o cambios producidos en segundo plano.

### Tareas técnicas

1. Implementar un servicio de selección/resolución, por ejemplo `ApplicationIdentityService`, que reciba URLs elegidas, valide bundles y obtenga bundleIdentifier, nombre e icono.
2. Presentar NSOpenPanel desde Ajustes, sin iniciar las aplicaciones seleccionadas ni recorrer todo el disco. Permitir aplicaciones de /Applications, ~/Applications u otra ubicación elegida.
3. Tratar Cancel como ausencia de cambios. En selección múltiple, añadir las válidas, omitir duplicados y resumir las inválidas sin descartar selecciones correctas.
4. Reutilizar `ignoredBundleIdentifiers` y sus operaciones existentes. No cambiar el formato de preferencias ni normalizar IDs de una forma que rompa coincidencias previas.
5. Resolver apps previamente excluidas mediante servicios locales del sistema. Cualquier caché de nombres/iconos será derivada, reconstruible y separada de la política.
6. Evitar lecturas de bundles/iconos en cada render de SwiftUI. Refrescar al abrir Ajustes o después de cambios y usar placeholders durante resolución si hace falta.
7. Mantener la validación manual: recortar espacios, rechazar vacío y evitar duplicados. No exigir que exista instalada una app para aceptar un ID manual.
8. Verificar propagación inmediata al cierre de selección y convivencia con pausa temporal, captura apagada y reanudación. No inferir el origen a partir del nombre visible.

### Criterios de aceptación y pruebas

- Seleccionar dos aplicaciones, ver nombre/icono y comprobar que se guardan sus IDs correctos.
- Repetir una app ya excluida no duplica la fila. Cancelar no añade nada.
- Una app sin bundle ID produce un error manejable; una app no encontrada por una exclusión previa conserva esa política.
- Mantener IDs configurados con la versión anterior y poder eliminarlos o añadirlos manualmente.
- Mientras una app excluida está en primer plano, nuevas copias no entran al historial; quitarla permite capturas posteriores.
- Pausar/reanudar o cambiar el interruptor general no elimina ni ignora las exclusiones.

### Pruebas

- Servicio con resolutor inyectado y bundles temporales mínimos: ID válido, ausente, duplicado, nombre fallback y ruta inválida.
- UserDefaults aislado: lista anterior, añadir/quitar y persistencia sin depender del orden de resolución.
- Política de captura: origen excluido/no excluido, origen desconocido según comportamiento existente y convivencia con pausa.
- Manual: selector múltiple, cancelación, app movida/desinstalada, opción avanzada y ambas ubicaciones habituales.

### Archivos principales

`Views/SettingsView.swift`, `ClipboardSettings.swift`, nuevo servicio de identidad/resolución y componente de lista si hace falta. Revisar ClipboardMonitor/ClipboardAppModel para verificar la política dinámica; no modificar la atribución del origen como parte de este ticket.

## 7. MEDIA-04: deshacer eliminación individual

### Decisiones de producto

- Después de eliminar una entrada, retirarla inmediatamente de resultados y mostrar `Item removed` con `Undo` durante 8 segundos.
- Mantener una sola eliminación recuperable a nivel de HistoryStore/app. Si se elimina otra entrada, finalizar la anterior y ofrecer deshacer únicamente la más reciente.
- Compartir estado entre historial y Quick Paste. Cerrar una ventana no elimina la oportunidad; el plazo sigue corriendo y la otra ventana puede mostrarla.
- Al expirar o cerrar/reiniciar la app, la eliminación se vuelve definitiva; no ofrecer una papelera persistente ni recuperar eliminaciones de sesiones anteriores.
- Deshacer restaura contenido guardado, nombre, pin, fecha original y estadísticas sin escribir al portapapeles ni pegar.
- Ofrecer Command+Z en las ventanas de historial solo cuando el foco no pertenece a un editor de texto y existe una eliminación pendiente. En búsqueda, editor de nombres o grabador de atajos, conservar la función normal de edición.
- Limpieza masiva y borrado automático por retención siguen siendo definitivos. Una limpieza explícita cancela/finaliza antes cualquier eliminación pendiente, para que no pueda reaparecer contenido tras `Clear All`.

### Diseño de almacenamiento

La operación actual borra payloads y miniaturas inmediatamente. Guardar una copia de ClipboardEntry en memoria no basta para implementar deshacer.

Usar una zona temporal dentro de la raíz de almacenamiento, por ejemplo `PendingDeletion/<token>/`, en el mismo volumen. Mover allí las representaciones y miniatura mediante una transacción pequeña con manifiesto; no duplicar payloads en RAM ni mezclar esta zona con la Papelera de macOS. Mantener un único token con plazo y estado observable.

El manifiesto debe permitir reconciliar un cierre inesperado entre movimientos y escritura del catálogo. Al iniciar, antes de validar payloads, restaurar a sus ubicaciones los artefactos que todavía estén referenciados por el catálogo confirmado y purgar artefactos pendientes que ya no estén referenciados. No restaurar una entrada cuyo borrado quedó confirmado ni borrar un payload activo. Validar nombres/rutas del manifiesto para operar solo dentro de la raíz propia.

La secuencia exacta de movimientos y confirmación se documentará y probará antes de conectar la UI. No considerar la operación correcta únicamente porque la fila desapareció.

### Tareas técnicas

1. Crear operaciones compartidas equivalentes a `deleteWithUndo`, `undoLastDeletion` y `finalizePendingDeletion`, con reloj/scheduler y almacenamiento inyectables. El borrado definitivo seguirá disponible para limpieza y retención.
2. Preparar el manifiesto, mover artefactos y confirmar el catálogo con manejo de errores. Publicar el nuevo estado visible solo cuando la transacción pueda considerarse confirmada; ante fallo, restaurar coherencia y mostrar el error.
3. Mantener contabilidad de bytes reales: los payloads pendientes también ocupan espacio. Reutilizar el presupuesto de almacenamiento; si una nueva captura o reducción de límites necesita liberar espacio, finalizar primero la eliminación pendiente antes de expulsar otras entradas.
4. Restaurar modificando el catálogo vigente, no volcando una copia antigua del catálogo completo: no perder capturas, renombres o cambios de pin realizados después de eliminar.
5. Si durante esos 8 segundos se recaptura el mismo fingerprint, al deshacer fusionar con la entrada activa para evitar duplicados. Conservar el ID activo y sus payloads, la fecha de captura más reciente y su origen; combinar pin mediante OR y estadísticas sumando los contadores de ambas entradas y tomando la fecha de uso más reciente. Para nombres, preferir el nombre activo si existe y, si no, recuperar el eliminado. Finalizar los artefactos pendientes tras confirmar la fusión.
6. Antes de restaurar, planificar retención excluyendo de expulsión la entrada restaurada. Se pueden expulsar otras entradas no fijadas según la política normal; si no es posible cumplir límites, mostrar el motivo y conservar la opción pendiente hasta su plazo. No anunciar éxito para una entrada que vuelve a eliminarse inmediatamente.
7. Actualizar disponibilidad de referencias a archivos originales. Deshacer restaura las representaciones guardadas; no recrea un archivo externo que el usuario movió o eliminó en Finder.
8. Renovar resultados de búsqueda y cachés al borrar/restaurar. Cancelar o descartar resultados asíncronos obsoletos; un payload en traslado no debe publicarse como resultado utilizable.
9. Si la entrada restaurada coincide con búsqueda/filtros actuales, seleccionarla después de actualizar resultados. Si queda oculta por los filtros, mantenerlos y mostrar `Item restored`; no forzar una selección invisible ni cambiar Pinned.
10. Integrar feedback persistente durante el plazo: cambiar de selección, recibir otra copia o mostrar un aviso de pegado no debe esconder la única acción Undo. Al expirar, retirar el botón y liberar artefactos aunque ninguna ventana esté abierta.
11. Finalizar pendientes antes de limpiar historial desde cualquiera de sus puntos de entrada, incluidos Ajustes. Mostrar errores de limpieza; no ocultarlos con `try?` en rutas afectadas por el nuevo ciclo de vida.
12. Serializar operaciones de borrado, restauración, captura y limpieza en el propietario del almacenamiento. Si existe un pegado en preparación, impedir borrar su entrada durante la lectura o coordinar un snapshot seguro de sus representaciones.

### Criterios de aceptación

- Eliminar texto, enlace, imagen, PDF o referencia de archivo y deshacer dentro del plazo devuelve una entrada utilizable con las representaciones que estaban guardadas.
- Conservar nombre personalizado, pin, fingerprint y estadísticas, además de la búsqueda por contenido completo.
- Expirar 8 segundos elimina definitivamente los artefactos, sin timers acumulados; no depender de un evento de UI para limpiar.
- Dos eliminaciones consecutivas permiten recuperar solo la segunda; cerrar Quick Paste y abrir historial conserva la oportunidad mientras siga vigente.
- Recapturar contenido idéntico y deshacer produce una sola entrada conforme a la política de fusión.
- Limpiar todo durante el plazo impide restauraciones posteriores, incluso por un callback de timer viejo.
- Un fallo al mover, persistir o restaurar no pierde silenciosamente una entrada ni deja un catálogo apuntando a payloads inexistentes.
- Reiniciar tras una eliminación confirmada no la revive. Un cierre durante una operación incompleta no destruye payloads todavía activos.

### Pruebas

- HistoryStore con disco temporal: borrar/deshacer/expirar para todos los tipos, comparando bytes y miniatura.
- Reloj controlado: 7,9 segundos, vencimiento, cambio de eliminación, cierre de ventanas y callbacks antiguos; no usar esperas reales de 8 segundos.
- Recaptura por fingerprint, capturas distintas después del borrado, límites de espacio/conteo y restauración de fijados.
- Inyectar fallos en cada fase de la transacción y simular reinicio desde estados intermedios con fixtures de manifiesto/catálogo.
- Validar fusión con nombre activo/eliminado, pin y estadísticas diferentes; verificar contador sin doble suma ante reintento.
- Confirmar limpieza desde historial, Quick Paste y Ajustes con un pendiente, sin recuperación posterior.
- UI/teclado: Command+Z restaura fuera de editores; dentro de búsqueda/nombre conserva edición. Sin pegados ni cambio del portapapeles al restaurar.

### Archivos principales

`Services/HistoryStore.swift`, modelo/servicio de eliminación pendiente si se extrae, `Views/ClipboardHistoryView.swift`, `Views/QuickPastePanelView.swift`, `Views/SettingsView.swift`, coordinación de presentación y servicios de búsqueda donde necesiten invalidación. Reutilizar las dependencias temporales existentes si sus contratos sirven; no crear estados globales por ventana.

## 8. Riesgos de integración y controles

| Riesgo | Control requerido |
| --- | --- |
| Alias sustituye la URL usada para abrir enlaces | Metadato independiente y título de presentación; prueba de Open Link |
| Resultados de búsqueda ignoran un renombre o restauración | Nueva versión/documento de metadatos y descarte de consultas obsoletas |
| Cambio de atajo deja la app sin registro y muestra éxito | Sustitución con rollback y estado efectivo separado de la preferencia |
| Monitores de teclado pegan o borran mientras se edita | Prioridad de foco/editor y pruebas de Enter, Escape, Command+Z y borrado |
| Resolver una app elimina una exclusión no instalada | Bundle ID persistido como identidad; resolución solo de presentación |
| Deshacer recupera una fila sin contenido | Transacción de artefactos, manifiesto y pruebas por bytes |
| Restaurar pierde nuevas capturas o duplica contenido | Operar sobre catálogo actual y fusionar por fingerprint |
| Pendientes exceden disco o sobreviven a Clear All | Contabilidad conjunta y finalización centralizada previa a limpieza |
| Cambios simultáneos pisan la implementación anterior | Base preservada, ramas separadas y serialización de archivos compartidos |

## 9. Validación conjunta y definición de terminado

### Automatización

- `make test`: pruebas previas y nuevas de persistencia, filtros, teclado, registro, selección y transacciones.
- `make xcode-test`: comprobar pruebas hospedadas y registro de nuevos archivos en el proyecto.
- `make build`: compilación release compatible con la base del proyecto.
- Registrar resultados reales y fallos previos; un bloqueo de entorno no equivale a un check aprobado. Este documento no afirma haber ejecutado esas validaciones.

### Recorrido manual de aceptación

1. Abrir un historial anterior con textos largos, enlaces, imágenes y fijados.
2. Nombrar un fijado, encontrarlo por nombre y contenido; editar/cancelar sin activar pegado; reiniciar y comprobar persistencia.
3. Abrir un enlace renombrado y pegarlo en ambos modos; comprobar la URL y contenido originales.
4. Cambiar el atajo, probarlo desde otra app y restablecerlo. Verificar cancelación, desactivación y mensaje de conflicto.
5. Añadir exclusiones por selector y por ID, reiniciar y comprobar la lista. Excluir/desexcluir una app y copiar desde ella.
6. Pausar/reanudar captura y confirmar que las exclusiones permanecen y la búsqueda/pegado sigue disponible.
7. Borrar un fijado con nombre y deshacer; verificar payload, pin, nombre y selección. Repetir desde la otra ventana.
8. Dejar vencer una eliminación, hacer dos seguidas, recapturar el mismo contenido y limpiar todo con un pendiente.
9. Probar Command+Z dentro/fuera de editores, un clic, doble clic, arrastre, flechas, Enter y Shift+Enter.
10. Revisar temas claro/oscuro, mínimos de ventana, VoiceOver/nombres accesibles y ausencia de contenido sensible en logs de diagnóstico.

### Entrega por ticket

- Cambio revisable limitado al ticket y base/commit de partida identificado.
- Descripción del comportamiento, decisiones y compatibilidad de preferencias/catálogo.
- Pruebas relevantes, comandos ejecutados y resultados; evidencia breve de UI y casos manuales completados.
- Limitaciones o checks pendientes explícitos; no cerrar un ticket con criterios de aceptación incumplidos.

El integrador registra fuentes/pruebas en Xcode, actualiza README con uso y límites de las nuevas acciones, ejecuta el recorrido conjunto y documenta compatibilidad. Instalar la app personal del usuario o publicar una versión queda fuera de este plan.

## 10. Instrucciones listas para delegar

Enviar el documento completo y el bloque correspondiente. Los contratos y criterios anteriores forman parte de cada asignación.

### Desarrollo A — MEDIA-01

Implementa MEDIA-01 sobre la base de prioridad alta integrada. Añade nombres opcionales para fijados sin sustituir preview.title ni modificar fingerprint, contenido o URLs. Integra presentación, búsqueda y editor compartido, preservando catálogos anteriores y manejo de teclado. Entrega persistencia, pruebas de búsqueda/duplicados, evidencia de UI y verificación de Open Link y pegado original/sin formato. Coordina HistoryStore y vistas con el integrador.

### Desarrollo B — MEDIA-02

Implementa MEDIA-02 con configuración persistida, grabador local y GlobalHotKeyManager parametrizable. Conserva el atajo predeterminado y su interruptor, valida combinaciones y reemplaza el registro con rollback verificable. Separa estado confirmado, propuesta y registro efectivo. Entrega pruebas con registrador inyectado de conflicto, restauración fallida, cancelación y reinicio; coordina Settings/modelo con el integrador antes de editar archivos compartidos.

### Desarrollo C — MEDIA-03

Implementa MEDIA-03 mediante selector nativo de aplicaciones y resolución local de nombre/icono. Mantén bundle IDs y exclusiones existentes como identidad, conserva el alta manual avanzada y maneja cancelación, selección múltiple y apps no instaladas. No cambies atribución del origen ni borres historial anterior. Entrega pruebas con resolutor inyectado y comprobación manual de captura, pausa y reinicio. Integra la UI sobre MEDIA-02 actualizada para evitar conflictos en Ajustes.

### Desarrollo A o integrador — MEDIA-04

Implementa MEDIA-04 después de MEDIA-01. Diseña y prueba primero el ciclo transaccional de artefactos/manifiesto; luego añade estado único de deshacer de 8 segundos y UI compartida. Respeta fusión por fingerprint, límites, limpieza definitiva y foco de editores. Entrega pruebas de fallos/reinicio, bytes restaurados, timers, caché/búsqueda y compatibilidad con nombres. No cierres el ticket si deshacer solo recupera metadatos o si puede revivir contenido después de Clear All.

### Integrador

Preserva la base local y los cambios de prioridad alta. Acuerda contratos, registra las fuentes/pruebas nuevas en Xcode y serializa ediciones de modelos, Settings, historial y proyecto. Integra en el orden propuesto y ejecuta validación automatizada y manual conjunta. Actualiza README y documenta resultados/pendientes sin afirmar verificaciones no realizadas.
