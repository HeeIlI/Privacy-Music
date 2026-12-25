#!/usr/bin/env bash
# The on-device word aligner's model (Whisper tiny, CoreML): too large for git, so CI and developers fetch it from
# pinned revisions and every file is checked against its SHA-256. Licences: Resources/WordModel/LICENSES.txt.
# Safe to run again: a file that already matches is not downloaded twice.
set -euo pipefail

OUT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/PrivacyMusic/Resources/WordModel"
WHISPERKIT="https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-tiny"
TOKENIZER="https://huggingface.co/openai/whisper-tiny/resolve/169d4a4341b33bc18d8881c4b69c2e104e1cc0af"

hash_of() { shasum -a 256 "$1" | cut -d' ' -f1; }

fetch() { # address, then "sha256  path" lines on standard input
  local base="$1" want path file
  while read -r want path; do
    file="$OUT/$path"
    if [ -f "$file" ] && [ "$(hash_of "$file")" = "$want" ]; then continue; fi
    mkdir -p "$(dirname "$file")"
    echo "word model: downloading $path"
    curl -fsSL --retry 5 --retry-delay 5 -o "$file.part" "$base/$path"
    if [ "$(hash_of "$file.part")" != "$want" ]; then
      echo "word model: wrong SHA-256 for $path" >&2
      rm -f "$file.part"
      exit 1
    fi
    mv "$file.part" "$file"
  done
}

fetch "$WHISPERKIT" <<'FILES'
0b25820e5b2ab0b0686b4bea147fb217d1d1bface45170ff4ffde01fa6864ae2  AudioEncoder.mlmodelc/analytics/coremldata.bin
142c33ade402fe41952059f175eb855093dfe09b5d2b84624a31e3a9952ed47d  AudioEncoder.mlmodelc/coremldata.bin
5dde769b4120fb9839440f0968d6da48c7d9027a70f1d73f44cb3257b1093791  AudioEncoder.mlmodelc/metadata.json
69048dfa0f9e43591d57e2cad7dbc871159fe884b2d17ae8399921540ecb5809  AudioEncoder.mlmodelc/model.mil
030d64a3ddd296d6f709691a66a870aab7ee9f19e5fe07e8086245fb85302802  AudioEncoder.mlmodelc/model.mlmodel
bcd0879f6d1c61832765c7ec05d883d0dcbf1504057b13095fd315484196fc5e  AudioEncoder.mlmodelc/weights/weight.bin
7f77e6457285248f99cd7aa3fd4cc2efbb17733e63e7023ac53abe1f95785d07  MelSpectrogram.mlmodelc/analytics/coremldata.bin
dabdc5aa69f6ef4d97dc9499f5c30514e00e96b53b750b33a5a6471363c71662  MelSpectrogram.mlmodelc/coremldata.bin
f2b08d80d9cdd39fc0ccdbb5fac86a5f8dd9bcaa839706c3568be6fe8abd82d4  MelSpectrogram.mlmodelc/metadata.json
b8063d8e57c113472ac7c2d248e44383568a018978a753c1884ac406b997a374  MelSpectrogram.mlmodelc/model.mil
5b65b76f4e1dab57239e3946f6ab1314a7d1fdfa114485683dd04476ca62adb6  MelSpectrogram.mlmodelc/weights/weight.bin
bfbe102ae5fb9368974a077f780441dd222fdfb0c7778c1df227ef6a73cbaada  TextDecoder.mlmodelc/analytics/coremldata.bin
292f96416a33f9a80aaa62ead3dd5206aee6c5e6b3ac6cc02c059d38cbf04c6a  TextDecoder.mlmodelc/coremldata.bin
01e8288ac875d02cd7155a715727f2732141bc3ea7519bcb43be0f407c7e9c28  TextDecoder.mlmodelc/metadata.json
04224ea00c5d1b3e6a00c33b7b4dafd43434a68ccf3e3fdb42cb221911b945ae  TextDecoder.mlmodelc/model.mil
1afdfc3a8f3e8d6afc46e1ecc5fb216eadccbf82d9c568e7dbd3955143a1cd0e  TextDecoder.mlmodelc/model.mlmodel
d0313e1a4ffa88538c141cc3c73e6eb0e3dc54db9d574b21c7c034de688e4951  TextDecoder.mlmodelc/weights/weight.bin
9b59f5e09030bd142035cb2e1456c9edfaf6de11194b79d9d05f27a86571a74c  config.json
45738853cc16804f73edfa036a56409cc7403ab99424876fc1abe0a9ccf5c6f2  generation_config.json
FILES

fetch "$TOKENIZER" <<'FILES'
27fc476bfe7f17299480be2273fc0608e4d5a99aba2ab5dec5374b4482d1a566  tokenizer.json
2a4c4281cf9f51ac6ccc406fdc711a087afe6530f671fa7b80953edc498275ce  tokenizer_config.json
FILES

echo "word model: ready in $OUT"
