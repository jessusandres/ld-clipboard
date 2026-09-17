#!/bin/zsh
set -eu

bundle_identifier="com.asger.ldclipboard"
script_directory="${0:A:h}"
project_directory="${script_directory:h}"
installed_app="/Applications/Clipboard.app"
launch_services="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

if pgrep -f '^/Applications/(Clipboard|LDClipboard)\.app/Contents/MacOS/(Clipboard|LDClipboard)$' >/dev/null 2>&1; then
  echo "Cierra Clipboard antes de restablecer el permiso."
  exit 1
fi

if [[ ! -d "$installed_app" ]]; then
  echo "No existe $installed_app. Ejecuta 'make install' primero."
  exit 1
fi

designated_requirement="$(codesign -dr - "$installed_app" 2>&1)"
if [[ "$designated_requirement" != *'identifier "com.asger.ldclipboard"'* ]]; then
  echo "La app instalada todavía no tiene la identidad estable. Ejecuta 'make install' y repite."
  exit 1
fi

tccutil reset Accessibility "$bundle_identifier"

registered_apps=("${(@f)$(mdfind 'kMDItemCFBundleIdentifier == "com.asger.ldclipboard"c')}" )

for stale_app in "${registered_apps[@]}"; do
  if [[ -n "$stale_app" && "$stale_app" != "$installed_app" ]]; then
    "$launch_services" -u "$stale_app" >/dev/null 2>&1 || true
  fi
done

"$launch_services" -gc
"$launch_services" -f -R -trusted "$installed_app"
osascript -e 'tell application "System Settings" to quit' >/dev/null 2>&1 || true
sleep 1
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

echo "Permiso restablecido y copias duplicadas retiradas de LaunchServices."
echo "La fila antigua LDClipboard pertenece al binario ejecutado directamente y tccutil no puede borrarla por ruta."
echo "Si continúa visible, selecciónala y pulsa el botón – una vez; la nueva app aparecerá como Clipboard."
echo "Después abre /Applications/Clipboard.app y, en Ajustes, pulsa «Conceder acceso»."
