#!/bin/zsh
set -euo pipefail
umask 077
root="$HOME/Library/Application Support/CodexMeter/LocalTitles"
mkdir -p "$root/model"
if [[ ! -x "$root/venv/bin/python" ]]; then
    uv venv --python 3.12 "$root/venv"
fi
uv pip install --python "$root/venv/bin/python" 'mlx-lm==0.32.2' 'mlx==0.33.0'
cd "$root/model"
base=https://huggingface.co/mlx-community/Qwen2.5-1.5B-Instruct-4bit/resolve/8b403126fc14f14cfc99bb4cfa72ecbc129ea677
for f in model.safetensors config.json tokenizer.json special_tokens_map.json added_tokens.json merges.txt vocab.json model.safetensors.index.json tokenizer_config.json; do
    if [[ ! -s "$f" ]]; then
        curl -fL --retry 2 "$base/$f" -o "$f.part"
        mv "$f.part" "$f"
    fi
done
echo '0979f33d1bc58afcf696d13f57977644e7b11a6f0eec3e631d8e9463d18c0717  model.safetensors' | shasum -a 256 -c -
