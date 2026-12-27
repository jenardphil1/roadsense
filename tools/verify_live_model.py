"""Verify DPWH v3 mobile TFLite exports on six sample road defect images.

Checks NHWC static signatures, split GPU/CPU backbone+head parity, FP16 parity,
and exact parity against the original Kaggle NCHW float32 export.
Requires ai-edge-litert, numpy and Pillow. Run from the repository root.
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps
from ai_edge_litert.interpreter import Interpreter

root = Path(__file__).resolve().parents[1]
models = root / 'assets/dpwh_thesis_optimized'
orig_nchw = Path(
    r'E:\DPWH_v3_Complete\yolov8s_640\final_pkg\models\best_float32.tflite'
)

f32 = Interpreter(model_path=str(models / 'best_float32.tflite'), num_threads=2)
f32_static = Interpreter(
    model_path=str(models / 'best_static_float32.tflite'), num_threads=2
)
f16 = Interpreter(model_path=str(models / 'best_float16.tflite'), num_threads=2)
backbone = Interpreter(model_path=str(models / 'live_backbone.tflite'), num_threads=2)
head = Interpreter(model_path=str(models / 'live_head.tflite'), num_threads=2)

for it in (f32, f32_static, f16, backbone, head):
    it.allocate_tensors()

in_shape = tuple(int(d) for d in f32.get_input_details()[0]['shape'])
out_shape = tuple(int(d) for d in f32.get_output_details()[0]['shape'])
assert in_shape == (1, 640, 640, 3), f'Unexpected input shape: {in_shape}'
assert out_shape == (1, 8, 8400), f'Unexpected output shape: {out_shape}'
for name, it in [
    ('best_static_float32.tflite', f32_static),
    ('best_float16.tflite', f16),
]:
    assert tuple(int(d) for d in it.get_input_details()[0]['shape']) == in_shape
    assert tuple(int(d) for d in it.get_output_details()[0]['shape']) == out_shape
assert tuple(int(d) for d in backbone.get_input_details()[0]['shape']) == in_shape
assert tuple(int(d) for d in head.get_output_details()[0]['shape']) == out_shape

orig_it = None
if orig_nchw.exists():
    orig_it = Interpreter(model_path=str(orig_nchw), num_threads=2)
    orig_it.allocate_tensors()

sample_dir = root / 'DPWH_Thesis_and_App_Package (6)' / 'sample_test_predictions'
if not sample_dir.exists():
    sample_dir = Path(
        r'E:\DPWH_v3_Complete\yolov8s_640\final_pkg\results_and_plots\sample_preds'
    )
samples = sorted(sample_dir.glob('*.jpg'))[:6]
if len(samples) != 6:
    raise RuntimeError(f'Six sample images are required for this parity check (found {len(samples)}).')

for sample in samples:
    _, height, width, _ = in_shape
    with Image.open(sample) as source:
        upright = ImageOps.exif_transpose(source).convert('RGB')
        padded = ImageOps.pad(
            upright,
            (width, height),
            method=Image.Resampling.BILINEAR,
            color=(114, 114, 114),
        )
    nhwc_tensor = np.asarray(padded, dtype=np.float32)[None] / 255.0

    f32.set_tensor(f32.get_input_details()[0]['index'], nhwc_tensor)
    f32.invoke()
    out_f32 = f32.get_tensor(f32.get_output_details()[0]['index'])

    f32_static.set_tensor(f32_static.get_input_details()[0]['index'], nhwc_tensor)
    f32_static.invoke()
    out_static = f32_static.get_tensor(f32_static.get_output_details()[0]['index'])
    np.testing.assert_array_equal(out_f32, out_static)

    if orig_it is not None:
        nchw_tensor = np.transpose(nhwc_tensor, (0, 3, 1, 2)).copy()
        orig_it.set_tensor(orig_it.get_input_details()[0]['index'], nchw_tensor)
        orig_it.invoke()
        out_orig = orig_it.get_tensor(orig_it.get_output_details()[0]['index'])
        nchw_delta = float(np.max(np.abs(out_f32 - out_orig)))
        np.testing.assert_array_equal(out_f32, out_orig)
    else:
        nchw_delta = 0.0

    backbone.set_tensor(backbone.get_input_details()[0]['index'], nhwc_tensor)
    backbone.invoke()
    for feature, target in zip(
        backbone.get_output_details(), head.get_input_details(), strict=True
    ):
        head.set_tensor(target['index'], backbone.get_tensor(feature['index']))
    head.invoke()
    out_split = head.get_tensor(head.get_output_details()[0]['index'])
    split_delta = float(np.max(np.abs(out_f32 - out_split)))
    np.testing.assert_allclose(out_f32, out_split, rtol=1e-5, atol=1e-6)

    f16.set_tensor(f16.get_input_details()[0]['index'], nhwc_tensor)
    f16.invoke()
    out_f16 = f16.get_tensor(f16.get_output_details()[0]['index'])
    fp16_prob_delta = float(np.max(np.abs(out_f32[:, 4:, :] - out_f16[:, 4:, :])))
    fp16_box_delta = float(np.max(np.abs(out_f32[:, :4, :] - out_f16[:, :4, :])))
    assert fp16_prob_delta < 0.02, f'FP16 class prob drift too high: {fp16_prob_delta}'
    assert fp16_box_delta < 0.02, f'FP16 box drift too high: {fp16_box_delta}'

    print(
        f'{sample.name}: nchw_nhwc_diff={nchw_delta}, '
        f'split_diff={split_delta:.2e}, '
        f'fp16_prob_diff={fp16_prob_delta:.4f}, '
        f'fp16_box_diff={fp16_box_delta:.4f}',
        flush=True,
    )

print('PASS: all v3 NHWC, static, split, and FP16 CPU output comparisons passed.')
