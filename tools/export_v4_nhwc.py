"""Convert DPWH v4 YOLOv8s LiteRT NCHW exports to NHWC TFLite and sync labels/metadata.

- Reads best_int8.tflite and best_float32.tflite from E:\\DPWH_v4_Complete\\...\\yolov8s_640_recommended
- Strips the leading NCHW->NHWC TRANSPOSE ([0, 2, 3, 1]) so flutter_vision feeds [1, 640, 640, 3]
  float32 directly (including best_int8.tflite's internal op0 QUANTIZE -> PAD).
- Converts best_float32.tflite weights to FP16-weight DEQUANTIZE fallback (best_float16.tflite).
- Copies labels.txt and produces dpwh_metadata.json in assets/dpwh_thesis_optimized/.
"""
from copy import deepcopy
import json
from pathlib import Path
import shutil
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
    TensorType,
    BufferT,
)

SRC_DIR = Path(
    r'E:\DPWH_v4_Complete\DPWH_v4_Balanced_4Class_Complete\02_Trained_Models\yolov8s_640_recommended'
)
ASSETS = ROOT / 'assets/dpwh_thesis_optimized'


def _inline_external_buffers(model: ModelT, raw: bytes) -> None:
    """Inline external buffer slices (offset/size) into BufferT.data before repacking."""
    for b in model.buffers:
        offset = int(getattr(b, 'offset', 0) or 0)
        size = int(getattr(b, 'size', 0) or 0)
        if offset > 0 and size > 0 and (b.data is None or len(b.data) == 0):
            b.data = np.frombuffer(raw[offset:offset + size], dtype=np.uint8).copy()
            b.offset = 0
            b.size = 0


def _compact_graph(model: ModelT, graph) -> None:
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


def _pack_model(model: ModelT) -> bytes:
    builder = flatbuffers.Builder(0)
    root = model.Pack(builder)
    builder.Finish(root, b'TFL3')
    return bytes(builder.Output())


def strip_int8_leading_transpose_to_nhwc(src_bytes: bytes) -> bytes:
    model = ModelT.InitFromObj(Model.GetRootAsModel(src_bytes, 0))
    _inline_external_buffers(model, src_bytes)
    graph = model.subgraphs[0]
    if len(graph.operators) < 3:
        raise ValueError('Unexpectedly small INT8 operator graph.')

    op0 = graph.operators[0]
    op1 = graph.operators[1]
    code0 = model.operatorCodes[op0.opcodeIndex].builtinCode
    code1 = model.operatorCodes[op1.opcodeIndex].builtinCode
    if code0 != BuiltinOperator.QUANTIZE:
        raise ValueError(f'Expected op0 == QUANTIZE, found opcode {code0}.')
    if code1 != BuiltinOperator.TRANSPOSE:
        raise ValueError(f'Expected op1 == TRANSPOSE, found opcode {code1}.')

    perm = np.frombuffer(
        model.buffers[graph.tensors[op1.inputs[1]].buffer].data,
        dtype=np.int32,
    ).tolist()
    if perm != [0, 2, 3, 1]:
        raise ValueError(f'Unexpected op1 transpose permutation: {perm}')

    in_idx = int(op0.inputs[0])
    q_out_idx = int(op0.outputs[0])
    if int(op1.inputs[0]) != q_out_idx:
        raise ValueError(
            f'Expected op1 input {int(op1.inputs[0])} == op0 output {q_out_idx}.'
        )
    nhwc_q_idx = int(op1.outputs[0])

    t_q = graph.tensors[q_out_idx]
    t_nhwc = graph.tensors[nhwc_q_idx]
    if t_nhwc.shape.tolist() != [1, 640, 640, 3]:
        raise ValueError(f'Expected NHWC [1, 640, 640, 3], got {t_nhwc.shape.tolist()}')

    q0 = t_q.quantization
    q1 = t_nhwc.quantization
    scale0 = [] if q0 is None or q0.scale is None else list(q0.scale)
    scale1 = [] if q1 is None or q1.scale is None else list(q1.scale)
    zp0 = [] if q0 is None or q0.zeroPoint is None else list(q0.zeroPoint)
    zp1 = [] if q1 is None or q1.zeroPoint is None else list(q1.zeroPoint)
    if scale0 != scale1 or zp0 != zp1:
        raise ValueError(
            f'Quantization mismatch between op0 output ({scale0}, {zp0}) and op1 output ({scale1}, {zp1}).'
        )

    in_tensor = graph.tensors[in_idx]
    in_tensor.shape = np.array([1, 640, 640, 3], dtype=np.int32)
    in_tensor.shapeSignature = in_tensor.shape
    op0.outputs = np.array([nhwc_q_idx], dtype=np.int32)
    graph.operators = [graph.operators[0]] + list(graph.operators[2:])

    _compact_graph(model, graph)
    return _pack_model(model)


def strip_leading_transpose_to_nhwc(src_bytes: bytes) -> bytes:
    model = ModelT.InitFromObj(Model.GetRootAsModel(src_bytes, 0))
    _inline_external_buffers(model, src_bytes)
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

    old_input_idx = int(graph.inputs[0])
    graph.tensors[nhwc_input_idx].name = graph.tensors[old_input_idx].name
    graph.inputs = np.array([nhwc_input_idx], dtype=np.int32)
    graph.operators = graph.operators[1:]

    _compact_graph(model, graph)
    return _pack_model(model)


def convert_weights_to_fp16(nhwc_bytes: bytes) -> bytes:
    model = ModelT.InitFromObj(Model.GetRootAsModel(nhwc_bytes, 0))
    graph = model.subgraphs[0]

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

        tensor.buffer = 0

        dequant = OperatorT()
        dequant.opcodeIndex = dequant_op_idx
        dequant.inputs = np.array([fp16_tensor_idx], dtype=np.int32)
        dequant.outputs = np.array([tensor_idx], dtype=np.int32)
        dequant_ops.append(dequant)
        converted += 1

    graph.operators = dequant_ops + list(graph.operators)

    used_buffers = sorted({0} | {int(t.buffer) for t in graph.tensors})
    buf_remap = {old: new for new, old in enumerate(used_buffers)}
    model.buffers = [model.buffers[i] for i in used_buffers]
    for t in graph.tensors:
        t.buffer = buf_remap[int(t.buffer)]

    out_bytes = _pack_model(model)
    print(f'FP16 converted {converted} weight tensors ({len(out_bytes)} bytes)')
    return out_bytes


def write_metadata_and_labels() -> None:
    shutil.copy2(SRC_DIR / 'labels.txt', ASSETS / 'labels.txt')
    src_meta = json.loads((SRC_DIR / 'dpwh_v4_metadata.json').read_text(encoding='utf-8'))
    merged = {
        **src_meta,
        'model_id': 'dpwh-v4-yolov8s',
        'supported_class_ids': [0, 1, 2, 3],
        'output_class_count': 4,
        'input_size': [640, 640],
        'output_shape': [1, 8, 8400],
        'primary_model': 'best_int8.tflite',
        'fallback_model': 'best_float16.tflite',
    }
    (ASSETS / 'dpwh_metadata.json').write_text(
        json.dumps(merged, indent=2) + '\n',
        encoding='utf-8',
    )
    print('Wrote labels.txt and dpwh_metadata.json to assets/dpwh_thesis_optimized/')


def main() -> None:
    ASSETS.mkdir(parents=True, exist_ok=True)

    int8_nhwc = strip_int8_leading_transpose_to_nhwc((SRC_DIR / 'best_int8.tflite').read_bytes())
    (ASSETS / 'best_int8.tflite').write_bytes(int8_nhwc)
    print(f'Wrote NHWC best_int8.tflite ({len(int8_nhwc)} bytes)')

    f32_nhwc = strip_leading_transpose_to_nhwc((SRC_DIR / 'best_float32.tflite').read_bytes())
    (ASSETS / 'best_float32.tflite').write_bytes(f32_nhwc)
    print(f'Wrote NHWC best_float32.tflite ({len(f32_nhwc)} bytes)')

    f16_nhwc = convert_weights_to_fp16(f32_nhwc)
    (ASSETS / 'best_float16.tflite').write_bytes(f16_nhwc)
    print(f'Wrote NHWC best_float16.tflite ({len(f16_nhwc)} bytes)')

    write_metadata_and_labels()


if __name__ == '__main__':
    main()
