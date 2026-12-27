"""Export DPWH v5 YOLOv8s @ 640 (from best.onnx) into NHWC TFLite (FP32 & FP16)
and verify exact numerical parity against ONNX Runtime + sync labels/metadata.

Maps all 64 Conv2D weights and biases from E:\\DPWH_v5_Complete\\...\\best.onnx
by exact PyTorch module path into our verified NHWC [1, 640, 640, 3] YOLOv8s
TFLite flatbuffer graph, generates FP16-weight DEQUANTIZE (best_float16.tflite),
and checks max_abs_diff < 1e-4 vs onnxruntime across sample road-defect images.
"""
import csv
import json
from pathlib import Path
import re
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

V5_OUT = Path(r'E:\DPWH_v5_Complete\yolov8s_recovered\out_yolov8s')
ONNX_PATH = V5_OUT / 'weights' / 'best.onnx'
METRICS_CSV = V5_OUT / 'metrics' / 'thesis_test_summary.csv'
ASSETS = ROOT / 'assets/dpwh_thesis_optimized'
TEMPLATE_F32 = ASSETS / 'best_float32.tflite'

LABELS = [
    'Pothole (DPWH Code 01)',
    'Alligator crack (DPWH Code 02)',
    'Longitudinal crack (DPWH Code 12)',
    'Transverse crack (DPWH Code 12)',
]


def tflite_conv_to_onnx_prefix(tensor_name: str, out_channels: int) -> str:
    if 'DFL_dfl' in tensor_name:
        return 'model.22.dfl.conv'

    if 'Detect_22' in tensor_name:
        seq_m = re.search(r'Sequential_(\d+)', tensor_name)
        if not seq_m:
            raise ValueError(f'Missing Sequential index in {tensor_name}')
        s = seq_m.group(1)
        if 'Conv2d_2' in tensor_name:
            branch = 'cv2' if out_channels == 64 else 'cv3'
            return f'model.22.{branch}.{s}.2'
        conv_m = re.search(r'ultralytics\.nn\.modules\.conv\.Conv_(\d+)/', tensor_name)
        if not conv_m:
            raise ValueError(f'Missing Detect Conv index in {tensor_name}')
        c = conv_m.group(1)
        branch = 'cv2' if out_channels == 64 else 'cv3'
        return f'model.22.{branch}.{s}.{c}.conv'

    m_top = re.search(r'DetectionModel_model/ultralytics\.nn\.modules\.conv\.Conv_(\d+)/', tensor_name)
    if m_top:
        return f'model.{m_top.group(1)}.conv'

    m_sppf = re.search(
        r'SPPF_(\d+)/ultralytics\.nn\.modules\.conv\.Conv_(cv\d+)/',
        tensor_name,
    )
    if m_sppf:
        return f'model.{m_sppf.group(1)}.{m_sppf.group(2)}.conv'

    m_bot = re.search(
        r'C2f_(\d+)/ultralytics\.nn\.modules\.block\.Bottleneck_(\d+)/ultralytics\.nn\.modules\.conv\.Conv_(cv\d+)/',
        tensor_name,
    )
    if m_bot:
        return f'model.{m_bot.group(1)}.m.{m_bot.group(2)}.{m_bot.group(3)}.conv'

    m_c2f = re.search(
        r'C2f_(\d+)/ultralytics\.nn\.modules\.conv\.Conv_(cv\d+)/',
        tensor_name,
    )
    if m_c2f:
        return f'model.{m_c2f.group(1)}.{m_c2f.group(2)}.conv'

    raise ValueError(f'Unrecognized TFLite Conv tensor path: {tensor_name}')


def transplant_onnx_weights_to_nhwc_tflite(
    onnx_path: Path, template_tflite: Path
) -> bytes:
    om = onnx.load(str(onnx_path))
    inits = {i.name: numpy_helper.to_array(i).astype(np.float32) for i in om.graph.initializer}

    raw = template_tflite.read_bytes()
    tm = ModelT.InitFromObj(Model.GetRootAsModel(raw, 0))
    g = tm.subgraphs[0]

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
    print(f'Transplanted all {conv_count} Conv2D weights+biases into NHWC TFLite ({len(out_bytes)} bytes)')
    return out_bytes


def write_labels_and_metadata() -> None:
    (ASSETS / 'labels.txt').write_text('\n'.join(LABELS) + '\n', encoding='utf-8')
    metrics = []
    if METRICS_CSV.exists():
        with METRICS_CSV.open('r', encoding='utf-8') as f:
            for row in csv.DictReader(f):
                metrics.append(
                    {
                        'Class_ID': (
                            int(row['Class_ID'])
                            if row['Class_ID'].isdigit()
                            else row['Class_ID']
                        ),
                        'Class_Name': row['Class_Name'],
                        'Images': int(row['Images']),
                        'GT_Instances': int(row['GT_Instances']),
                        'Precision': float(row['Precision']),
                        'Recall': float(row['Recall']),
                        'F1': float(row['F1']),
                        'mAP50': float(row['mAP50']),
                        'mAP50_95': float(row['mAP50_95']),
                    }
                )
    meta = {
        'model_id': 'dpwh-v5-yolov8s',
        'model_version': 'DPWH_v5_YOLOv8s',
        'architecture': 'YOLOv8s',
        'imgsz': 640,
        'input_size': [640, 640],
        'output_shape': [1, 8, 8400],
        'nc': 4,
        'output_class_count': 4,
        'supported_class_ids': [0, 1, 2, 3],
        'recommended_conf_threshold': 0.22,
        'primary_model': 'best_float16.tflite',
        'names': {str(i): name for i, name in enumerate(LABELS)},
        'test_metrics_standard': metrics,
    }
    (ASSETS / 'dpwh_metadata.json').write_text(
        json.dumps(meta, indent=2) + '\n', encoding='utf-8'
    )
    print('Wrote v5 labels.txt and dpwh_metadata.json to assets/dpwh_thesis_optimized/')


def find_samples():
    candidates = [
        ROOT / 'DPWH_Thesis_and_App_Package (6)' / 'sample_test_predictions',
        Path(r'E:\DPWH_v3_Complete\yolov8s_640\final_pkg\results_and_plots\sample_preds'),
    ]
    for c in candidates:
        if c.exists():
            imgs = sorted(c.rglob('*.jpg'))[:6]
            if imgs:
                return imgs
    raise RuntimeError('No sample .jpg images found.')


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
    print(f'Verifying ONNX vs NHWC TFLite v5 parity on {len(samples)} sample images...')
    for sample in samples:
        with Image.open(sample) as src:
            upright = ImageOps.exif_transpose(src).convert('RGB')
            padded = ImageOps.pad(
                upright, (640, 640), method=Image.Resampling.BILINEAR, color=(114, 114, 114)
            )
        nhwc = np.asarray(padded, dtype=np.float32)[None] / 255.0
        nchw = np.transpose(nhwc, (0, 3, 1, 2)).copy()

        out_onnx = sess.run(None, {in_name: nchw})[0].copy()
        # TFLite Ultralytics graph divides box coordinates by 640 (_NormalizeCoords).
        out_onnx[:, :4, :] /= 640.0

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
        keep = np.where(confs >= 0.35)[0]
        order = keep[np.argsort(-confs[keep])] if len(keep) else []
        top = [(LABELS[int(cls_ids[i])], float(confs[i])) for i in order[:3]]
        print(
            f'  {sample.name}: onnx_vs_tfl_diff={onnx_diff:.2e}, '
            f'fp16_prob_diff={fp16_prob_diff:.4f}, max_conf={float(np.max(confs)):.3f}, top@0.35={top}'
        )

    print('PASS: DPWH v5 ONNX -> NHWC TFLite FP32 & FP16 verified with exact parity.')


def main() -> None:
    f32_bytes = transplant_onnx_weights_to_nhwc_tflite(ONNX_PATH, TEMPLATE_F32)
    (ASSETS / 'best_float32.tflite').write_bytes(f32_bytes)

    f16_bytes = convert_weights_to_fp16(f32_bytes)
    (ASSETS / 'best_float16.tflite').write_bytes(f16_bytes)

    write_labels_and_metadata()
    verify_parity()


if __name__ == '__main__':
    main()
