// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// The application identity is brand data (APP-1), and every place it is
// carried must agree with the brand document: the Dart constants, the Gradle
// properties, the manifest scheme, the generated resource strings. A drift
// here is a build that installs under one id and cannot sign in (the BFF
// redirects to the scheme the brand names), so it is checked rather than
// trusted.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ebank/brand_identity.g.dart';
import 'package:ebank/native_handoff.dart' show handoffScheme;

Map<String, dynamic> _brand() {
  final doc = jsonDecode(File('brand/ebank.json').readAsStringSync());
  return doc as Map<String, dynamic>;
}

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('brand identity (APP-1)', () {
    test('the brand document names a valid application identifier', () {
      final brand = _brand();
      expect(
        brand['application_id'],
        matches(RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$')),
      );
      expect((brand['app_name'] as String).trim(), isNotEmpty);
      for (final key in ['primary_color', 'accent_color', 'splash_color']) {
        expect(brand[key], matches(RegExp(r'^#[0-9a-fA-F]{6}$')),
            reason: '$key is a #rrggbb colour');
      }
      expect(
        File(brand['logo_icon'] as String).existsSync(),
        isTrue,
        reason:
            'the logo icon the launcher and splash are rendered from exists',
      );
    });

    test('the Dart identity is the brand document', () {
      final brand = _brand();
      expect(brandApplicationId, brand['application_id']);
      expect(brandAppName, brand['app_name']);
      expect(brandHandoffScheme, brand['application_id']);
    });

    test('the handoff scheme is the application identifier', () {
      // The BFF redirects to `{scheme}:/oauth2redirect` and the manifest
      // registers `${applicationId}`; a drift breaks sign-in on device.
      expect(handoffScheme, brandApplicationId);
    });

    test('Gradle reads the application id from the generated properties', () {
      final props = _read('android/brand.properties');
      final brand = _brand();
      expect(props, contains('applicationId=${brand['application_id']}'));
      final gradle = _read('android/app/build.gradle.kts');
      expect(gradle, contains('applicationId = brandApplicationId'),
          reason: 'the application id is read from the brand, not a literal');
      expect(gradle, isNot(contains('applicationId = "com.bank8')));
    });

    test('the manifest takes the name and the scheme from the brand', () {
      final manifest = _read('android/app/src/main/AndroidManifest.xml');
      expect(manifest, contains('android:label="@string/app_name"'));
      expect(manifest, contains(r'<data android:scheme="${applicationId}"/>'));
      expect(manifest, isNot(contains('android:label="ebank"')));
    });

    test('the generated resource carries the brand name and colours', () {
      final brand = _brand();
      final values = _read('android/app/src/main/res/values/brand.xml');
      expect(values, contains('<string name="app_name">${brand['app_name']}'));
      expect(values, contains('>${brand['primary_color']}<'));
      expect(values, contains('>${brand['splash_color']}<'));
    });

    test('the launcher icon and splash are generated for every density', () {
      for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        expect(
          File('android/app/src/main/res/mipmap-$density/ic_launcher.png')
              .existsSync(),
          isTrue,
          reason: 'legacy launcher icon at $density',
        );
        expect(
          File('android/app/src/main/res/drawable-$density/'
                  'ic_launcher_foreground.png')
              .existsSync(),
          isTrue,
          reason: 'adaptive icon foreground at $density',
        );
      }
      expect(
        File('android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml')
            .existsSync(),
        isTrue,
      );
      expect(
        File('android/app/src/main/res/drawable-nodpi/ic_splash_mark.png')
            .existsSync(),
        isTrue,
      );
    });

    test('the Patrol block names the brand package', () {
      final pubspec = _read('pubspec.yaml');
      final brand = _brand();
      expect(pubspec, contains('package_name: ${brand['application_id']}'));
    });

    test('no tenant hostname is compiled into the Android target', () {
      // Runtime enrollment (D6): one artifact serves every tenant, so the
      // Android resources and the manifest carry no hostname and no tenant
      // brand name from any specific deployment. Comments and the XML
      // namespace are not destinations, so they are stripped before the
      // search.
      final manifest = _read('android/app/src/main/AndroidManifest.xml')
          .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
          .replaceAll(RegExp(r'xmlns:android="[^"]*"'), '');
      expect(manifest, isNot(contains('http://')));
      expect(manifest, isNot(contains('https://')));
      expect(manifest, isNot(contains('.sentin8.')));
      final brand = _brand();
      expect(brand.toString(), isNot(contains('.sentin8.')));
      // The brand document names the generic app's own identity only: a
      // single dotted application id, not a tenant host.
      expect(
        brand['application_id'],
        matches(RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$')),
      );
    });
  });
}
