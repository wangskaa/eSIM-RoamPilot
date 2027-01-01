import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/services/update_feed.dart';

/// The feed this project publishes has to be readable by upstream's selection
/// rules, otherwise an installed app never learns that a newer release exists.
void main() {
  final feed = jsonDecode(File('update_feed.json').readAsStringSync());
  final android = Map<String, dynamic>.from(feed['android'] as Map);
  final multiEntries = (android['multi'] as List).cast<Map<String, dynamic>>();
  final newest = multiEntries.reduce(
    (a, b) => (a['build'] as int) >= (b['build'] as int) ? a : b,
  );
  final newestBuild = newest['build'] as int;
  final newestVersion = newest['version'] as String;

  const ourSignatures = [
    'C47350C7BA682B34A3E584A0D58463EA42B1AD73',
    'D1C0F48B370E74D4EA4770ED4C3CD70A3198D31F',
    '65D0571854AFEC519A90F92D7C5D8CF8148DA373',
  ];

  test('the published feed carries the multi channel', () {
    expect(android.containsKey('multi'), isTrue);
    expect(multiEntries, isNotEmpty);
  });

  test('offers the newest release to an install that is behind', () {
    final selected = UpdateFeed.selectAndroid(
      android,
      variant: 'multi',
      signatures: ourSignatures,
      currentBuild: newestBuild - 1,
    );

    expect(selected, isNotNull);
    expect(selected!['version'], newestVersion);
    expect(selected['build'], newestBuild);
    expect(
      selected['download_url'],
      contains('releases/download/v$newestVersion'),
    );
  });

  test('offers nothing to an install that is already current', () {
    final selected = UpdateFeed.selectAndroid(
      android,
      variant: 'multi',
      signatures: ourSignatures,
      currentBuild: newestBuild,
    );

    expect(selected, isNull);
  });

  test('offers nothing to a build signed by somebody else', () {
    final selected = UpdateFeed.selectAndroid(
      android,
      variant: 'multi',
      signatures: const ['00112233445566778899AABBCCDDEEFF00112233'],
      currentBuild: newestBuild - 1,
    );

    expect(selected, isNull);
  });

  test('does not offer a multi release to another channel', () {
    final selected = UpdateFeed.selectAndroid(
      android,
      variant: 'community',
      signatures: ourSignatures,
      currentBuild: newestBuild - 1,
    );

    expect(selected, isNull);
  });

  test('newest multi entry includes valid sha256 and English-first bilingual changelog', () {
    expect(newest['sha256'], matches(RegExp(r'^[0-9a-f]{64}$')));
    final changelog = (newest['changelog'] as String?) ?? '';
    expect(changelog, contains('### English'));
    expect(changelog, contains('### 简体中文'));
    expect(
      changelog.indexOf('### English'),
      lessThan(changelog.indexOf('### 简体中文')),
      reason: 'Release changelog must place ### English before ### 简体中文',
    );
    expect(
      RegExp(r'^##\s+', multiLine: true).hasMatch(changelog),
      isFalse,
      reason: 'Single release changelog must not include inner ## headings',
    );
  });
}
