"""Builds AnimeCutout.mlpackage: skytnt/anime-seg (ISNet, Apache-2.0) with 8-bit weights.

Runs on CI (.github/workflows/cover-model.yml), which downloads and checks the inputs.
Usage: convert.py <isnet.py folder> <model.safetensors> <output .mlpackage>
"""
import sys

import coremltools as ct
import coremltools.optimize.coreml as cto
import torch
from safetensors.torch import load_file

source, weights, output = sys.argv[1:4]
sys.path.insert(0, source)
from isnet import ISNetDIS  # noqa: E402

SIZE = 1024


class Cutout(torch.nn.Module):
    """RGB in 0...1 to a mask in 0...255, so both ends are plain images on the device."""

    def __init__(self, net):
        super().__init__()
        self.net = net

    def forward(self, image):
        return self.net(image)[0][0].sigmoid() * 255


net = ISNetDIS()
state = {key[len("net."):]: value for key, value in load_file(weights).items() if key.startswith("net.")}
net.load_state_dict(state)
model = Cutout(net).eval()
with torch.no_grad():
    traced = torch.jit.trace(model, torch.rand(1, 3, SIZE, SIZE), check_trace=False)

converted = ct.convert(
    traced,
    inputs=[ct.ImageType(name="image", shape=(1, 3, SIZE, SIZE), scale=1 / 255, color_layout=ct.colorlayout.RGB)],
    outputs=[ct.ImageType(name="mask", color_layout=ct.colorlayout.GRAYSCALE)],
    minimum_deployment_target=ct.target.iOS18,
    compute_precision=ct.precision.FLOAT16,
)
config = cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel"))
converted = cto.linear_quantize_weights(converted, config=config)
converted.short_description = "Anime character cutout. ISNet trained by skytnt (anime-seg)."
converted.author = "skytnt"
converted.license = "Apache-2.0"
converted.save(output)
print("saved", output)
