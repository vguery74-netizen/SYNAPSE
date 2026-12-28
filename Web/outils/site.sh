#!/bin/bash
# Assemble le site à publier : les fichiers de l'app, le moteur compilé, et un numéro de version pour la mise à jour.
SRC=/home/claude/prism/Web/app; OUT=/home/claude/web/site
rm -rf $OUT; mkdir -p $OUT
cp $SRC/{index.html,app.css,app.js,engine.mjs,sw.js,manifest.webmanifest,icon-192.png,icon-512.png} $OUT/
cp /home/claude/web/build/prism.wasm $OUT/; touch $OUT/.nojekyll
V=${1:-$(date +%Y%m%d-%H%M)}; sed -i "s/__VERSION__/$V/" $OUT/sw.js; echo "site assemblé, version $V"; du -sh $OUT | cut -f1
