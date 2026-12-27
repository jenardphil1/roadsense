"""Verify DPWH v4 mobile TFLite exports on sample road defect images.

Prints tensor contracts, checks NHWC [1, 640, 640, 3] -> [1, 8, 8400] shapes/dtypes,
verifies bit-for-bit NCHW vs NHWC parity for best_int8 and best_float32,
and reports smoke-test detections at conf >= 0.35.
"""
from pathlib import Path
import numpy as np
from PIL import Image, ImageOps

try:
    from ai_edge_litert.interpreter import Interpreter
except ImportError:
    try:
        from tflite_runtime.interpreter import Interpreter
    except ImportError:
        import tensorflow as tf
        Interpreter = tf.lite.Interpreter

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / 'assets/dpwh_thesis_optimized'
SRC_DIR = Path(
    r'E:\DPWH_v4_Complete\DPWH_v4_Balanced_4Class_Complete\02_Trained_Models\yolov8s_640_recommended'
)
LABELS = [l.strip() for l in (ASSETS / 'labels.txt').read_text(encoding='utf-8').splitlines() if l.strip()]


def describe_interpreter(name: str, it: Interpreter) -> None:
    print(f'=== {name} ===')
    for kind, details in [('INPUT', it.get_input_details()), ('OUTPUT', it.get_output_details())]:
        for d in details:
            print(
                f"  {kind} {d['name']} shape={d['shape'].tolist()} dtype={d['dtype']} quant={d['quantization']}"
            )


def decode_top_detections(output: np.ndarray, conf_thresh: float = 0.35):
    # output shape: [1, 8, 8400]
    scores = output[0, 4:, :]  # [4, 8400]
    cls_ids = np.argmax(scores, axis=0)
    confs = np.max(scores, axis=0)
    keep = np.where(confs >= conf_thresh)[0]
    if len(keep) == 0:
        return [], float(np.max(confs))
    order = keep[np.argsort(-confs[keep])]
    top = []
    for idx in order[:5]:
        c = int(cls_ids[idx])
        top.append((LABELS[c], float(confs[idx])))
    return top, float(np.max(confs))


def find_samples():
    candidates = [
        ROOT / 'DPWH_Thesis_and_App_Package (6)' / 'sample_test_predictions',
        Path(r'E:\DPWH_v4_Complete\DPWH_v4_Balanced_4Class_Complete'),
        Path(r'E:\DPWH_v3_Complete\yolov8s_640\final_pkg\results_and_plots\sample_preds'),
    ]
    for c in candidates:
        if c.exists():
            imgs = sorted(c.rglob('*.jpg'))[:6]
            if imgs:
                return imgs
    raise RuntimeError('No sample .jpg images found for smoke verification.')


def main() -> None:
    nhwc_int8 = Interpreter(model_path=str(ASSETS / 'best_int8.tflite'), num_threads=2)
    nhwc_f16 = Interpreter(model_path=str(ASSETS / 'best_float16.tflite'), num_threads=2)
    nhwc_f32 = Interpreter(model_path=str(ASSETS / 'best_float32.tflite'), num_threads=2)
    orig_int8 = Interpreter(model_path=str(SRC_DIR / 'best_int8.tflite'), num_threads=2)
    orig_f32 = Interpreter(model_path=str(SRC_DIR / 'best_float32.tflite'), num_threads=2)

    for name, it in [
        ('assets/best_int8.tflite (NHWC)', nhwc_int8),
        ('assets/best_float16.tflite (NHWC)', nhwc_f16),
        ('assets/best_float32.tflite (NHWC)', nhwc_f32),
        ('orig/best_int8.tflite (NCHW)', orig_int8),
        ('orig/best_float32.tflite (NCHW)', orig_f32),
    ]:
        it.allocate_tensors()
        describe_interpreter(name, it)

    for it in (nhwc_int8, nhwc_f16, nhwc_f32):
        in_d = it.get_input_details()[0]
        out_d = it.get_output_details()[0]
        assert tuple(int(x) for x in in_d['shape']) == (1, 640, 640, 3)
        assert in_d['dtype'] == np.float32
        assert tuple(int(x) for x in out_d['shape']) == (1, 8, 8400)
        assert out_d['dtype'] == np.float32

    samples = find_samples()
    print(f'\nRunning parity + smoke check on {len(samples)} sample images...')
    for sample in samples:
        with Image.open(sample) as source:
            upright = ImageOps.exif_transpose(source).convert('RGB')
            padded = ImageOps.pad(
                upright, (640, 640), method=Image.Resampling.BILINEAR, color=(114, 114, 114)
            )
        nhwc = np.asarray(padded, dtype=np.float32)[None] / 255.0
        nchw = np.transpose(nhwc, (0, 3, 1, 2)).copy()

        def run(it, x):
            it.set_tensor(it.get_input_details()[0]['index'], x)
            it.invoke()
            return it.get_tensor(it.get_output_details()[0]['index']).copy()

        out_int8 = run(nhwc_int8, nhwc)
        out_orig_int8 = run(orig_int8, nchw)
        int8_nchw_diff = float(np.max(np.abs(out_int8 - out_orig_int8)))
        assert int8_nchw_diff == 0.0, f'INT8 NCHW/NHWC mismatch: {int8_nchw_diff}'

        out_f32 = run(nhwc_f32, nhwc)
        out_orig_f32 = run(orig_f32, nchw)
        f32_nchw_diff = float(np.max(np.abs(out_f32 - out_orig_f32)))
        assert f32_nchw_diff == 0.0, f'FP32 NCHW/NHWC mismatch: {f32_nchw_diff}'

        out_f16 = run(nhwc_f16, nhwc)
        int8_prob_diff = float(np.max(np.abs(out_f32[:, 4:, :] - out_int8[:, 4:, :])))
        int8_box_diff = float(np.max(np.abs(out_f32[:, :4, :] - out_int8[:, :4, :])))
        f16_prob_diff = float(np.max(np.abs(out_f32[:, 4:, :] - out_f16[:, 4:, :])))

        det_int8, max_int8 = decode_top_detections(out_int8, 0.35)
        det_f32, max_f32 = decode_top_detections(out_f32, 0.35)
        print(
            f'  {sample.name}: nchw_nhwc_diff(int8={int8_nchw_diff:.1e}, f32={f32_nchw_diff:.1e}) | '
            f'int8_vs_f32(prob={int8_prob_diff:.4f}, box={int8_box_diff:.4f}) | f16_prob_diff={f16_prob_diff:.4f}\n'
            f'    FP32 top@0.35 (max={max_f32:.3f}): {det_f32[:3]}\n'
            f'    INT8 top@0.35 (max={max_int8:.3f}): {det_int8[:3]}'
        )

    print('PASS: all v4 NHWC, bit-for-bit parity, and smoke detections verified.')


if __name__ == '__main__':
    main()
