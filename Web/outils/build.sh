#!/bin/bash
# Compile le modèle de PRISM (le même Swift que l'app Mac) en WebAssembly pour l'app web.
export PATH=/home/claude/swift/swift-wasm-5.10.0-RELEASE/usr/bin:$PATH
SRC=/home/claude/prism; W=/tmp/wasmsrc; OUT=/home/claude/web/build
rm -rf $W; mkdir -p $W
cp $SRC/PRISM/Modele/*.swift $W/
sed -i -E 's/^(\s*)nonisolated ((private |fileprivate )?(struct|enum|final class|class|extension|protocol))/\1\2/' $W/*.swift
cp $SRC/Web/moteur/*.swift $W/
cd $W && swiftc -target wasm32-unknown-wasi -swift-version 5 ${OPT:--Osize} -static-stdlib \
  -Xclang-linker -mexec-model=reactor -Xlinker -z -Xlinker stack-size=16777216 -Xlinker --strip-debug -Xlinker --export=prism_alloc -Xlinker --export=prism_free -Xlinker --export=prism_call \
  -o $OUT/prism.wasm *.swift 2>&1 | grep -E "error" | cut -c1-240 | sort -u | head -${MAXERR:-30}
ls -la $OUT/prism.wasm 2>/dev/null
