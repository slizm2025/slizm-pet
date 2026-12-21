#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
if [[ "${1:-}" == --model ]]; then
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b --factory-startup --python-exit-code 1 -P Art/story.py
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b --factory-startup --python-exit-code 1 -P Art/fortune.py
fi
[[ -d node_modules ]] || npm ci --no-audit --no-fund
npm run scene
swiftc -O Sources/SantaEvent.swift HookWriter.swift CodexHook/main.swift -o build/santa-codex-hook
swiftc -O Sources/SantaEvent.swift HookWriter.swift SantaHook/main.swift -o build/santa-hook
app=SlizmPet.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O Sources/*.swift -o "$app/Contents/MacOS/SlizmPet"
rsync -a --delete --include='/Sprites/portrait.png' --exclude='/Sprites/*' --delete-excluded Sources/Resources/ "$app/Contents/Resources/"
cp build/SlizmPet.html build/Fortune.html Art/FortuneIcon.png "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
