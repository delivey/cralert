#!/bin/zsh
# ./build.sh          build build/Cralert.app
# ./build.sh install  also copy it to /Applications and launch it
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release -Xswiftc -Osize
app=build/Cralert.app
rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp AppIcon.icns $app/Contents/Resources/
cp .build/release/CrAlert $app/Contents/MacOS/
strip -x $app/Contents/MacOS/CrAlert
cp Info.plist $app/Contents/
codesign --force -s - $app
if [[ "${1:-}" == install ]]; then
  pkill -x CrAlert || true
  rm -rf /Applications/cralert.app /Applications/Cralert.app
  cp -R $app /Applications/
  open /Applications/Cralert.app
fi
