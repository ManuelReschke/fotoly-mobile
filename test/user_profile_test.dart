import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fotoly_mobile/models/user_profile.dart';

void main() {
  test('reads the registration date and supports older profiles', () {
    const json = <String, dynamic>{'id': 42};
    final profile = UserProfile.fromJson({
      ...json,
      'created_at': '2026-03-16T08:30:00Z',
    });
    expect(profile.createdAt, DateTime.utc(2026, 3, 16, 8, 30));
    expect(profile.toJson()['created_at'], '2026-03-16T08:30:00.000Z');
    expect(
      UserProfile.fromCacheJson(profile.toCacheJson()).createdAt,
      profile.createdAt,
    );
    expect(UserProfile.fromCacheJson(json).createdAt, isNull);
    expect(UserProfile.fromJson(json).createdAt, isNull);
    expect(
      UserProfile.fromJson({...json, 'created_at': 'not-a-date'}).createdAt,
      isNull,
    );
  });

  test('parses storage usage from profile fixture', () {
    final json =
        jsonDecode(
              File('test/fixtures/profile_success.json').readAsStringSync(),
            )
            as Map<String, dynamic>;

    final profile = UserProfile.fromJson(json);

    expect(profile.createdAt, DateTime.utc(2026, 3, 16, 8, 30));
    expect(profile.storageUsedBytes, 734003200);
    expect(profile.storageQuotaBytes, 3149926400);
    expect(profile.storageRemainingBytes, 2415919104);
    expect(profile.imageCount, 128);
    expect(profile.hasStorageUsage, isTrue);
    expect(profile.storageUsageRatio, closeTo(734003200 / 3149926400, 1e-9));
  });

  test('formatBytes scales units', () {
    expect(formatBytes(0), '0 B');
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1024), '1.0 KB');
    expect(formatBytes(734003200), '700 MB'); // ≥100 → no fraction
    expect(formatBytes(3149926400), '2.9 GB');
  });

  test('ratio clamps and handles missing data', () {
    const empty = UserProfile(
      id: 1,
      username: 'x',
      email: '',
      status: 'active',
      plan: 'free',
    );
    expect(empty.hasStorageUsage, isFalse);
    expect(empty.storageUsageRatio, isNull);

    const full = UserProfile(
      id: 1,
      username: 'x',
      email: '',
      status: 'active',
      plan: 'free',
      storageUsedBytes: 500,
      storageQuotaBytes: 100,
    );
    expect(full.storageUsageRatio, 1.0);
  });

  test('isFreePlan matches only the free account', () {
    UserProfile profile(String plan) => UserProfile(
      id: 1,
      username: 'x',
      email: '',
      status: 'active',
      plan: plan,
    );

    expect(profile('free').isFreePlan, isTrue);
    expect(profile('Free').isFreePlan, isTrue);
    expect(profile(' sparfuchs ').isFreePlan, isTrue);
    expect(profile('premium').isFreePlan, isFalse);
    expect(profile('premium_max').isFreePlan, isFalse);
    expect(profile('').isFreePlan, isFalse);
  });

  test('cache json round-trips storage and plan fields', () {
    final json =
        jsonDecode(
              File('test/fixtures/profile_success.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    final profile = UserProfile.fromJson(json);
    final restored = UserProfile.fromCacheJson(profile.toCacheJson());

    expect(restored.id, profile.id);
    expect(restored.username, profile.username);
    expect(restored.email, profile.email);
    expect(restored.plan, profile.plan);
    expect(restored.createdAt, profile.createdAt);
    expect(restored.maxUploadBytes, profile.maxUploadBytes);
    expect(restored.storageUsedBytes, profile.storageUsedBytes);
    expect(restored.storageQuotaBytes, profile.storageQuotaBytes);
    expect(restored.storageRemainingBytes, profile.storageRemainingBytes);
    expect(restored.imageCount, profile.imageCount);
    expect(restored.isFreePlan, isFalse);
  });
}
