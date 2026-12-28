#!/bin/bash
# Fait tourner les tests du modèle sur le moteur compilé pour le navigateur (entiers de 32 bits).
export PATH=/home/claude/swift/swift-wasm-5.10.0-RELEASE/usr/bin:$PATH
/home/claude/localcheck/run.sh >/dev/null 2>&1   # prépare /tmp/chk (sources et tests convertis)
W=/tmp/wasmtest; rm -rf $W; mkdir -p $W/t
cp /tmp/chk/*.swift $W/ && cp /tmp/chk/t/*.swift $W/t/
rm -f $W/_dbg.swift $W/DataStore.swift
# Le substitut des essais sur Linux laisse place à celui du navigateur ; on garde ses fonctions de test.
python3 - <<'P'
import re
s=open('/tmp/wasmtest/_shim.swift').read()
i=s.index('var failures = 0'); j=s.index('// Formats de date'); k=s.index('func require<T>')
open('/tmp/wasmtest/_shim.swift','w').write('import Foundation\n'+s[i:j]+s[k:])
P
cp /home/claude/prism/Web/moteur/WebShim.swift $W/
sed -i '/import FoundationNetworking/d' $W/*.swift $W/t/*.swift
# Les tests qui passent par le magasin de données sur disque ne concernent pas le moteur web.
for f in $W/t/*.swift; do grep -q "DataStore\|FileManager\|request(apiKey" $f && { echo "hors moteur web : $(basename $f)"; rm $f; }; done
python3 - <<'P'
import re,glob,os
kept={os.path.basename(f)[:-6] for f in glob.glob('/tmp/wasmtest/t/*.swift')}
names=set()
for f in glob.glob('/tmp/wasmtest/t/*.swift'):
    names |= set(re.findall(r'^struct (\w+)', open(f).read(), flags=re.M))
m=open('/tmp/wasmtest/t/main.swift').read().split('\n'); out=[]; skip=False
for i,line in enumerate(m):
    t=re.match(r'currentTest = "(\w+)\.',line)
    if t: skip = t.group(1) not in names
    if skip and (t or re.match(r'(do \{|\w+\(\)\.)',line)): continue
    out.append(line)
open('/tmp/wasmtest/t/main.swift','w').write('\n'.join(out))
P
cd $W && swiftc -target wasm32-unknown-wasi -swift-version 5 -Onone -static-stdlib -Xlinker -z -Xlinker stack-size=16777216 -o tests.wasm *.swift t/*.swift 2>&1 | grep error | cut -c1-220 | sort -u | head -20
[ -f tests.wasm ] && node --no-warnings -e '
const {WASI}=require("node:wasi");const fs=require("fs");
const wasi=new WASI({version:"preview1",args:["tests"],env:{}});
WebAssembly.instantiate(fs.readFileSync("tests.wasm"),wasi.getImportObject()).then(({instance})=>{try{wasi.start(instance)}catch(e){console.log("ARRÊT",e.message)}});' 2>&1 | tail -${TAIL:-25}
