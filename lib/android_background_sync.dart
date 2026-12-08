import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'chaoxing.dart';
import 'session_cookie.dart';
import 'sites.dart';
import 'study.dart';
import 'study_profiles.dart';
import 'system_reminders.dart';
import 'unipus.dart';

const _channel = MethodChannel('study_alarm/background_sync');
const _sites = Site.values;

Future<void> scheduleAndroidBackgroundSync(bool enabled) async {
  if (Platform.isAndroid) {
    await _channel.invokeMethod<void>('schedule', enabled);
  }
}

Future<bool> consumeAndroidBackgroundSync(StudyData data) async {
  if (!Platform.isAndroid) return false;
  final input = await _channel.invokeMethod<String>('take');
  if (input == null) return false;
  return applyBackgroundResults(data, jsonDecode(input), DateTime.now());
}

bool applyBackgroundResults(StudyData data, Object? payload, DateTime now) {
  if (payload is! Map) return false;
  var changed = false;
  for (final site in _sites) {
    final row = payload[site.name];
    if (row is! Map || row['base'] != data.synced[site]?.toIso8601String()) {
      continue;
    }
    try {
      final stamp = DateTime.tryParse(row['updated'] as String? ?? '');
      if (stamp == null ||
          stamp.isAfter(now) ||
          now.difference(stamp) > const Duration(days: 2)) {
        continue;
      }
      if (site == Site.gdut) {
        data.updateTimetable(
          Timetable.fromJson(row['timetable'] as Map<String, dynamic>),
          stamp,
        );
      } else {
        List<Work> readWorks(Object? rows) => (rows as List)
            .cast<Map<String, dynamic>>()
            .map((item) {
              final key = '${site.name}:${item['id']}';
              return Work.fromJson(
                item,
                chapterLink: site == Site.chaoxing ? data.work[key]?.url : null,
              );
            })
            .where(
              (item) =>
                  item.site == site &&
                  (item.url == null || site.permits(item.url!)),
            )
            .toList();
        final allItems = readWorks(row['work']);
        final allCatalog = site == Site.unipus
            ? readWorks(row['catalog'])
            : const <Work>[];
        final available = {
          ...(row['courses'] as List? ?? const []).whereType<String>(),
          for (final item in [...allItems, ...allCatalog])
            if (item.course.trim().isNotEmpty) courseSelectionKey(item.course),
        };
        if (available.isNotEmpty) {
          data.availableCourses[site] = available;
        }
        final selected = data.coursesFor(site);
        bool Function(Work)? scope;
        if (selected.isNotEmpty) {
          scope = (item) => courseSelected(selected, item.course);
        }
        final items = selected.isEmpty
            ? allItems
            : allItems
                  .where((item) => courseSelected(selected, item.course))
                  .toList();
        final catalog = selected.isEmpty
            ? allCatalog
            : allCatalog
                  .where((item) => courseSelected(selected, item.course))
                  .toList();
        if (row['activities'] case final List rows when site == Site.chaoxing) {
          final snapshots = <ClassroomActivities>[];
          for (final item in rows.whereType<Map>()) {
            final page = classroomActivityPage(item['page']);
            final course = item['course'];
            final active = item['active'];
            if (page == null || course is! String || active is! Map) continue;
            snapshots.add((
              page: page,
              course: course,
              active: {
                for (final MapEntry(:key, :value) in active.entries)
                  if (key is String &&
                      RegExp(r'^\d{1,20}$').hasMatch(key) &&
                      value is Map &&
                      value['title'] is String)
                    key: (
                      title: value['title'] as String,
                      end: DateTime.tryParse('${value['end']}'),
                    ),
              },
            ));
          }
          data.updateClassroomActivities(snapshots, stamp);
          changed = changed || snapshots.isNotEmpty;
        }
        if (site == Site.chaoxing &&
            items.isEmpty &&
            data.work.values.any((item) => item.site == site)) {
          continue;
        }
        data.updateWork(
          site,
          items,
          complete: row['complete'] == true,
          excluded: (row['excluded'] as List).whereType<String>().toSet(),
          scope: scope,
        );
        if (site == Site.unipus) {
          data.updateCatalog(
            catalog,
            complete: row['complete'] == true,
            scope: scope,
          );
        }
      }
      if (row['complete'] == true) data.synced[site] = stamp;
      changed = true;
    } catch (_) {}
  }
  if (changed) data.checkDeadlines(now);
  return changed;
}

Future<void> runAndroidBackgroundSync() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final id = await _channel.invokeMethod<String>('profile');
    if (id == null) return;
    final profiles = await StudyProfiles.background(id);
    final store = profiles.store(id);
    final snapshot = await store.open(recoverCorruption: false);
    final preferences = await SystemReminders(store).load();
    if (!preferences.backgroundSync) return;
    final cookies = (await store.sessionCookies())
        .whereType<Map>()
        .map(SessionCookie.fromJson)
        .nonNulls
        .toList();
    final results = await Future.wait(
      _sites.map((site) async {
        final owned = cookies.where((cookie) => cookie.site == site).toList();
        if (owned.isEmpty &&
            (site != Site.unipus || snapshot.synced[site] == null)) {
          return null;
        }
        var scanning = true;
        final client = SiteHttp(
          site,
          (url) async => [
            for (final cookie in owned.where(
              (cookie) => !cookie.expired && cookie.matches(url),
            ))
              Cookie(cookie.name, cookie.value),
          ],
          (_, _) async {},
        );
        try {
          final result = await (switch (site) {
            Site.gdut => syncGdut(client),
            Site.classviva => syncClassviva(client),
            Site.chaoxing => syncChaoxing(
              client,
              selectedCourses: snapshot.coursesFor(site),
            ),
            Site.unipus => const UnipusReader().read(
              null,
              DateTime.now(),
              cancelled: () => !scanning,
            ),
          }).timeout(const Duration(seconds: 70));
          return MapEntry(site.name, {
            'base': snapshot.synced[site]?.toIso8601String(),
            'updated': DateTime.now().toIso8601String(),
            'complete': result.failures == 0,
            'courses': result.courses.toList(),
            'timetable': result.timetable?.toJson(),
            'work': result.work.map((work) => work.toJson()).toList(),
            if (site == Site.unipus)
              'catalog': result.catalog.map((work) => work.toJson()).toList(),
            if (site == Site.chaoxing)
              'activities': [
                for (final activity in result.classroomActivities)
                  {
                    'page': activity.page.toString(),
                    'course': activity.course,
                    'active': {
                      for (final entry in activity.active.entries)
                        entry.key: {
                          'title': entry.value.title,
                          'end': entry.value.end?.toIso8601String(),
                        },
                    },
                  },
              ],
            'excluded': result.excludedWork.toList(),
          });
        } catch (_) {
          return null;
        } finally {
          scanning = false;
          client.close();
        }
      }),
    );
    final rawPrevious = await _channel.invokeMethod<String>('pending');
    final previous = rawPrevious == null ? null : jsonDecode(rawPrevious);
    final payload = <String, Object?>{
      if (previous is Map<String, dynamic>) ...previous,
      for (final result in results.nonNulls)
        if (result.value['complete'] == true ||
            previous is! Map ||
            previous[result.key]?['complete'] != true)
          result.key: result.value,
    };
    if (payload.isEmpty) return;
    final now = DateTime.now();
    applyBackgroundResults(snapshot, payload, now);
    await _channel.invokeMethod<void>('publish', {
      'data': jsonEncode(payload),
      'reminders': androidReminderPayload(snapshot, preferences, now),
    });
  } catch (_) {
  } finally {
    await _channel.invokeMethod<void>('finished');
  }
}
