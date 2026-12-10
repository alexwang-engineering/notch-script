#!/bin/zsh
# Builds NotchScript.app with the Command Line Tools only (no Xcode needed).
set -e
cd "$(dirname "$0")"
rm -rf build && mkdir -p build/NotchScript.app/Contents/MacOS
swiftc -swift-version 5 -O -target arm64-apple-macos14.0 Sources/*.swift -o build/NotchScript.app/Contents/MacOS/NotchScript
cp Info.plist build/NotchScript.app/Contents/Info.plist
mkdir -p build/NotchScript.app/Contents/Resources
iconutil -c icns Resources/AppIcon.iconset -o build/NotchScript.app/Contents/Resources/AppIcon.icns
codesign --force --sign - build/NotchScript.app
echo "Built build/NotchScript.app"
if [[ "$1" == "install" ]]; then
  mkdir -p ~/Applications
  rm -rf ~/Applications/NotchScript.app
  cp -R build/NotchScript.app ~/Applications/NotchScript.app
  touch ~/Applications/NotchScript.app
  echo "Installed ~/Applications/NotchScript.app"
fi
