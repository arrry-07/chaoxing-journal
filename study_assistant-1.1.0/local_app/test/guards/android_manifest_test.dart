import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Android manifest declares internet permission for local Chaoxing login',
    () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(manifest, contains('android.permission.INTERNET'));
    },
  );

  test('Android manifest declares scheduled notification boot recovery', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    expect(manifest, contains('android.permission.RECEIVE_BOOT_COMPLETED'));
    expect(manifest, contains('ScheduledNotificationBootReceiver'));
  });

  test(
    'Android manifest declares exact alarm permission for timely reminders',
    () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(manifest, contains('android.permission.SCHEDULE_EXACT_ALARM'));
    },
  );

  test('local notifications prefer exact alarm scheduling', () {
    final service = File('lib/src/services/local_notification_service.dart');
    final library = service.readAsStringSync();
    final parts = RegExp(r"^part '([^']+)';", multiLine: true)
        .allMatches(library)
        .map((m) => File.fromUri(service.uri.resolve(m[1]!)).readAsStringSync())
        .toList();
    expect([
      library,
      ...parts,
    ], everyElement(isNot(contains('requestExactAlarmsPermission'))));
    final settings = File(
      'lib/src/services/permission_settings_service.dart',
    ).readAsStringSync();
    expect(settings, contains('openExactAlarmSettings'));
    expect(
      parts.join('\n'),
      contains('AndroidScheduleMode.exactAllowWhileIdle'),
    );
  });

  test('Android host exposes reminder permission settings actions', () {
    final mainActivity = File(
      'android/app/src/main/kotlin/com/example/studyassistant/MainActivity.kt',
    ).readAsStringSync();

    final platformChannels = File(
      'android/app/src/main/kotlin/com/example/studyassistant/PlatformChannels.kt',
    ).readAsStringSync();

    expect(mainActivity, contains('PlatformChannels.PERMISSIONS'));
    expect(platformChannels, contains('study_assistant/permissions'));
    expect(mainActivity, contains('openNotificationSettings'));
    expect(mainActivity, contains('openExactAlarmSettings'));
    expect(mainActivity, contains('openLockScreenNotificationSettings'));
    expect(mainActivity, contains('openBatterySettings'));
    expect(mainActivity, contains('getAndroidSdkInt'));
    expect(mainActivity, contains('Build.VERSION.SDK_INT'));
    expect(mainActivity, contains('isNotificationListenerEnabled'));
    expect(mainActivity, contains('openNotificationListenerSettings'));
  });

  test('Android manifest wires native background and listener components', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    expect(manifest, contains('AssignmentDeadlineReceiver'));
    expect(manifest, contains('NewAssignmentWindowReceiver'));
    expect(manifest, contains('ReminderClickReceiver'));
    expect(manifest, contains('ReminderClickActivity'));
    expect(manifest, contains('ReminderSystemReceiver'));
    expect(manifest, contains('flutter_deeplinking_enabled'));
    expect(manifest, contains('ChaoxingNotificationListener'));
    expect(
      manifest,
      contains('android.permission.BIND_NOTIFICATION_LISTENER_SERVICE'),
    );
    expect(
      manifest,
      contains('android.service.notification.NotificationListenerService'),
    );
    expect(manifest, contains('android.intent.action.TIMEZONE_CHANGED'));
    expect(
      manifest,
      contains(
        'android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED',
      ),
    );
    final reminderSystemReceiver = RegExp(
      r'<receiver\s+android:name="\.ReminderSystemReceiver"[\s\S]*?</receiver>',
    ).firstMatch(manifest)?.group(0);
    expect(reminderSystemReceiver, isNotNull);
    expect(reminderSystemReceiver, contains('android:exported="false"'));
    expect(
      reminderSystemReceiver,
      contains('android.intent.action.USER_UNLOCKED'),
    );
  });

  test('Android host can open downloaded apk updates', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final mainActivity = File(
      'android/app/src/main/kotlin/com/example/studyassistant/MainActivity.kt',
    ).readAsStringSync();

    expect(manifest, contains('android.permission.REQUEST_INSTALL_PACKAGES'));
    expect(manifest, contains('androidx.core.content.FileProvider'));
    expect(manifest, contains('@xml/update_file_paths'));
    expect(mainActivity, contains('Intent.ACTION_INSTALL_PACKAGE'));
    expect(mainActivity, contains('application/vnd.android.package-archive'));
    expect(mainActivity, contains('FileProvider.getUriForFile'));
    expect(mainActivity, contains('installApk'));
  });

  test(
    'widget palettes use Paper & Ink Terracotta light/dark and locked tokens without hardcoded hexes',
    () {
      const expectedLight = {
        'surface': '#FAF7F2',
        'border': '#D4CABD',
        'divider': '#E4DDD2',
        'ink': '#221F1C',
        'muted': '#45403B',
        'urgent': '#B83227',
        'accent': '#C53F2B',
      };
      const expectedDark = {
        'surface': '#1F1E1B',
        'border': '#3A3731',
        'divider': '#2F2D28',
        'ink': '#F2EEE7',
        'muted': '#C7C1B8',
        'urgent': '#EC776A',
        'accent': '#E56B55',
      };
      final expectedValuesAll = <String, String>{
        ...expectedLight,
        for (final entry in expectedLight.entries)
          'light_${entry.key}': entry.value,
        for (final entry in expectedDark.entries)
          'dark_${entry.key}': entry.value,
      };
      const res = 'android/app/src/main/res';
      final color = RegExp(
        r'<color name="widget_(\w+)">(#[0-9a-fA-F]{6})</color>',
      );

      for (final (directory, palette) in [
        ('values', expectedValuesAll),
        ('values-night', expectedDark),
      ]) {
        final file = File('$res/$directory/colors.xml');
        expect(file.existsSync(), isTrue, reason: file.path);
        expect({
          for (final match in color.allMatches(file.readAsStringSync()))
            match[1]!: match[2]!,
        }, palette);
      }

      for (final path in [
        'layout/assignment_widget.xml',
        'layout/assignment_widget_medium.xml',
        'layout/assignment_widget_large.xml',
        'layout/assignment_widget_preview.xml',
        'drawable/assignment_widget_background.xml',
        'drawable/assignment_widget_background_light.xml',
        'drawable/assignment_widget_background_dark.xml',
        'drawable/ic_widget_refresh.xml',
        'drawable/ic_widget_refresh_light.xml',
        'drawable/ic_widget_refresh_dark.xml',
      ]) {
        final file = File('$res/$path');
        expect(file.existsSync(), isTrue, reason: path);
        final markup = file.readAsStringSync();
        for (final hardcoded in [
          ...expectedLight.values,
          ...expectedDark.values,
        ]) {
          expect(markup, isNot(contains(hardcoded)), reason: path);
        }
      }
    },
  );

  test(
    'desktop widget declares Android 12+ preview/description, unified dimens, 48dp targets, and >=12sp text',
    () {
      const res = 'android/app/src/main/res';
      final info = File(
        '$res/xml/assignment_widget_info.xml',
      ).readAsStringSync();
      expect(
        info,
        contains('android:previewLayout="@layout/assignment_widget_preview"'),
      );
      expect(
        info,
        contains('android:description="@string/assignment_widget_description"'),
      );

      final dimens = File('$res/values/dimens.xml').readAsStringSync();
      expect(
        dimens,
        contains('<dimen name="widget_row_min_height">48dp</dimen>'),
      );
      expect(
        dimens,
        contains('<dimen name="widget_refresh_touch_size">48dp</dimen>'),
      );
      expect(
        dimens,
        contains('<dimen name="widget_padding_horizontal">14dp</dimen>'),
      );
      expect(
        dimens,
        contains('<dimen name="widget_corner_radius">18dp</dimen>'),
      );

      final strings = File('$res/values/strings.xml').readAsStringSync();
      expect(strings, contains('name="assignment_widget_description"'));
      expect(strings, contains('name="assignment_widget_refresh"'));

      for (final layout in [
        'layout/assignment_widget.xml',
        'layout/assignment_widget_medium.xml',
        'layout/assignment_widget_large.xml',
        'layout/assignment_widget_preview.xml',
      ]) {
        final xml = File('$res/$layout').readAsStringSync();
        expect(
          xml,
          contains('@dimen/widget_padding_horizontal'),
          reason: layout,
        );
        expect(xml, contains('@dimen/widget_padding_top'), reason: layout);
        expect(xml, contains('@dimen/widget_padding_bottom'), reason: layout);
        expect(xml, contains('@dimen/widget_row_min_height'), reason: layout);
        expect(
          xml,
          contains('@dimen/widget_refresh_touch_size'),
          reason: layout,
        );
        expect(xml, isNot(contains('android:textSize="11sp"')), reason: layout);
        expect(xml, isNot(contains('android:textSize="10sp"')), reason: layout);
      }
    },
  );

  test(
    'Android FileProvider exposes update apk cache and attachment paths',
    () {
      final paths = File(
        'android/app/src/main/res/xml/update_file_paths.xml',
      ).readAsStringSync();

      expect(paths, contains('cache-path'));
      expect(paths, contains('updates/'));
      expect(paths, contains('camera_captures/'));
      expect(paths, contains('manual_attachments/'));
    },
  );

  test(
    'Android manifest does not request camera or broad media storage permissions',
    () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(manifest, isNot(contains('android.permission.CAMERA')));
      expect(manifest, isNot(contains('android.permission.READ_MEDIA_IMAGES')));
      expect(
        manifest,
        isNot(contains('android.permission.READ_EXTERNAL_STORAGE')),
      );
    },
  );

  test('unsupported 32-bit JNI libraries cannot be packaged', () {
    final gradle = File('android/app/build.gradle').readAsStringSync();

    expect(gradle, contains('lib/armeabi-v7a/**'));
    expect(gradle, isNot(contains('lib/armeabi-v7a/libdartjni.so')));
  });

  test(
    'DEMO_MODE=true builds isolate Android applicationIdSuffix to .journal.demo and fail closed on invalid dart-defines',
    () {
      final gradle = File('android/app/build.gradle').readAsStringSync();

      expect(gradle, contains('project.hasProperty("dart-defines")'));
      expect(gradle, contains('decoded == "DEMO_MODE=true"'));
      expect(
        gradle,
        contains(
          'def resolvedAppIdSuffix = isDemoModeBuild ? ".journal.demo" : ".journal"',
        ),
      );
      expect(
        'applicationIdSuffix resolvedAppIdSuffix'.allMatches(gradle).length,
        2,
      );
      expect(gradle, contains('throw new GradleException('));
    },
  );

  test('Android update inspection requires a supported Flutter engine', () {
    final mainActivity = File(
      'android/app/src/main/kotlin/com/example/studyassistant/MainActivity.kt',
    ).readAsStringSync();

    expect(mainActivity, contains('UpdateApkPolicy.hasSupportedFlutterEngine'));
  });

  test(
    'Android backup disables plaintext cloud backup and excludes shared prefs',
    () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, isNot(contains('android:allowBackup="true"')));

      void expectAllDomainsExcluded(String block, String label) {
        expect(block, isNot(contains('<include')), reason: label);
        for (final rule in [
          '<exclude domain="sharedpref" path="FlutterSharedPreferences.xml"',
          '<exclude domain="sharedpref" path="."',
          '<exclude domain="database" path="."',
          '<exclude domain="file" path="."',
          '<exclude domain="external" path="."',
          '<exclude domain="root" path="."',
        ]) {
          expect(block, contains(rule), reason: '$label missing $rule');
        }
      }

      final legacyRules = File(
        'android/app/src/main/res/xml/backup_rules.xml',
      ).readAsStringSync();
      expectAllDomainsExcluded(legacyRules, 'backup_rules.xml');

      final extractionRules = File(
        'android/app/src/main/res/xml/data_extraction_rules.xml',
      ).readAsStringSync();
      final cloudBlock = RegExp(
        r'<cloud-backup\b[^>]*>([\s\S]*?)</cloud-backup>',
      ).firstMatch(extractionRules)?.group(1);
      final transferBlock = RegExp(
        r'<device-transfer\b[^>]*>([\s\S]*?)</device-transfer>',
      ).firstMatch(extractionRules)?.group(1);
      expect(cloudBlock, isNotNull);
      expect(transferBlock, isNotNull);
      expectAllDomainsExcluded(cloudBlock!, 'data_extraction_rules.xml cloud');
      expectAllDomainsExcluded(
        transferBlock!,
        'data_extraction_rules.xml device-transfer',
      );
    },
  );

  test('BackupBridge opens overwrite output streams with truncate mode wt', () {
    final bridge = File(
      'android/app/src/main/kotlin/com/example/studyassistant/BackupBridge.kt',
    ).readAsStringSync();
    expect(bridge, contains('openOutputStream(uri, "wt")'));
    expect(bridge, isNot(contains('openOutputStream(uri, "w")')));
  });

  test(
    'VerificationBrowser delegates host validation and main-frame http upgrade to BrowserPolicy',
    () {
      final browser = File(
        'android/app/src/main/kotlin/com/example/studyassistant/VerificationBrowser.kt',
      ).readAsStringSync();
      expect(browser, contains('BrowserPolicy.isTrustedChaoxingUrl'));
      expect(browser, contains('BrowserPolicy.upgradeChaoxingNavigationUrl'));
      expect(browser, contains('request.isForMainFrame'));
      expect(
        browser,
        isNot(contains('filter { trusted(it) }.forEach { origins.add(it) }')),
      );
      expect(browser, isNot(contains('Uri.parse')));
    },
  );

  test(
    'bundled journal_chime audio resource is present and kept by keep.xml',
    () {
      final chime = File('android/app/src/main/res/raw/journal_chime.wav');
      expect(chime.existsSync(), isTrue);
      expect(chime.lengthSync(), greaterThan(1000));
      expect(chime.lengthSync(), lessThanOrEqualTo(100 * 1024));

      final keepXml = File(
        'android/app/src/main/res/raw/keep.xml',
      ).readAsStringSync();
      expect(keepXml, contains('@raw/journal_chime'));

      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, contains('android:enableOnBackInvokedCallback="true"'));
    },
  );
}
