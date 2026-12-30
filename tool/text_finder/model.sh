#!/bin/sh
# Converts PP-OCRv5's mobile text detection model for ncnn, into
# assets/text_finder. Needs curl and Python 3.
set -eu

revision=e6f4fa85f00e168c862bc462aebca69eef9b3d3d
sha256=a431985659dc921974177a95adcfbb90fd9e51989a5e04d70d0b75f597b6e61d
here=$(cd "$(dirname "$0")" && pwd)
out=$here/../../assets/text_finder
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

curl -fsSL -o model.onnx \
  "https://huggingface.co/PaddlePaddle/PP-OCRv5_mobile_det_onnx/resolve/$revision/inference.onnx"
echo "$sha256  model.onnx" | shasum -a 256 -c -
python3 -m venv venv
venv/bin/pip install -q pnnx==20261020
venv/bin/pnnx model.onnx 'inputshape=[1,3,544,960]' 'inputshape2=[1,3,960,544]'
mkdir -p "$out"
cp model.ncnn.param "$out/model.param"
cp model.ncnn.bin "$out/model.bin"
