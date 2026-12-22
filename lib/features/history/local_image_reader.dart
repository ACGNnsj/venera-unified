import 'package:venera_unified/foundation/local_comic_image.dart';

LocalImageReader? _reader;

/// Installs the local-library readers used by history image providers.
///
/// Passing null restores the network/cache fallback used before the
/// composition root registers its implementation. Interactive startup
/// registers the managed readers in `app_runtime/init.dart`.
void configureLocalImageReader(LocalImageReader? reader) {
  _reader = reader;
}

/// The registered reader, or null when local library access is unavailable.
LocalImageReader? get configuredLocalImageReader => _reader;
