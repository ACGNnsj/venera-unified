import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart' show Size;
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/network/app_dio.dart';

/// 探测图片的真实像素尺寸（**只读文件头，不解码整图**）。移植自 lll。
///
/// 连续滚动模式下，未加载页的占位高度决定早期布局；占位高 300 与真实
/// 高宽比脱节会让首帧布局跳变。宽高写在文件头里，读前 64KB 即可拿到。
/// 探测失败一律返回 null，调用方回退占位高（不崩、不阻塞、不重试）。
///
/// 支持：WebP(VP8X/VP8L/VP8) / JPEG(SOFn) / PNG(IHDR) / GIF / BMP / AVIF·HEIF(ispe)。
class ImageSizeProbe {
  const ImageSizeProbe._();

  /// 读取的头部字节数。64KB 覆盖所有格式的头信息（PNG IHDR 在 24 字节处、
  /// WebP VP8X 在 30 字节处、JPEG SOFn 一般在几 KB 内、AVIF ispe 通常在几十 KB 内）。
  static const int kHeaderBytes = 64 * 1024;

  /// 探测单个图片的像素尺寸。失败返回 null。
  ///
  /// 本地文件传 `file://<绝对路径>`；网络图片传 http(s) URL。
  /// [headers] 是书源自定义请求头（Referer 等）；有些图床必须带 Referer，
  /// 否则探测被拒 → null → 回退占位高（不影响阅读）。
  static Future<Size?> probe(String url, {Map<String, String>? headers}) async {
    try {
      if (url.startsWith('file://')) {
        return await _probeLocalFile(url.substring(7));
      }
      if (url.startsWith('http://') || url.startsWith('https://')) {
        return await _probeRemote(url, headers);
      }
      return null;
    } catch (e) {
      Log.error('ImageSizeProbe', 'probe failed for $url: $e');
      return null;
    }
  }

  static Future<Size?> _probeLocalFile(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    final handle = await file.open();
    try {
      final length = await handle.length();
      final size = length < kHeaderBytes ? length : kHeaderBytes;
      final bytes = await handle.read(size);
      return parseImageSize(bytes);
    } finally {
      await handle.close();
    }
  }

  static Future<Size?> _probeRemote(
    String url,
    Map<String, String>? extraHeaders,
  ) async {
    final headers = <String, dynamic>{
      ...(extraHeaders ?? const <String, String>{}),
      'user-agent': webUA,
      // range 放最后：不能被书源自定义头覆盖。
      'range': 'bytes=0-${kHeaderBytes - 1}',
    };
    final dio = AppDio.forImages(
      BaseOptions(
        headers: headers,
        method: 'GET',
        responseType: ResponseType.stream,
      ),
    );
    final res = await dio.request<ResponseBody>(url);
    final stream = res.data?.stream;
    if (stream == null) return null;
    final buffer = <int>[];
    await for (final chunk in stream) {
      buffer.addAll(chunk);
      if (buffer.length >= kHeaderBytes) break; // break 会取消订阅
    }
    return parseImageSize(Uint8List.fromList(buffer));
  }

  /// 从图片头部字节解析像素尺寸。格式不认识 / 数据损坏返回 null。
  @visibleForTesting
  static Size? parseImageSize(Uint8List b) {
    // 各格式的最小头长度不同（GIF 10 字节就够），这里只挡住明显太短的。
    if (b.length < 10) return null;
    // WebP: 'RIFF' .... 'WEBP'
    if (b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return _parseWebP(b);
    }
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47 &&
        b[4] == 0x0D &&
        b[5] == 0x0A &&
        b[6] == 0x1A &&
        b[7] == 0x0A) {
      return _parsePng(b);
    }
    // JPEG: FF D8
    if (b[0] == 0xFF && b[1] == 0xD8) {
      return _parseJpeg(b);
    }
    // GIF: 'GIF87a' / 'GIF89a'
    if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
      return _parseGif(b);
    }
    // BMP: 'BM'
    if (b[0] == 0x42 && b[1] == 0x4D) {
      return _parseBmp(b);
    }
    // ISO-BMFF (AVIF / HEIF): 找 'ispe' box
    if (b.length >= 12 &&
        b[4] == 0x66 &&
        b[5] == 0x74 &&
        b[6] == 0x79 &&
        b[7] == 0x70) {
      return _parseIsoBmff(b);
    }
    return null;
  }

  static int _u24le(Uint8List b, int i) =>
      b[i] | (b[i + 1] << 8) | (b[i + 2] << 16);

  static int _u32be(Uint8List b, int i) =>
      b[i] | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];

  static int _u16le(Uint8List b, int i) => b[i] | (b[i + 1] << 8);

  static int _u16be(Uint8List b, int i) => (b[i] << 8) | b[i + 1];

  static int _u32le(Uint8List b, int i) =>
      b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24);

  /// WebP: RIFF 容器，三个 chunk 头
  static Size? _parseWebP(Uint8List b) {
    if (b.length < 16) return null;
    final chunk = String.fromCharCodes(b.sublist(12, 16));
    if (chunk == 'VP8X') {
      if (b.length < 30) return null;
      final w = 1 + _u24le(b, 24);
      final h = 1 + _u24le(b, 27);
      return w > 0 && h > 0 ? Size(w.toDouble(), h.toDouble()) : null;
    }
    if (chunk == 'VP8L') {
      if (b.length < 25) return null;
      final bits = _u32le(b, 21);
      final w = 1 + (bits & 0x3FFF);
      final h = 1 + ((bits >> 14) & 0x3FFF);
      return w > 0 && h > 0 ? Size(w.toDouble(), h.toDouble()) : null;
    }
    if (chunk == 'VP8 ') {
      if (b.length < 30) return null;
      if (b[23] != 0x9D || b[24] != 0x01 || b[25] != 0x2A) return null;
      final w = _u16le(b, 26) & 0x3FFF;
      final h = _u16le(b, 28) & 0x3FFF;
      return w > 0 && h > 0 ? Size(w.toDouble(), h.toDouble()) : null;
    }
    return null;
  }

  /// PNG: 8 字节签名 + IHDR(长度4 + 类型4 + 宽4 + 高4)
  static Size? _parsePng(Uint8List b) {
    if (b.length < 24) return null;
    if (b[12] != 0x49 || b[13] != 0x48 || b[14] != 0x44 || b[15] != 0x52) {
      return null; // 不是 IHDR
    }
    final w = _u32be(b, 16);
    final h = _u32be(b, 20);
    return w > 0 && h > 0 ? Size(w.toDouble(), h.toDouble()) : null;
  }

  /// JPEG: 逐段扫描，找 SOFn（排除 DHT/DAC/RST）
  static Size? _parseJpeg(Uint8List b) {
    var i = 2;
    while (i + 3 < b.length) {
      if (b[i] != 0xFF) {
        i++;
        continue;
      }
      final marker = b[i + 1];
      if (marker == 0xFF) {
        i++;
        continue;
      }
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD9)) {
        i += 2;
        continue;
      }
      if (i + 3 >= b.length) break;
      final len = _u16be(b, i + 2);
      if (len < 2) return null;
      final isSof =
          marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 && // DHT
          marker != 0xC8 && // JPG 扩展
          marker != 0xCC; // DAC
      if (isSof) {
        if (i + 9 > b.length) return null;
        final h = _u16be(b, i + 5);
        final w = _u16be(b, i + 7);
        return w > 0 && h > 0 ? Size(w.toDouble(), h.toDouble()) : null;
      }
      i += 2 + len;
    }
    return null;
  }

  /// GIF: 逻辑屏宽高
  static Size? _parseGif(Uint8List b) {
    if (b.length < 10) return null;
    final w = _u16le(b, 6);
    final h = _u16le(b, 8);
    return w > 0 && h > 0 ? Size(w.toDouble(), h.toDouble()) : null;
  }

  /// BMP: 'BM' + 文件头(14) + DIB header
  static Size? _parseBmp(Uint8List b) {
    if (b.length < 26) return null;
    final dibSize = _u32le(b, 14);
    int w, h;
    if (dibSize == 12) {
      w = _u16le(b, 18);
      h = _u16le(b, 20);
    } else {
      if (b.length < 26) return null;
      w = _u32le(b, 18);
      h = _u32le(b, 22);
      if (h < 0) h = -h; // 负数表示顶向
    }
    return w > 0 && h > 0 ? Size(w.toDouble(), h.toDouble()) : null;
  }

  /// ISO-BMFF (AVIF/HEIF): 在头部里找 'ispe' box（宽高各 4 字节 BE）
  static Size? _parseIsoBmff(Uint8List b) {
    for (var i = 0; i + 12 < b.length; i++) {
      if (b[i] != 0x69 ||
          b[i + 1] != 0x73 ||
          b[i + 2] != 0x70 ||
          b[i + 3] != 0x65) {
        continue; // 'ispe'
      }
      if (i + 16 > b.length) return null;
      final w = _u32be(b, i + 8);
      final h = _u32be(b, i + 12);
      return w > 0 && h > 0 ? Size(w.toDouble(), h.toDouble()) : null;
    }
    return null;
  }
}
