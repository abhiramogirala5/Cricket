package com.gullyumpire.gully_umpire;

import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtException;
import ai.onnxruntime.OrtSession;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.Collections;
import java.util.Arrays;

/** One caller at a time, on the analysis thread. No predicted boxes. */
public final class CricketDetector implements BallEngine {
    private static final int SIDE = 832;
    private final OrtEnvironment env = OrtEnvironment.getEnvironment();
    private final OrtSession session;
    private final FloatBuffer input = ByteBuffer.allocateDirect(3 * SIDE * SIDE * 4)
        .order(ByteOrder.nativeOrder()).asFloatBuffer();

    public CricketDetector(byte[] weights) throws OrtException {
        try (OrtSession.SessionOptions options = new OrtSession.SessionOptions()) {
            options.setIntraOpNumThreads(2);
            options.setInterOpNumThreads(1);
            options.setMemoryPatternOptimization(false);
            session = env.createSession(weights, options);
        }
    }

    private static float normalized(float value) {
        return Math.min(255f, Math.max(0f, value)) / 255f;
    }

    @Override
    public double[] detect(byte[] image, int width, int height, int stride, int rotation,
                           boolean color) throws OrtException {
        if (width < 8 || height < 8 || width > 8192 || height > 8192 || stride < width ||
            stride > 16384 || rotation < 0 || rotation >= 360 || rotation % 90 != 0 ||
            image.length < height * stride || (color && ((width | height | stride) % 2 != 0 ||
            image.length < height * stride * 3 / 2))) {
            throw new IllegalArgumentException("Unsupported camera plane");
        }
        boolean swap = rotation == 90 || rotation == 270;
        int uprightW = swap ? height : width, uprightH = swap ? width : height;
        float scale = (float)SIDE / Math.max(width, height);
        int w = Math.max(1, Math.round(uprightW * scale));
        int h = Math.max(1, Math.round(uprightH * scale));
        int cols = ((w + 31) / 32) * 32, rows = ((h + 31) / 32) * 32;
        int left = (cols - w) / 2, top = (rows - h) / 2, area = rows * cols;
        input.clear();
        input.limit(3 * area);
        for (int j = 0; j < rows; j++) {
            for (int i = 0; i < cols; i++) {
                int index = j * cols + i;
                if (i < left || i >= left + w || j < top || j >= top + h) {
                    for (int channel = 0; channel < 3; channel++) {
                        input.put(index + area * channel, 114f / 255);
                    }
                    continue;
                }
                float u = (i - left + .5f) * uprightW / w - .5f;
                float v = (j - top + .5f) * uprightH / h - .5f;
                float sx = swap ? v : u, sy = swap ? u : v;
                if (rotation == 180 || rotation == 270) sx = width - 1 - sx;
                if (rotation == 90 || rotation == 180) sy = height - 1 - sy;
                sx = Math.max(0, Math.min(width - 1, sx));
                sy = Math.max(0, Math.min(height - 1, sy));
                int x = Math.min(width - 2, (int)sx), y = Math.min(height - 2, (int)sy);
                float dx = sx - x, dy = sy - y;
                int p = y * stride + x;
                float a = (1 - dx) * (image[p] & 255) + dx * (image[p + 1] & 255);
                float b = (1 - dx) * (image[p + stride] & 255) + dx * (image[p + stride + 1] & 255);
                float luma = (1 - dy) * a + dy * b;
                float red = luma, green = luma, blue = luma;
                if (color) {
                    int uv = (height + ((int)(sy + .5f) / 2)) * stride + ((int)(sx + .5f) & ~1);
                    int cr = (image[uv] & 255) - 128, cb = (image[uv + 1] & 255) - 128;
                    float base = 1.164f * (luma - 16);
                    red = base + 1.596f * cr;
                    green = base - .813f * cr - .391f * cb;
                    blue = base + 2.018f * cb;
                }
                input.put(index, normalized(red));
                input.put(index + area, normalized(green));
                input.put(index + 2 * area, normalized(blue));
            }
        }
        double[] first = infer(rows, cols, w, h, left, top, color);
        // Only a saved replay can wait for a second view. Reuse the normalized
        // tensor, leaving asymmetric letterbox padding in its original place.
        if (color || (first.length > 0 && first[3] >= .40)) return first;
        for (int channel = 0; channel < 3; channel++) {
            for (int j = top; j < top + h; j++) {
                int start = channel * area + j * cols + left;
                for (int i = 0; i < w / 2; i++) {
                    int a = start + i, b = start + w - 1 - i;
                    float temp = input.get(a);
                    input.put(a, input.get(b));
                    input.put(b, temp);
                }
            }
        }
        double[] retry = infer(rows, cols, w, h, left, top, false);
        if (retry.length == 0 || (first.length > 0 && retry[3] <= first[3])) return first;
        for (int i = 0; i < retry.length; i += 4) retry[i] = 1 - retry[i];
        return retry;
    }

    private double[] infer(int rows, int cols, int w, int h, int left, int top, boolean color)
            throws OrtException {
        input.rewind();
        try (OnnxTensor rgb = OnnxTensor.createTensor(env, input, new long[]{1,3,rows,cols});
             OrtSession.Result result = session.run(Collections.singletonMap("rgb", rgb))) {
            Object output = result.get(0).getValue();
            if (output instanceof float[][]) {
                return candidates((float[][])output, w, h, left, top, color);
            }
            // Support a previously exported single-box asset.
            float[] box = (float[])output;
            return new double[]{(box[0] - left) / w, (box[1] - top) / h,
                Math.min(box[2], box[3]) / h, box[4]};
        }
    }

    // Greedy centre suppression in upright pixel units. Adjacent anchors
    // often describe the same tiny ball. Bound both channel size and work.
    static double[] candidates(float[][] boxes, int w, int h, int left, int top, boolean color) {
        if (boxes.length != 5) throw new IllegalArgumentException("Expected xywh and score");
        double[] out = new double[6 * 4];
        int used = 0;
        final float floor = color ? .10f : .18f;
        for (int pass = 0; pass < 6; pass++) {
            int best = -1;
            float score = 0;
            search: for (int j = 0; j < boxes[4].length; j++) {
                float s = boxes[4][j];
                if (!(s >= floor && s <= 1 && s > score)) continue;
                float x = boxes[0][j] - left, y = boxes[1][j] - top;
                float d = Math.min(boxes[2][j], boxes[3][j]);
                if (!(x >= 0 && x < w && y >= 0 && y < h && d > 0 && d <= .12 * h)) continue;
                for (int k = 0; k < used; k += 4) {
                    double dx = x - out[k] * w, dy = y - out[k+1] * h;
                    double radius = Math.max(2, .7 * Math.max(d, out[k+2] * h));
                    if (dx*dx + dy*dy <= radius*radius) continue search;
                }
                best = j;
                score = s;
            }
            if (best < 0) break;
            out[used++] = (boxes[0][best] - left) / w;
            out[used++] = (boxes[1][best] - top) / h;
            out[used++] = Math.min(boxes[2][best], boxes[3][best]) / h;
            out[used++] = score;
        }
        return Arrays.copyOf(out, used);
    }

    @Override public void close() throws OrtException { session.close(); }
}
