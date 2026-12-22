import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Windows development loaders resolve DLLs from the native workspace',
    () {
      const loaders = <String, String>{
        'lib/features/local_comics/import_export/pdf_jpg_native.dart':
            'venera_jpg_encode.dll',
        'lib/foundation/image_provider/upscale/anime4k_native.dart':
            'venera_anime4k.dll',
        'lib/foundation/image_translation/inpaint_native.dart':
            'venera_inpaint.dll',
        'lib/foundation/image_translation/ocr_preprocess_native.dart':
            'venera_ocr_preprocess.dll',
        'lib/foundation/image_transpose_native.dart': 'venera_transpose.dll',
        'lib/foundation/js_crypto_native.dart': 'venera_js_crypto.dll',
        'lib/foundation/white_border_native.dart': 'venera_white_border.dll',
        'lib/foundation/zip_stream_native.dart': 'venera_zip_stream.dll',
      };

      for (final MapEntry(key: path, value: dll) in loaders.entries) {
        final source = File(path).readAsStringSync();
        expect(
          source,
          contains("'native/target/release/$dll'"),
          reason: '$path must look in the workspace target directory',
        );
        expect(
          source,
          isNot(matches(RegExp(r"'native/[a-z_]+/target/"))),
          reason: '$path still references a per-crate target directory',
        );
      }
    },
  );
}
