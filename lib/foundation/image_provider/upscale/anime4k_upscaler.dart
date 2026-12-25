// Ported from Venera-SSR lib/utils/anime4k/anime4k_upscaler.dart @ 07ac77f.
// Unified adaptation: none needed (only dart:/flutter/image imports).
// Algorithm untouched: self-made Anime4K v1 "Push Pixels" approximation
// (bilinear upscale + Unblur + Sobel gradient refine, edge-protect 100).
// Not wired into the reader render chain; see task a15-anime4k report.
// (dropped redundant dart:typed_data import: re-exported by foundation,
// flagged by analyze --fatal-infos as unnecessary_import).
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'anime4k_native.dart';
import 'native_png.dart';

part 'anime4k_upscaler_filters.dart';

/// Anime4K 超分辨率算法实现
///
/// 基于 Anime4K v1.0 的 "Push Pixels" 算法，
/// 通过梯度上升将像素推向边缘，实现动漫/漫画图像的实时高质量放大。
///
/// 算法步骤：
/// 1. 双线性插值放大图像到目标分辨率
/// 2. 计算亮度图
/// 3. 线条细化（Unblur）：将暗像素推向亮区域以细化线条
/// 4. 计算 Sobel 梯度
/// 5. 梯度精炼（Gradient Refine）：利用梯度信息将像素推向边缘
class Anime4KUpscaler {
  /// 边缘保护阈值 (0-255)：Sobel 梯度幅值高于此值的像素视为"清晰边/细线"，
  /// Unblur 步骤会跳过它们，避免把漫画细线/排线侵蚀掉（核心质量修复）。
  static const int _kEdgeProtectThreshold = 100;

  /// 推送强度 (0.0 - 1.0)，控制像素推送力度
  final double pushStrength;

  /// 梯度精炼强度 (0.0 - 1.0)
  final double pushGradStrength;

  /// 放大倍数
  final double scaleFactor;

  Anime4KUpscaler({
    this.pushStrength = 0.31,
    this.pushGradStrength = 1.0,
    this.scaleFactor = 2.0,
  });

  /// 在 Isolate 中处理图像超分
  /// [params] Anime4K 处理参数
  /// 返回处理后的图像字节数据 (PNG 格式)
  static Future<Uint8List?> processInIsolate(Anime4KParams params) async {
    try {
      return await compute(_processImage, params);
    } catch (e, s) {
      debugPrint('Anime4K processing error: $e\n$s');
      // Fallback: process in the current isolate so that transient isolate
      // failures (e.g. on constrained CI runners) do not silently disable
      // the feature.
      return _processImage(params);
    }
  }

  /// 在 Isolate 中执行的静态方法
  static Uint8List? _processImage(Anime4KParams params) {
    try {
      final upscaler = Anime4KUpscaler(
        pushStrength: params.pushStrength,
        pushGradStrength: params.pushGradStrength,
        scaleFactor: params.scaleFactor,
      );

      final srcImage = img.decodeImage(params.imageBytes);
      if (srcImage == null) {
        debugPrint('Anime4K: failed to decode image bytes');
        return null;
      }

      final int newWidth = (srcImage.width * params.scaleFactor).round();
      final int newHeight = (srcImage.height * params.scaleFactor).round();

      // Native fusion fast path: 2x bilinear + Push in one FFI call, skipping
      // the pure-Dart copyResize (~80 ms/page). Other scales use copyResize.
      if (params.scaleFactor == 2.0) {
        final Uint8List? fused = Anime4KNative.upscale2x(
          srcImage.getBytes(order: img.ChannelOrder.rgba),
          srcImage.width,
          srcImage.height,
          (params.pushStrength * 255).round().clamp(0, 0xFFFF),
          (params.pushGradStrength * 255).round().clamp(0, 0xFFFF),
        );
        if (fused != null) {
          return encodeUpscalePng(fused, newWidth, newHeight);
        }
      }

      final img.Image upscaled = img.copyResize(
        srcImage,
        width: newWidth,
        height: newHeight,
        interpolation: img.Interpolation.linear,
      );

      // Native fast path: one FFI call over the post-resize pipeline.
      try {
        final Uint8List rgba = Anime4KNative.process(
          upscaled,
          (params.pushStrength * 255).round().clamp(0, 0xFFFF),
          (params.pushGradStrength * 255).round().clamp(0, 0xFFFF),
        );
        return encodeUpscalePng(rgba, newWidth, newHeight);
      } catch (_) {
        // Native library not built for this platform; Dart fallback below.
      }

      final result = upscaler.upscalePixels(upscaled);
      return encodeUpscalePng(
        result.getBytes(order: img.ChannelOrder.rgba),
        result.width,
        result.height,
      );
    } catch (e, s) {
      debugPrint('Anime4K upscale error: $e\n$s');
      return null;
    }
  }

  /// 直接在当前 Isolate 中处理图像（用于测试或作为 compute 失败时的回退）
  static Uint8List? processDirect(Anime4KParams params) {
    return _processImage(params);
  }

  /// 对图像执行 Anime4K 超分处理
  img.Image upscale(img.Image source) {
    // 步骤1: 双线性插值放大
    final int newWidth = (source.width * scaleFactor).round();
    final int newHeight = (source.height * scaleFactor).round();

    final img.Image upscaled = img.copyResize(
      source,
      width: newWidth,
      height: newHeight,
      interpolation: img.Interpolation.linear,
    );
    return upscalePixels(upscaled);
  }

  /// 放大后全流程（亮度→边缘→unblur→梯度→精炼→写回）。
  /// Native 缺失时的回退与 [upscale] 共用，保证逐字节一致。
  img.Image upscalePixels(img.Image upscaled) {
    final int width = upscaled.width;
    final int height = upscaled.height;
    final int size = width * height;

    // 提取颜色数据到平面数组
    final Int32List colorData = Int32List(size);
    final Uint8List lumData = Uint8List(size);
    final Int32List tempColorData = Int32List(size);
    final Uint8List tempLumData = Uint8List(size);

    // 填充颜色数据
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final pixel = upscaled.getPixel(x, y);
        final int idx = y * width + x;
        colorData[idx] = _toARGB(
          pixel.a.toInt(),
          pixel.r.toInt(),
          pixel.g.toInt(),
          pixel.b.toInt(),
        );
      }
    }

    // 步骤2: 计算亮度
    _computeLuminance(colorData, lumData, size);

    // 步骤2.5: 计算边缘掩码（Sobel 梯度幅值），用于保护清晰边/细线不被 Unblur 侵蚀
    final Uint8List edgeMask = _computeEdgeMask(lumData, width, height);

    // 步骤3: 线条细化 (Unblur)
    final int unblurStrength = (pushStrength * 255).round().clamp(0, 0xFFFF);
    int remaining = unblurStrength;
    bool forward = true;

    while (remaining > 0) {
      final int current = remaining.clamp(0, 255);
      if (forward) {
        _unblur(
          colorData,
          lumData,
          tempColorData,
          tempLumData,
          width,
          height,
          current,
          edgeMask,
        );
      } else {
        _unblur(
          tempColorData,
          tempLumData,
          colorData,
          lumData,
          width,
          height,
          current,
          edgeMask,
        );
      }
      forward = !forward;
      remaining -= current;
    }

    // 确保数据在 colorData/lumData 中
    if (!forward) {
      colorData.setAll(0, tempColorData);
      lumData.setAll(0, tempLumData);
    }

    // 步骤4: 计算 Sobel 梯度
    _computeGradient(
      colorData,
      lumData,
      tempColorData,
      tempLumData,
      width,
      height,
    );
    // 结果在 tempColorData/tempLumData 中
    colorData.setAll(0, tempColorData);
    lumData.setAll(0, tempLumData);

    // 步骤5: 梯度精炼
    final int refineStrength = (pushGradStrength * 255).round().clamp(
      0,
      0xFFFF,
    );
    remaining = refineStrength;
    forward = true;

    while (remaining > 0) {
      final int current = remaining.clamp(0, 255);
      if (forward) {
        _gradientRefine(
          colorData,
          lumData,
          tempColorData,
          tempLumData,
          width,
          height,
          current,
        );
      } else {
        _gradientRefine(
          tempColorData,
          tempLumData,
          colorData,
          lumData,
          width,
          height,
          current,
        );
      }
      forward = !forward;
      remaining -= current;
    }

    // 确保数据在 colorData 中
    if (!forward) {
      colorData.setAll(0, tempColorData);
    }

    // 写回图像
    final img.Image result = img.Image(
      width: width,
      height: height,
      numChannels: 4,
    );
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final int idx = y * width + x;
        final int argb = colorData[idx];
        result.setPixelRgba(
          x,
          y,
          _getRed(argb),
          _getGreen(argb),
          _getBlue(argb),
          _getAlpha(argb),
        );
      }
    }

    return result;
  }

  // ============ 辅助函数 ============

  static int _getAlpha(int argb) => (argb >> 24) & 0xFF;

  static int _getRed(int argb) => (argb >> 16) & 0xFF;

  static int _getGreen(int argb) => (argb >> 8) & 0xFF;

  static int _getBlue(int argb) => argb & 0xFF;

  static int _toARGB(int a, int r, int g, int b) {
    return ((a.clamp(0, 255) << 24) |
        (r.clamp(0, 255) << 16) |
        (g.clamp(0, 255) << 8) |
        b.clamp(0, 255));
  }

  static int _getLuminance(int r, int g, int b) {
    return ((r + r + g + g + g + b) ~/ 6).clamp(0, 255);
  }

  /// 比较3个暗像素是否都小于3个亮像素
  static bool _compareLum3(int d0, int d1, int d2, int l0, int l1, int l2) {
    return d0 < l0 &&
        d0 < l1 &&
        d0 < l2 &&
        d1 < l0 &&
        d1 < l1 &&
        d1 < l2 &&
        d2 < l0 &&
        d2 < l1 &&
        d2 < l2;
  }

  /// 比较3个暗像素是否都小于4个亮像素
  static bool _compareLum4(
    int d0,
    int d1,
    int d2,
    int l0,
    int l1,
    int l2,
    int l3,
  ) {
    return d0 < l0 &&
        d0 < l1 &&
        d0 < l2 &&
        d0 < l3 &&
        d1 < l0 &&
        d1 < l1 &&
        d1 < l2 &&
        d1 < l3 &&
        d2 < l0 &&
        d2 < l1 &&
        d2 < l2 &&
        d2 < l3;
  }

  static int _averageGray(int d0, int d1, int d2) {
    return ((d0 + d1 + d2) ~/ 3).clamp(0, 255);
  }

  static int _averageRGB(int c0, int c1, int c2) {
    final int ra = (_getRed(c0) + _getRed(c1) + _getRed(c2)) ~/ 3;
    final int ga = (_getGreen(c0) + _getGreen(c1) + _getGreen(c2)) ~/ 3;
    final int ba = (_getBlue(c0) + _getBlue(c1) + _getBlue(c2)) ~/ 3;
    final int aa = (_getAlpha(c0) + _getAlpha(c1) + _getAlpha(c2)) ~/ 3;
    return _toARGB(aa, ra, ga, ba);
  }

  static int _weightedAverageGray(int d0, int d1, int alpha) {
    return ((d0 * (255 - alpha) + d1 * alpha) ~/ 255).clamp(0, 255);
  }

  static int _weightedAverageRGB(int c0, int c1, int alpha) {
    final int ra = (_getRed(c0) * (255 - alpha) + _getRed(c1) * alpha) ~/ 255;
    final int ga =
        (_getGreen(c0) * (255 - alpha) + _getGreen(c1) * alpha) ~/ 255;
    final int ba = (_getBlue(c0) * (255 - alpha) + _getBlue(c1) * alpha) ~/ 255;
    final int aa =
        (_getAlpha(c0) * (255 - alpha) + _getAlpha(c1) * alpha) ~/ 255;
    return _toARGB(aa, ra, ga, ba);
  }
}
