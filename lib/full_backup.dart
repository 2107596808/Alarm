import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'answer.dart' show aiEndpoint;
import 'backup_protection.dart';
import 'chaoxing_review.dart';
import 'gdut_task_preferences.dart' show gdutTaskSettingsKey;
import 'material_backup.dart';
import 'materials.dart';
import 'platform_backup.dart';
import 'school_session.dart';
import 'study.dart';
import 'study_profiles.dart';

const fullBackupLimit = 32 * 1024 * 1024;
const fullBackupTooLarge = FormatException('全量备份超过 32 MB，无法在本机处理。');
const _format = 'StudyAlarm.full';
const _invalid = FormatException('全量备份格式无效或版本不受支持。');
const _localSettings = [
  'reminders',
  'ai-policy',
  'ai-usage',
  gdutTaskSettingsKey,
];

class FullBackup {
  const FullBackup({
    required this.snapshot,
    required this.platforms,
    required this.materials,
    required this.reviews,
    required this.ai,
    required this.autoCheckUpdates,
    this.localSettings = const {},
    this.otherProfiles = const {},
  });

  final StudyData snapshot;
  final PlatformBackup platforms;
  final Map<String, List<CourseMaterial>> materials;
  final List<PublishedReview> reviews;
  final AiSettings? ai;
  final bool autoCheckUpdates;
  final Map<String, Object?> localSettings;
  final Map<String, FullBackup> otherProfiles;

  int get accountCount =>
      platforms.accounts.length +
      otherProfiles.values.fold(
        0,
        (count, entry) => count + entry.platforms.accounts.length,
      );

  static Future<FullBackup> capture(
    StudyStore store,
    StudyData snapshot, {
    SchoolSession? session,
    bool includeSessions = false,
    StudyProfiles? profiles,
  }) async {
    if (includeSessions) await session?.checkpoint();
    final accounts = <Site, SiteCredentials>{
      for (final site in Site.values) site: ?await store.credentials(site),
    };
    final materials = <String, List<CourseMaterial>>{};
    final directory = Directory('${store.directory.path}/materials');
    if (await directory.exists()) {
      await for (final course in directory.list(followLinks: false)) {
        if (course is! Directory) continue;
        final id = validCourseId(
          course.uri.pathSegments.where((part) => part.isNotEmpty).last,
        );
        if (id == null) continue;
        final rows = await store.materials.load(
          id,
          onSkipped: () =>
              throw const FormatException('有课程资料损坏，无法完整备份。请先检查资料库。'),
        );
        if (rows.isNotEmpty) materials[id] = rows;
      }
    }
    final otherProfiles = <String, FullBackup>{};
    if (profiles != null) {
      for (final profile in await profiles.list()) {
        if (profile.id == profiles.active) continue;
        final other = profiles.store(profile.id);
        otherProfiles[profile.label] = await capture(
          other,
          await other.open(),
          includeSessions: includeSessions,
        );
      }
    }
    return FullBackup(
      snapshot: snapshot,
      platforms: PlatformBackup(
        accounts,
        includeSessions
            ? portableSessions(await store.sessionCookies())
                  .where((cookie) => accounts.containsKey(cookie.site))
                  .toList()
            : [],
      ),
      materials: materials,
      reviews: (await PublishedReviewLibrary(
        store.directory,
      ).load()).values.toList(),
      ai: await store.aiSettings(),
      autoCheckUpdates: await store.autoCheckUpdates(),
      localSettings: {
        for (final name in _localSettings)
          name: await store.readLocalSettings(name),
      },
      otherProfiles: otherProfiles,
    );
  }

  Map<String, Object?> _encode() => {
    'format': _format,
    'version': 1,
    'snapshot': snapshot.toJson(),
    'chapterLinks': {
      for (final work in snapshot.work.values)
        if (work.site == Site.chaoxing && work.url != null)
          work.id: work.url.toString(),
    },
    'platforms': jsonDecode(utf8.decode(platforms.encode())),
    'materials': {
      for (final entry in materials.entries)
        entry.key: entry.value.map((item) => item.toJson()).toList(),
    },
    'reviews': reviews.map((review) => review.toJson()).toList(),
    'ai': ai == null ? null : StudyStore.encodeStoredAiSettings(ai!),
    'autoCheckUpdates': autoCheckUpdates,
    'localSettings': localSettings,
    if (otherProfiles.isNotEmpty)
      'otherProfiles': otherProfiles.map(
        (key, value) => MapEntry(key, value._encode()),
      ),
  };

  Future<Uint8List> encrypt(String password) async {
    if (password.trim().length < 12) {
      throw const FormatException('全量备份口令至少需要 12 个字符。');
    }
    final plain = Uint8List.fromList(utf8.encode(jsonEncode(_encode())));
    if (plain.length > (fullBackupLimit - 1024) * 3 ~/ 4) {
      throw fullBackupTooLarge;
    }
    final encrypted = await protectBackup(plain, password);
    if (encrypted.length > fullBackupLimit) throw fullBackupTooLarge;
    return encrypted;
  }

  static Future<FullBackup> decrypt(Uint8List bytes, String password) async {
    if (bytes.length > fullBackupLimit) throw fullBackupTooLarge;
    final plain = await unlockBackup(bytes, password);
    try {
      return _decode(jsonDecode(utf8.decode(plain)));
    } on TypeError {
      throw _invalid;
    } on ArgumentError {
      throw _invalid;
    } on FormatException {
      throw _invalid;
    }
  }

  static FullBackup _decode(Object? value, {bool nested = false}) {
    if (value case {
      'format': _format,
      'version': 1,
      'snapshot': final Map<String, dynamic> snapshot,
      'chapterLinks': final Map<String, dynamic> links,
      'platforms': final Map<String, dynamic> platforms,
      'materials': final Map<String, dynamic> materials,
      'reviews': final List reviews,
      'ai': final Object? ai,
      'autoCheckUpdates': final bool autoCheckUpdates,
    }) {
      final chapterLinks = links.map((id, link) {
        final url = Uri.parse(link as String);
        if (!Site.chaoxing.permits(url) ||
            url.path != '/mycourse/studentstudy') {
          throw _invalid;
        }
        return MapEntry(id, url);
      });
      final data = StudyData.fromJson(snapshot, chapterLinks: chapterLinks);
      for (final work in [...data.work.values, ...data.catalog.values]) {
        if (work.url case final url? when !work.site.permits(url)) {
          throw _invalid;
        }
      }
      final settings = ai == null
          ? null
          : StudyStore.decodeStoredAiSettings(ai as List);
      if (settings != null &&
          settings.baseUrl.isNotEmpty &&
          aiEndpoint(settings.baseUrl) == null) {
        throw _invalid;
      }
      final extra = value['otherProfiles'];
      if (extra != null &&
          (nested ||
              extra is! Map<String, dynamic> ||
              extra.length >= StudyProfiles.limit)) {
        throw _invalid;
      }
      final locals = value['localSettings'];
      return FullBackup(
        snapshot: data,
        platforms: PlatformBackup.decode(utf8.encode(jsonEncode(platforms))),
        materials: materials.map((course, rows) {
          if (validCourseId(course) == null || rows is! List) throw _invalid;
          return MapEntry(course, [
            for (final (index, row) in rows.indexed)
              CourseMaterial.fromJson('backup-$index', row),
          ]);
        }),
        reviews: [
          for (final row in reviews)
            PublishedReview.fromJson(row as Map) ?? (throw _invalid),
        ],
        ai: settings,
        autoCheckUpdates: autoCheckUpdates,
        localSettings: {
          if (locals is Map)
            for (final name in _localSettings)
              if (locals[name] is Map) name: locals[name],
        },
        otherProfiles: {
          if (extra is Map<String, dynamic>)
            for (final entry in extra.entries)
              entry.key:
                  entry.key.trim().isNotEmpty &&
                      entry.key.length <= 48 &&
                      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(entry.key)
                  ? _decode(entry.value, nested: true)
                  : throw _invalid,
        },
      );
    }
    throw _invalid;
  }

  Future<void> checkAccountConflicts(StudyStore store) async {
    for (final site in Site.values) {
      final existing = await store.credentials(site);
      if (existing != null &&
          platforms.accounts[site]?.username != existing.username) {
        throw FormatException('${site.title} 的本机账号与备份不同。为避免混用两份资料，未进行恢复。');
      }
    }
  }

  Future<void> restore(StudyStore store) async {
    await checkAccountConflicts(store);
    for (final entry in materials.entries) {
      final existing = (await store.materials.load(entry.key))
          .map(materialBackupKey)
          .toSet();
      for (final material in entry.value) {
        if (!existing.add(materialBackupKey(material))) continue;
        await store.materials.add(
          entry.key,
          title: material.title,
          chapter: material.chapter,
          excerpts: material.excerpts,
        );
      }
    }
    if (reviews.isNotEmpty) {
      await PublishedReviewLibrary(store.directory).remember(reviews);
    }
    for (final entry in platforms.accounts.entries) {
      await store.saveCredentials(entry.key, entry.value);
    }
    await store.saveAi(ai);
    await store.saveAutoCheckUpdates(autoCheckUpdates);
    for (final name in _localSettings) {
      await store.saveLocalSettings(name, localSettings[name]);
    }
    await store.save(snapshot);
  }

  Future<Map<String, StudyProfile?>> planOtherProfiles(
    StudyProfiles? profiles,
  ) async {
    if (otherProfiles.isEmpty) return {};
    if (profiles == null || !profiles.canSwitch) {
      throw const FormatException('备份包含多个档案，本机不支持独立档案恢复。');
    }
    final existing = await profiles.list();
    final plan = <String, StudyProfile?>{};
    for (final entry in otherProfiles.entries) {
      final same = existing
          .where(
            (item) => item.id != profiles.active && item.label == entry.key,
          )
          .firstOrNull;
      StudyProfile? target;
      if (same != null) {
        try {
          await entry.value.checkAccountConflicts(profiles.store(same.id));
          target = same;
        } on FormatException {
          target = null;
        }
      }
      plan[entry.key] = target;
    }
    if (existing.length + plan.values.where((value) => value == null).length >
        StudyProfiles.limit) {
      throw const FormatException('没有足够的独立档案位置，未进行恢复。');
    }
    return plan;
  }

  Future<void> restoreOtherProfiles(
    StudyProfiles profiles,
    Map<String, StudyProfile?> plan,
  ) async {
    for (final entry in otherProfiles.entries) {
      final existing = plan[entry.key];
      final profile =
          existing ?? await profiles.create(entry.key, imported: true);
      final other = profiles.store(profile.id);
      await other.open();
      await entry.value.restore(other);
      if (existing == null && entry.value.platforms.sessions.isNotEmpty) {
        await other.saveSessionCookies([
          for (final cookie in entry.value.platforms.sessions)
            if (entry.value.platforms.accounts.containsKey(cookie.site))
              cookie.toJson(),
        ]);
      }
    }
  }

  Future<int> restoreSessions(SchoolSession? session) async {
    if (session == null) return 0;
    var restored = 0;
    for (final site in platforms.accounts.keys) {
      restored += await session.restorePortableSession(site, [
        for (final cookie in platforms.sessions)
          if (cookie.site == site) cookie,
      ]);
    }
    return restored;
  }
}
