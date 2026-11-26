import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml')
      .readAsStringSync();

  test('declares the app as an Android Auto media app (S3)', () {
    expect(
      manifest,
      contains('android:name="com.google.android.gms.car.application"'),
    );
    expect(manifest, contains('android:resource="@xml/automotive_app_desc"'));
    final descriptor = File(
      'android/app/src/main/res/xml/automotive_app_desc.xml',
    ).readAsStringSync();
    expect(descriptor, contains('<automotiveApp>'));
    expect(descriptor, contains('<uses name="media"/>'));
  });

  test('audio_service is an exported MediaBrowserService', () {
    final service = RegExp(
      r'<service android:name="com\.ryanheise\.audioservice\.AudioService"[\s\S]*?</service>',
    ).firstMatch(manifest)!.group(0)!;
    expect(service, contains('android:exported="true"'));
    expect(
      service,
      contains(
        '<action android:name="android.media.browse.MediaBrowserService" />',
      ),
    );
  });
}
