"""Convert DPWH v3 YOLOv8s LiteRT NCHW export to NHWC float32 and FP16 TFLite.

Strips the leading NCHW->NHWC transpose ([0, 2, 3, 1]) emitted by litert_torch
so flutter_vision's NHWC [1, 640, 640, 3] input tensor connects directly to the
convolution graph, and produces an FP16-weight DEQUANTIZE model (best_float16.tflite).
"""
from copy import deepcopy
from pathlib import Path
import sys

import flatbuffers
import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'opt'))
from schema_generated import (
    BuiltinOperator,
    Model,
    ModelT,
    OperatorCodeT,
    OperatorT,
    TensorT,
    TensorType,
    BufferT,
)

SRC = Path(r'E:\DPWH_v3_Complete\yolov8s_640\final_pkg\models\best_float32.tflite')
ASSETS = ROOT / 'assets/dpwh_thesis_optimized'


def strip_leading_transpose_to_nhwc(src_bytes: bytes) -> bytes:
    model = ModelT.InitFromObj(Model.GetRootAsModel(src_bytes, 0))
    graph = model.subgraphs[0]
    first_op = graph.operators[0]
    first_code = model.operatorCodes[first_op.opcodeIndex].builtinCode
    if first_code != BuiltinOperator.TRANSPOSE:
        raise ValueError(f'Expected leading TRANSPOSE op, found opcode {first_code}.')
    perm = np.frombuffer(
        model.buffers[graph.tensors[first_op.inputs[1]].buffer].data,
        dtype=np.int32,
    ).tolist()
    if perm != [0, 2, 3, 1]:
        raise ValueError(f'Unexpected leading transpose permutation: {perm}')

    nhwc_input_idx = int(first_op.outputs[0])
    nhwc_shape = graph.tensors[nhwc_input_idx].shape.tolist()
    if nhwc_shape != [1, 640, 640, 3]:
        raise ValueError(f'Expected NHWC [1, 640, 640, 3], got {nhwc_shape}')

    # Preserve input tensor name on the promoted NHWC input tensor.
    old_input_idx = int(graph.inputs[0])
    graph.tensors[nhwc_input_idx].name = graph.tensors[old_input_idx].name
    graph.inputs = np.array([nhwc_input_idx], dtype=np.int32)
    graph.operators = graph.operators[1:]

    # Compact tensors and buffers so no orphan NCHW input / perm constant remains.
    used_tensors = sorted(
        set(map(int, graph.inputs))
        | set(map(int, graph.outputs))
        | {int(t) for op in graph.operators for t in (*op.inputs, *op.outputs) if t >= 0}
    )
    remap = {old: new for new, old in enumerate(used_tensors)}
    graph.tensors = [graph.tensors[i] for i in used_tensors]

    used_buffers = sorted({0} | {int(t.buffer) for t in graph.tensors})
    buf_remap = {old: new for new, old in enumerate(used_buffers)}
    model.buffers = [model.buffers[i] for i in used_buffers]

    for t in graph.tensors:
        t.buffer = buf_remap[int(t.buffer)]
        t.shapeSignature = t.shape
    for op in graph.operators:
        op.inputs = np.array(
            [remap[int(t)] if t >= 0 else -1 for t in op.inputs], dtype=np.int32
        )
        op.outputs = np.array([remap[int(t)] for t in op.outputs], dtype=np.int32)

    graph.inputs = np.array([remap[int(t)] for t in graph.inputs], dtype=np.int32)
    graph.outputs = np.array([remap[int(t)] for t in graph.outputs], dtype=np.int32)
    model.signatureDefs = []
    model.metadata = []
    model.metadataBuffer = []

    builder = flatbuffers.Builder(0)
    root = model.Pack(builder)
    builder.Finish(root, b'TFL3')
    return bytes(builder.Output())


def convert_weights_to_fp16(nhwc_bytes: bytes) -> bytes:
    model = ModelT.InitFromObj(Model.GetRootAsModel(nhwc_bytes, 0))
    graph = model.subgraphs[0]

    # Ensure DEQUANTIZE opcode exists.
    dequant_op_idx = None
    for idx, code in enumerate(model.operatorCodes):
        if code.builtinCode == BuiltinOperator.DEQUANTIZE:
            dequant_op_idx = idx
            break
    if dequant_op_idx is None:
        code = OperatorCodeT()
        code.builtinCode = BuiltinOperator.DEQUANTIZE
        code.deprecatedBuiltinCode = BuiltinOperator.DEQUANTIZE
        code.version = 1
        dequant_op_idx = len(model.operatorCodes)
        model.operatorCodes.append(code)

    produced = {int(t) for op in graph.operators for t in op.outputs if t >= 0}
    protected = set(map(int, graph.inputs)) | set(map(int, graph.outputs)) | produced

    dequant_ops = []
    converted = 0
    for tensor_idx, tensor in enumerate(list(graph.tensors)):
        if tensor_idx in protected or tensor.type != TensorType.FLOAT32:
            continue
        buf = model.buffers[tensor.buffer]
        if buf.data is None or len(buf.data) < 16:
            continue

        arr = np.frombuffer(bytes(buf.data), dtype=np.float32)
        if not np.all(np.isfinite(arr)):
            continue
        arr_fp16 = arr.astype(np.float16)

        # Create a new FLOAT16 constant tensor holding the fp16 bytes,
        # and turn the original tensor into the DEQUANTIZE FLOAT32 output.
        fp16_buf = BufferT()
        fp16_buf.data = np.frombuffer(arr_fp16.tobytes(), dtype=np.uint8).copy()
        fp16_buf_idx = len(model.buffers)
        model.buffers.append(fp16_buf)

        fp16_tensor = deepcopy(tensor)
        fp16_tensor.type = TensorType.FLOAT16
        fp16_tensor.buffer = fp16_buf_idx
        fp16_tensor.name = (
            f'{tensor.name}_fp16' if tensor.name else f'tensor_{tensor_idx}_fp16'
        )
        fp16_tensor_idx = len(graph.tensors)
        graph.tensors.append(fp16_tensor)

        # Clear constant buffer on the dequantized FLOAT32 runtime tensor.
        tensor.buffer = 0

        dequant = OperatorT()
        dequant.opcodeIndex = dequant_op_idx
        dequant.inputs = np.array([fp16_tensor_idx], dtype=np.int32)
        dequant.outputs = np.array([tensor_idx], dtype=np.int32)
        dequant_ops.append(dequant)
        converted += 1

    graph.operators = dequant_ops + list(graph.operators)

    # Compact unused FLOAT32 weight buffers that were replaced with FLOAT16.
    used_buffers = sorted({0} | {int(t.buffer) for t in graph.tensors})
    buf_remap = {old: new for new, old in enumerate(used_buffers)}
    model.buffers = [model.buffers[i] for i in used_buffers]
    for t in graph.tensors:
        t.buffer = buf_remap[int(t.buffer)]

    builder = flatbuffers.Builder(0)
    root = model.Pack(builder)
    builder.Finish(root, b'TFL3')
    print(f'FP16 converted {converted} weight tensors ({len(builder.Output())} bytes)')
    return bytes(builder.Output())


def main() -> None:
    nhwc = strip_leading_transpose_to_nhwc(SRC.read_bytes())
    (ASSETS / 'best_float32.tflite').write_bytes(nhwc)
    print(f'Wrote NHWC best_float32.tflite ({len(nhwc)} bytes)')

    fp16 = convert_weights_to_fp16(nhwc)
    (ASSETS / 'best_float16.tflite').write_bytes(fp16)
    print(f'Wrote NHWC best_float16.tflite ({len(fp16)} bytes)')


if __name__ == '__main__':
    main()
