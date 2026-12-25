part of 'anime4k_upscaler.dart';

/// Anime4K 处理参数（用于 Isolate 传递）
class Anime4KParams {
  final Uint8List imageBytes;
  final double pushStrength;
  final double pushGradStrength;
  final double scaleFactor;

  const Anime4KParams({
    required this.imageBytes,
    this.pushStrength = 0.31,
    this.pushGradStrength = 1.0,
    this.scaleFactor = 2.0,
  });
}

extension _Anime4KUpscalerFilters on Anime4KUpscaler {
  // ============ 核心算法函数 ============

  /// 计算亮度
  void _computeLuminance(Int32List colorData, Uint8List lumData, int size) {
    for (int i = 0; i < size; i++) {
      final int rgb = colorData[i];
      final int r = Anime4KUpscaler._getRed(rgb);
      final int g = Anime4KUpscaler._getGreen(rgb);
      final int b = Anime4KUpscaler._getBlue(rgb);
      lumData[i] = Anime4KUpscaler._getLuminance(r, g, b);
    }
  }

  /// 计算 Sobel 梯度幅值掩码（0-255），用于在 Unblur 前识别清晰边/细线。
  /// 梯度越高的像素越可能是线条或锐边，应被保护以免被 Unblur 侵蚀。
  Uint8List _computeEdgeMask(Uint8List lumData, int width, int height) {
    final Uint8List mask = Uint8List(width * height);
    for (int y = 0; y < height; y++) {
      final int yn = y == 0 ? 0 : -width;
      final int yp = y == height - 1 ? 0 : width;
      for (int x = 0; x < width; x++) {
        final int id = y * width + x;
        final int xn = x == 0 ? 0 : -1;
        final int xp = x == width - 1 ? 0 : 1;

        final int tl = lumData[id + yn + xn];
        final int t = lumData[id + yn];
        final int tr = lumData[id + yn + xp];
        final int l = lumData[id + xn];
        final int r = lumData[id + xp];
        final int bl = lumData[id + yp + xn];
        final int b = lumData[id + yp];
        final int br = lumData[id + yp + xp];

        final int xSobel = (-tl + tr - l - l + r + r - bl + br).abs();
        final int ySobel = (-tl - t - t - tr + bl + b + b + br).abs();
        mask[id] = math
            .sqrt(xSobel * xSobel + ySobel * ySobel)
            .round()
            .clamp(0, 255);
      }
    }
    return mask;
  }

  /// 线条细化 (Unblur) - 将暗像素推向亮区域
  ///
  /// [edgeMask] Sobel 梯度幅值掩码（0-255）。梯度高于 [_kEdgeProtectThreshold]
  /// 的像素（清晰边/细线）直接原样保留，避免 Unblur 把漫画细线侵蚀掉。
  void _unblur(
    Int32List srcColor,
    Uint8List srcLum,
    Int32List dstColor,
    Uint8List dstLum,
    int width,
    int height,
    int strength,
    Uint8List edgeMask,
  ) {
    strength = strength.clamp(0, 255);

    for (int y = 0; y < height; y++) {
      final int yn = y == 0 ? 0 : -width;
      final int yp = y == height - 1 ? 0 : width;

      for (int x = 0; x < width; x++) {
        final int id = y * width + x;

        // 边缘保护：清晰边/细线（高梯度）原样保留，防止细线被侵蚀
        if (edgeMask[id] >= Anime4KUpscaler._kEdgeProtectThreshold) {
          dstColor[id] = srcColor[id];
          dstLum[id] = srcLum[id];
          continue;
        }

        final int xn = x == 0 ? 0 : -1;
        final int xp = x == width - 1 ? 0 : 1;

        // 邻域索引
        final int ti = id + yn;
        final int tli = ti + xn;
        final int tri = ti + xp;
        final int li = id + xn;
        final int ri = id + xp;
        final int bi = id + yp;
        final int bli = bi + xn;
        final int bri = bi + xp;

        int lightestColor = srcColor[id];
        int lightestLum = srcLum[id];

        // 检查8个方向的核
        for (int k = 0; k < 8; k++) {
          late int di0, di1, di2;
          late int li0, li1, li2;
          int li3 = id;
          bool l4 = false;

          switch (k) {
            case 0:
              di0 = tli;
              di1 = ti;
              di2 = tri;
              li0 = id;
              li1 = bli;
              li2 = bi;
              li3 = bri;
              l4 = true;
              break;
            case 1:
              di0 = ti;
              di1 = tri;
              di2 = ri;
              li0 = id;
              li1 = li;
              li2 = bi;
              l4 = false;
              break;
            case 2:
              di0 = tri;
              di1 = ri;
              di2 = bri;
              li0 = id;
              li1 = tli;
              li2 = li;
              li3 = bli;
              l4 = true;
              break;
            case 3:
              di0 = ri;
              di1 = bri;
              di2 = bi;
              li0 = id;
              li1 = ti;
              li2 = li;
              l4 = false;
              break;
            case 4:
              di0 = bli;
              di1 = bi;
              di2 = bri;
              li0 = id;
              li1 = tli;
              li2 = ti;
              li3 = tri;
              l4 = true;
              break;
            case 5:
              di0 = li;
              di1 = bli;
              di2 = bi;
              li0 = id;
              li1 = ti;
              li2 = ri;
              l4 = false;
              break;
            case 6:
              di0 = tli;
              di1 = li;
              di2 = bli;
              li0 = id;
              li1 = tri;
              li2 = ri;
              li3 = bri;
              l4 = true;
              break;
            case 7:
              di0 = tli;
              di1 = ti;
              di2 = li;
              li0 = id;
              li1 = bi;
              li2 = ri;
              l4 = false;
              break;
          }

          final int d0 = srcLum[di0];
          final int d1 = srcLum[di1];
          final int d2 = srcLum[di2];
          final int lv0 = srcLum[li0];
          final int lv1 = srcLum[li1];
          final int lv2 = srcLum[li2];

          bool match;
          if (l4) {
            final int lv3 = srcLum[li3];
            match = !Anime4KUpscaler._compareLum4(
              d0,
              d1,
              d2,
              lv0,
              lv1,
              lv2,
              lv3,
            );
          } else {
            match = !Anime4KUpscaler._compareLum3(d0, d1, d2, lv0, lv1, lv2);
          }

          if (match) {
            final int newColor = Anime4KUpscaler._weightedAverageRGB(
              srcColor[id],
              Anime4KUpscaler._averageRGB(
                srcColor[di0],
                srcColor[di1],
                srcColor[di2],
              ),
              strength,
            );
            final int newLum = Anime4KUpscaler._getLuminance(
              Anime4KUpscaler._getRed(newColor),
              Anime4KUpscaler._getGreen(newColor),
              Anime4KUpscaler._getBlue(newColor),
            );
            if (newLum > lightestLum) {
              lightestLum = newLum;
              lightestColor = newColor;
            }
          }
        }

        dstColor[id] = lightestColor;
        dstLum[id] = lightestLum.clamp(0, 255);
      }
    }
  }

  /// 计算 Sobel 梯度
  void _computeGradient(
    Int32List srcColor,
    Uint8List srcLum,
    Int32List dstColor,
    Uint8List dstLum,
    int width,
    int height,
  ) {
    for (int y = 0; y < height; y++) {
      final int yn = y == 0 ? 0 : -width;
      final int yp = y == height - 1 ? 0 : width;

      for (int x = 0; x < width; x++) {
        final int id = y * width + x;
        final int xn = x == 0 ? 0 : -1;
        final int xp = x == width - 1 ? 0 : 1;

        final int topi = id + yn;
        final int topLefti = topi + xn;
        final int topRighti = topi + xp;
        final int lefti = id + xn;
        final int righti = id + xp;
        final int bottomi = id + yp;
        final int bottomLefti = bottomi + xn;
        final int bottomRighti = bottomi + xp;

        final int topLeft = srcLum[topLefti];
        final int top = srcLum[topi];
        final int topRight = srcLum[topRighti];
        final int left = srcLum[lefti];
        final int right = srcLum[righti];
        final int bottomLeft = srcLum[bottomLefti];
        final int bottom = srcLum[bottomi];
        final int bottomRight = srcLum[bottomRighti];

        // Sobel 算子
        final int xSobel =
            (-topLeft +
                    topRight -
                    left -
                    left +
                    right +
                    right -
                    bottomLeft +
                    bottomRight)
                .abs();
        final int ySobel =
            (-topLeft -
                    top -
                    top -
                    topRight +
                    bottomLeft +
                    bottom +
                    bottom +
                    bottomRight)
                .abs();

        final int deriv = math
            .sqrt(xSobel * xSobel + ySobel * ySobel)
            .round()
            .clamp(0, 255);

        dstLum[id] = deriv;
        dstColor[id] = srcColor[id];
      }
    }
  }

  /// 梯度精炼 - 将像素推向边缘
  void _gradientRefine(
    Int32List srcColor,
    Uint8List srcLum,
    Int32List dstColor,
    Uint8List dstLum,
    int width,
    int height,
    int strength,
  ) {
    strength = strength.clamp(0, 255);

    for (int y = 0; y < height; y++) {
      final int yn = y == 0 ? 0 : -width;
      final int yp = y == height - 1 ? 0 : width;

      for (int x = 0; x < width; x++) {
        final int id = y * width + x;
        final int xn = x == 0 ? 0 : -1;
        final int xp = x == width - 1 ? 0 : 1;

        final int ti = id + yn;
        final int tli = ti + xn;
        final int tri = ti + xp;
        final int li = id + xn;
        final int ri = id + xp;
        final int bi = id + yp;
        final int bli = bi + xn;
        final int bri = bi + xp;

        bool pushed = false;

        for (int k = 0; k < 8; k++) {
          late int di0, di1, di2;
          late int lvi0, lvi1, lvi2;
          int lvi3 = id;
          bool l4 = false;

          switch (k) {
            case 0:
              di0 = tli;
              di1 = ti;
              di2 = tri;
              lvi0 = id;
              lvi1 = bli;
              lvi2 = bi;
              lvi3 = bri;
              l4 = true;
              break;
            case 1:
              di0 = ti;
              di1 = tri;
              di2 = ri;
              lvi0 = id;
              lvi1 = li;
              lvi2 = bi;
              l4 = false;
              break;
            case 2:
              di0 = tri;
              di1 = ri;
              di2 = bri;
              lvi0 = id;
              lvi1 = tli;
              lvi2 = li;
              lvi3 = bli;
              l4 = true;
              break;
            case 3:
              di0 = ri;
              di1 = bri;
              di2 = bi;
              lvi0 = id;
              lvi1 = ti;
              lvi2 = li;
              l4 = false;
              break;
            case 4:
              di0 = bli;
              di1 = bi;
              di2 = bri;
              lvi0 = id;
              lvi1 = tli;
              lvi2 = ti;
              lvi3 = tri;
              l4 = true;
              break;
            case 5:
              di0 = li;
              di1 = bli;
              di2 = bi;
              lvi0 = id;
              lvi1 = ti;
              lvi2 = ri;
              l4 = false;
              break;
            case 6:
              di0 = tli;
              di1 = li;
              di2 = bli;
              lvi0 = id;
              lvi1 = tri;
              lvi2 = ri;
              lvi3 = bri;
              l4 = true;
              break;
            case 7:
              di0 = tli;
              di1 = ti;
              di2 = li;
              lvi0 = id;
              lvi1 = bi;
              lvi2 = ri;
              l4 = false;
              break;
          }

          final int d0 = srcLum[di0];
          final int d1 = srcLum[di1];
          final int d2 = srcLum[di2];
          final int lv0 = srcLum[lvi0];
          final int lv1 = srcLum[lvi1];
          final int lv2 = srcLum[lvi2];

          bool match;
          if (l4) {
            final int lv3 = srcLum[lvi3];
            match = Anime4KUpscaler._compareLum4(
              d0,
              d1,
              d2,
              lv0,
              lv1,
              lv2,
              lv3,
            );
          } else {
            match = Anime4KUpscaler._compareLum3(d0, d1, d2, lv0, lv1, lv2);
          }

          if (match) {
            dstLum[id] = Anime4KUpscaler._weightedAverageGray(
              srcLum[id],
              Anime4KUpscaler._averageGray(d0, d1, d2),
              strength,
            );
            dstColor[id] = Anime4KUpscaler._weightedAverageRGB(
              srcColor[id],
              Anime4KUpscaler._averageRGB(
                srcColor[di0],
                srcColor[di1],
                srcColor[di2],
              ),
              strength,
            );
            pushed = true;
            break;
          }
        }

        if (!pushed) {
          dstLum[id] = srcLum[id];
          dstColor[id] = srcColor[id];
        }
      }
    }
  }
}
