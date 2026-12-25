// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_unified/components/message.dart';

import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/reader_settings.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'reader_page_types.dart';
import 'reader_page_state.dart';
import 'reader_page_state_helpers.dart';
import 'reader_page_contract.dart';

mixin ReaderPageSession<S extends ReaderStateHost>
    on
        ReaderStateFields<S>,
        ReaderStateHelpers<S>,
        WidgetsBindingObserver,
        ReaderStateContract<S> {
  @override
  Future<void> prepareLocalPageOrder(bool Function() isCancelled) async {
    if (type != ComicType.local) return;
    await readerPageOrderMigration.prepare(
      isCancelled: () => !mounted || isCancelled(),
    );
  }

  @override
  void onLocalChapterRecoveredOnline() {
    if (!mounted || readerReportedMissingLocalFiles) return;
    readerReportedMissingLocalFiles = true;
    showToast(
      context: context,
      message:
          'Local chapter files are unavailable. Reading online instead.'.tl,
    );
  }

  @override
  ReaderSettings get preferences =>
      appdata.settings.readerSettings(cid, type.sourceKey);

  @override
  ReaderSettings readBrightnessSettings() => preferences;

  @override
  void onReaderContentLoading() {
    // A reload can retain the old images while the replacement is fetched.
    readerLayoutAttempt?.task.cancel();
    readerSession.setContentReady(false);
  }

  @override
  void onReaderContentReady() => readerSession.setContentReady(true);
}
