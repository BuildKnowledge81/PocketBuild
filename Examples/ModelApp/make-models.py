# Makes the models of Examples/ModelApp with coremltools.
import sys, numpy as np, coremltools as ct
from coremltools.converters.mil import Builder as mb
from coremltools.models import datatypes
from coremltools.models.neural_network import NeuralNetworkBuilder
out = sys.argv[1]
# Price = 100 * rooms + 2 * size + 50
b = NeuralNetworkBuilder([("features", datatypes.Array(2))], [("price", datatypes.Array(1))], disable_rank5_shape_mapping=True)
b.add_inner_product("sum", W=np.array([[100., 2.]]), b=np.array([50.]), input_channels=2, output_channels=1, has_bias=True, input_name="features", output_name="price")
b.spec.description.metadata.author = "PocketBuild"
ct.models.utils.save_spec(b.spec, out + "/Prices.mlmodel")
# Which color a picture has the most of: average of every channel, then a class label.
@mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, 32, 32))], opset_version=ct.target.iOS16)
def color(image):
    # The middle counts more. Larger lists of numbers like this one are kept in a file of their own.
    line = 1 - np.abs(np.linspace(-0.5, 0.5, 32))
    weights = np.outer(line, line) / np.outer(line, line).mean()
    image = mb.mul(x=image, y=np.tile(weights, (1, 3, 1, 1)).astype(np.float32))
    mean = mb.reduce_mean(x=image, axes=[2, 3], keep_dims=False)
    return mb.softmax(x=mb.mul(x=mean, y=10.0), axis=-1, name="scores")
m = ct.convert(color, convert_to="mlprogram", minimum_deployment_target=ct.target.iOS16,
    inputs=[ct.ImageType(name="image", shape=(1, 3, 32, 32), scale=1/255.0)], classifier_config=ct.ClassifierConfig(["red", "green", "blue"]))
m.save(out + "/MainColor.mlpackage")
print(m.get_spec().description)
