#!/bin/bash
# Holt ONNX Runtime für iOS aus Microsofts NuGet-Paket und prüft die Prüfsumme. Vor `xcodegen generate` ausführen.
set -euo pipefail
cd "$(dirname "$0")/../Packages/Onnx"
[ -d onnxruntime.xcframework ] && exit 0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
curl -fsSL --retry 4 -o "$T/ort.nupkg" https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.24.2/microsoft.ml.onnxruntime.1.24.2.nupkg
echo "782564d3d68e87269ea1812cc94710ad06fe014faf093f01a6f89d0bd58719d3  $T/ort.nupkg" | shasum -a 256 -c -
unzip -q "$T/ort.nupkg" runtimes/ios/native/onnxruntime.xcframework.zip -d "$T"
unzip -q "$T/runtimes/ios/native/onnxruntime.xcframework.zip" -d "$T/out"
mv "$T/out/onnxruntime.xcframework" .
