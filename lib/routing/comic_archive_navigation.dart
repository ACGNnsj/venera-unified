import 'package:flutter/widgets.dart';
import 'package:venera_unified/foundation/comic_archive_contract.dart';
import 'package:venera_unified/features/sync/sync.dart';
import 'package:venera_unified/foundation/context.dart';

/// WebDAV archive entry points for local comics. Lives in routing so the
/// local_comics feature never imports sync for these operations; the
/// implementations stay in the sync feature.

bool isComicArchiveConfigured() => BackupConfig.fromSettings().isValid;

void openComicArchivePage(BuildContext context) {
  context.to(() => const ComicArchivePage());
}

Future<bool> archiveLocalComics(
  BuildContext context,
  List<ArchiveComicMixin> comics, {
  required String title,
  required String invalidConfigMessage,
}) async {
  if (!isComicArchiveConfigured()) {
    context.showMessage(message: invalidConfigMessage);
    return false;
  }
  final result = await showComicArchiveTransferDialog(
    context,
    title: title,
    batch: ComicBackupManager.instance.createBackupBatch(comics),
  );
  return result.success > 0;
}
