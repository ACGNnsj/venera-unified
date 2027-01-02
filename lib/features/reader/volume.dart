import 'package:venera_unified/features/reader/volume_controller.dart';
import 'package:venera_unified/foundation/volume_channel.dart';

ReaderVolumeConnection connectReaderVolume(void Function(Object?) onEvent) =>
    _ReaderVolumeConnectionAdapter(connectVolumeChannel(onEvent));

class _ReaderVolumeConnectionAdapter implements ReaderVolumeConnection {
  _ReaderVolumeConnectionAdapter(this._inner);

  final VolumeChannelConnection _inner;

  @override
  Future<void> get ready => _inner.ready;

  @override
  Future<void> closeAndWait() => _inner.closeAndWait();
}
