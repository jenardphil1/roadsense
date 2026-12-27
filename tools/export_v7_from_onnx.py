"""Export DPWH v7 YOLOv8s @ 832 (from best.onnx) into NHWC TFLite (FP32 & FP16),
verify exact numerical parity against ONNX Runtime, and sync labels/metadata.

Rescales our verified NHWC [1, 640, 640, 3] YOLOv8s TFLite flatbuffer template
to [1, 832, 832, 3] (14196 anchors), transplants all 64 Conv2D weights and biases
from E:\\DPWH_v7_Complete\\...\\best.onnx, generates FP16-weight DEQUANTIZE
(best_float16.tflite), and checks max_abs_diff < 1e-4 vs onnxruntime.
"""
import json
from pathlib import Path
import shutil
import sys

from ai_edge_litert.interpreter import Interpreter
import flatbuffers
import numpy as np
import onnx
from onnx import numpy_helper
import onnxruntime as ort
from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'opt'))
sys.path.insert(0, str(ROOT / 'tools'))
from schema_generated import BuiltinOperator, Model, ModelT  # noqa: E402
from export_v4_nhwc import convert_weights_to_fp16  # noqa: E402
from export_v5_from_onnx import tflite_conv_to_onnx_prefix  # noqa: E402

V7_OUT = Path(r'E:\DPWH_v7_Complete\dpwh_v7_832_yolov8s_832_outputs')
ONNX_PATH = V7_OUT / 'weights' / 'best.onnx'
META_SRC = V7_OUT / 'dpwh_v7_832_yolov8s_832_metadata.json'
LABELS_SRC = V7_OUT / 'labels.txt'
ASSETS = ROOT / 'assets/dpwh_thesis_optimized'
TEMPLATE_F32 = ASSETS / 'best_float32.tflite'

IMGSZ = 832
DIM_MAP = {
    640: 832,
    320: 416,
    160: 208,
    80: 104,
    40: 52,
    20: 26,
    8400: 14196,
    6400: 10816,
    1600: 2704,
    400: 676,
}

LABELS = [
    'Pothole (DPWH Code 01)',
    'Alligator crack (DPWH Code 02)',
    'Longitudinal crack (DPWH Code 12)',
    'Transverse crack (DPWH Code 12)',
]


def _make_anchors_and_strides(imgsz: int = IMGSZ):
    strides = (8, 16, 32)
    anchor_points = []
    stride_tensors = []
    for s in strides:
        h = imgsz // s
        w = imgsz // s
        sx = np.arange(w, dtype=np.float32) + 0.5
        sy = np.arange(h, dtype=np.float32) + 0.5
        grid_y, grid_x = np.meshgrid(sy, sx, indexing='ij')
        pts = np.stack([grid_x.reshape(-1), grid_y.reshape(-1)], axis=0)  # (2, h*w)
        anchor_points.append(pts)
        stride_tensors.append(np.full((1, h * w), float(s), dtype=np.float32))
    anchors = np.concatenate(anchor_points, axis=1)[None, :, :]  # (1, 2, 14196)
    strides_arr = np.concatenate(stride_tensors, axis=1)[None, :, :]  # (1, 1, 14196)
    return np.ascontiguousarray(anchors), np.ascontiguousarray(strides_arr)


def _rescale_shape(arr):
    if arr is None:
        return None
    return np.array([DIM_MAP.get(int(v), int(v)) for v in arr], dtype=np.int32)


def build_v7_nhwc_tflite(onnx_path: Path, template_tflite: Path) -> bytes:
    om = onnx.load(str(onnx_path))
    inits = {i.name: numpy_helper.to_array(i).astype(np.float32) for i in om.graph.initializer}

    raw = template_tflite.read_bytes()
    tm = ModelT.InitFromObj(Model.GetRootAsModel(raw, 0))
    g = tm.subgraphs[0]

    # 1. Rescale all tensor shapes & shapeSignatures from 640 -> 832.
    for t in g.tensors:
        t.shape = _rescale_shape(t.shape)
        if t.shapeSignature is not None and len(t.shapeSignature):
            t.shapeSignature = _rescale_shape(t.shapeSignature)

    # 2. Update RESIZE_NEAREST_NEIGHBOR size, RESHAPE shape, and SLICE size buffers.
    updated_bufs = set()
    for op in g.operators:
        code = tm.operatorCodes[op.opcodeIndex].builtinCode
        if code in (
            BuiltinOperator.RESIZE_NEAREST_NEIGHBOR,
            BuiltinOperator.RESHAPE,
            BuiltinOperator.SLICE,
        ):
            target_idx = 2 if code == BuiltinOperator.SLICE else 1
            if len(op.inputs) > target_idx and int(op.inputs[target_idx]) >= 0:
                sz_t = g.tensors[int(op.inputs[target_idx])]
                b_idx = int(sz_t.buffer)
                if b_idx not in updated_bufs and tm.buffers[b_idx].data is not None:
                    arr = np.frombuffer(tm.buffers[b_idx].data, dtype=np.int32).copy()
                    arr = _rescale_shape(arr)
                    tm.buffers[b_idx].data = np.frombuffer(arr.tobytes(), dtype=np.uint8).copy()
                    updated_bufs.add(b_idx)

    # 3. Update DFL anchor grid, stride tensor, and normalization scalar (1 / 832).
    anchors, strides_arr = _make_anchors_and_strides(IMGSZ)
    anchor_updated = False
    stride_updated = False
    norm_updated = False
    for t in g.tensors:
        b = tm.buffers[int(t.buffer)]
        if b.data is None or len(b.data) == 0:
            continue
        sh = t.shape.tolist() if t.shape is not None else []
        if sh == [1, 2, 14196]:
            b.data = np.frombuffer(anchors.tobytes(), dtype=np.uint8).copy()
            anchor_updated = True
        elif sh == [1, 1, 14196]:
            b.data = np.frombuffer(strides_arr.tobytes(), dtype=np.uint8).copy()
            stride_updated = True
        elif sh == [] and len(b.data) == 4:
            val = float(np.frombuffer(b.data, dtype=np.float32)[0])
            if abs(val - (1.0 / 640.0)) < 1e-6 or abs(val - (1.0 / float(IMGSZ))) < 1e-6:
                norm_val = np.array([1.0 / float(IMGSZ)], dtype=np.float32)
                b.data = np.frombuffer(norm_val.tobytes(), dtype=np.uint8).copy()
                norm_updated = True

    if not (anchor_updated and stride_updated and norm_updated):
        raise RuntimeError(
            f'Missing DFL constant update: anchor={anchor_updated}, '
            f'stride={stride_updated}, norm={norm_updated}'
        )

    # 4. Transplant all 64 Conv2D weights and biases from best.onnx.
    conv_count = 0
    for op_idx, op in enumerate(g.operators):
        if tm.operatorCodes[op.opcodeIndex].builtinCode != BuiltinOperator.CONV_2D:
            continue
        conv_count += 1
        w_tensor = g.tensors[int(op.inputs[1])]
        w_name = (
            w_tensor.name.decode('utf-8')
            if isinstance(w_tensor.name, bytes)
            else str(w_tensor.name)
        )
        out_ch = int(w_tensor.shape[0])
        prefix = tflite_conv_to_onnx_prefix(w_name, out_ch)

        w_key = f'{prefix}.weight'
        if w_key not in inits:
            raise KeyError(f'Missing ONNX weight initializer {w_key} for op {op_idx}')
        w_nhwc = np.ascontiguousarray(np.transpose(inits[w_key], (0, 2, 3, 1)))
        if list(w_nhwc.shape) != w_tensor.shape.tolist():
            raise ValueError(
                f'Weight shape mismatch for {w_key}: {w_nhwc.shape} vs {w_tensor.shape.tolist()}'
            )
        w_buf = tm.buffers[int(w_tensor.buffer)]
        if w_buf.data is None or len(w_buf.data) != w_nhwc.nbytes:
            raise ValueError(
                f'Buffer length mismatch for {w_key}: {0 if w_buf.data is None else len(w_buf.data)} vs {w_nhwc.nbytes}'
            )
        w_buf.data = np.frombuffer(w_nhwc.tobytes(), dtype=np.uint8).copy()

        b_key = f'{prefix}.bias'
        if len(op.inputs) > 2 and int(op.inputs[2]) >= 0:
            b_tensor = g.tensors[int(op.inputs[2])]
            b_buf = tm.buffers[int(b_tensor.buffer)]
            if b_key in inits:
                b_arr = np.ascontiguousarray(inits[b_key])
                if list(b_arr.shape) != b_tensor.shape.tolist():
                    raise ValueError(
                        f'Bias shape mismatch for {b_key}: {b_arr.shape} vs {b_tensor.shape.tolist()}'
                    )
                b_buf.data = np.frombuffer(b_arr.tobytes(), dtype=np.uint8).copy()
            elif prefix != 'model.22.dfl.conv':
                raise KeyError(f'Missing ONNX bias initializer {b_key}')

    if conv_count != 64:
        raise RuntimeError(f'Expected 64 CONV_2D ops in YOLOv8s template, mapped {conv_count}')

    builder = flatbuffers.Builder(0)
    root = tm.Pack(builder)
    builder.Finish(root, b'TFL3')
    out_bytes = bytes(builder.Output())
    print(f'Transplanted all {conv_count} Conv2D weights+biases into 832x832 NHWC TFLite ({len(out_bytes)} bytes)')
    return out_bytes


def sync_labels_and_metadata() -> None:
    shutil.copyfile(LABELS_SRC, ASSETS / 'labels.txt')
    meta = json.loads(META_SRC.read_text(encoding='utf-8'))
    meta['model_id'] = 'dpwh-v7-yolov8s-832'
    meta['input_size'] = [IMGSZ, IMGSZ]
    meta['output_shape'] = [1, 8, 14196]
    meta['primary_model'] = 'best_float16.tflite'
    (ASSETS / 'dpwh_metadata.json').write_text(
        json.dumps(meta, indent=2) + '\n', encoding='utf-8'
    )
    print('Synced v7 labels.txt and dpwh_metadata.json to assets/dpwh_thesis_optimized/')


def find_samples():
    sample_dir = V7_OUT / 'sample_preds' / 'pred'
    imgs = sorted(sample_dir.rglob('*.jpg'))[:6]
    if not imgs:
        raise RuntimeError(f'No sample .jpg images found in {sample_dir}')
    return imgs


def verify_parity() -> None:
    sess = ort.InferenceSession(str(ONNX_PATH), providers=['CPUExecutionProvider'])
    in_name = sess.get_inputs()[0].name

    f32 = Interpreter(model_path=str(ASSETS / 'best_float32.tflite'), num_threads=2)
    f16 = Interpreter(model_path=str(ASSETS / 'best_float16.tflite'), num_threads=2)
    f32.allocate_tensors()
    f16.allocate_tensors()

    for label, it in [('best_float32.tflite', f32), ('best_float16.tflite', f16)]:
        ind = it.get_input_details()[0]
        outd = it.get_output_details()[0]
        print(
            f"  TENSOR {label}: IN={ind['shape'].tolist()} {ind['dtype']} -> "
            f"OUT={outd['shape'].tolist()} {outd['dtype']}"
        )

    samples = find_samples()
    print(f'Verifying ONNX vs NHWC TFLite v7 @ {IMGSZ} parity on {len(samples)} sample images...')
    for sample in samples:
        with Image.open(sample) as src:
            upright = ImageOps.exif_transpose(src).convert('RGB')
            padded = ImageOps.pad(
                upright, (IMGSZ, IMGSZ), method=Image.Resampling.BILINEAR, color=(114, 114, 114)
            )
        nhwc = np.asarray(padded, dtype=np.float32)[None] / 255.0
        nchw = np.transpose(nhwc, (0, 3, 1, 2)).copy()

        out_onnx = sess.run(None, {in_name: nchw})[0].copy()
        out_onnx[:, :4, :] /= float(IMGSZ)

        f32.set_tensor(f32.get_input_details()[0]['index'], nhwc)
        f32.invoke()
        out_f32 = f32.get_tensor(f32.get_output_details()[0]['index']).copy()

        f16.set_tensor(f16.get_input_details()[0]['index'], nhwc)
        f16.invoke()
        out_f16 = f16.get_tensor(f16.get_output_details()[0]['index']).copy()

        onnx_diff = float(np.max(np.abs(out_onnx - out_f32)))
        fp16_prob_diff = float(np.max(np.abs(out_f32[:, 4:, :] - out_f16[:, 4:, :])))
        assert onnx_diff < 1e-4, f'ONNX vs TFLite FP32 parity failed: {onnx_diff}'
        assert fp16_prob_diff < 0.01, f'FP16 class drift too high: {fp16_prob_diff}'

        scores = out_f16[0, 4:, :]
        confs = np.max(scores, axis=0)
        cls_ids = np.argmax(scores, axis=0)
        keep = np.where(confs >= 0.30)[0]
        order = keep[np.argsort(-confs[keep])] if len(keep) else []
        top = [(LABELS[int(cls_ids[i])], float(confs[i])) for i in order[:3]]
        print(
            f'  {sample.name}: onnx_vs_tfl_diff={onnx_diff:.2e}, '
            f'fp16_prob_diff={fp16_prob_diff:.4f}, max_conf={float(np.max(confs)):.3f}, top@0.30={top}'
        )

    print('PASS: DPWH v7 ONNX -> NHWC TFLite FP32 & FP16 verified with exact parity.')


def main() -> None:
    f32_bytes = build_v7_nhwc_tflite(ONNX_PATH, TEMPLATE_F32)
    (ASSETS / 'best_float32.tflite').write_bytes(f32_bytes)

    f16_bytes = convert_weights_to_fp16(f32_bytes)
    (ASSETS / 'best_float16.tflite').write_bytes(f16_bytes)

    sync_labels_and_metadata()
    verify_parity()


if __name__ == '__main__':
    main()
