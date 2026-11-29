#!/bin/zsh
# ./build.sh          build build/Cralert.app, with developer mode
# ./build.sh install  also copy it to /Applications and launch it
# ./build.sh release  production build without developer mode, zipped to build/Cralert.zip
set -euo pipefail
cd "$(dirname "$0")"
flags=(-Xswiftc -Osize)
[[ "${1:-}" == release ]] || flags+=(-Xswiftc -DDEV)
swift build -c release "${flags[@]}"
app=build/Cralert.app
rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp AppIcon.icns $app/Contents/Resources/
cp .build/release/CrAlert $app/Contents/MacOS/
strip -x $app/Contents/MacOS/CrAlert
cp Info.plist $app/Contents/
codesign --force -s - $app
case "${1:-}" in
  install)
    pkill -x CrAlert || true
    rm -rf /Applications/cralert.app /Applications/Cralert.app
    cp -R $app /Applications/
    open /Applications/Cralert.app ;;
  release)
    ditto -c -k --keepParent $app build/Cralert.zip ;;
esac
