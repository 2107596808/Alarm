import 'dart:convert';
import 'dart:typed_data';

import 'session_cookie.dart';
import 'study.dart';

const platformBackupLimit = 12 * 1024 * 1024;
const _format = 'StudyAlarm.platforms';
const _version = 1;

bool isPortableSession(SessionCookie cookie) {
  final domain = cookie.domain.replaceFirst(RegExp(r'^\.'), '');
  return switch (cookie.site) {
    Site.gdut =>
      cookie.url.host == 'jxfw.gdut.edu.cn' && domain == cookie.url.host,
    Site.classviva =>
      cookie.url.host == 'classviva.hkust-gz.edu.cn' &&
          domain == cookie.url.host,
    Site.chaoxing => !cookie.url.host.startsWith('passport'),
    Site.unipus => cookie.url.host != 'sso.unipus.cn',
  };
}

class PlatformBackup {
  const PlatformBackup(this.accounts, this.sessions);

  final Map<Site, SiteCredentials> accounts;
  final List<SessionCookie> sessions;

  Uint8List encode() => Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'format': _format,
        'version': _version,
        'accounts': {
          for (final entry in accounts.entries)
            entry.key.name: {
              'username': entry.value.username,
              'password': entry.value.password,
              'autoLogin': entry.value.autoLogin,
              if (entry.key == Site.classviva)
                'classvivaRoute': entry.value.classvivaRoute.name,
            },
        },
        'sessions': [
          for (final cookie in sessions)
            if (!cookie.expired && isPortableSession(cookie)) cookie.toJson(),
        ],
      }),
    ),
  );

  static PlatformBackup decode(List<int> bytes) {
    const invalid = FormatException('请选择学习台导出的平台账号与会话备份。');
    if (bytes.length > platformBackupLimit) throw invalid;
    final json = jsonDecode(utf8.decode(bytes));
    if (json
        case {
          'format': _format,
          'version': _version,
          'accounts': final Map accounts,
          'sessions': final List sessions,
        }
        when accounts.length <= Site.values.length && sessions.length <= 256) {
      final accepted = <Site, SiteCredentials>{};
      for (final row in accounts.entries) {
        final site = Site.values
            .where((site) => site.name == row.key)
            .firstOrNull;
        if (site == null) throw invalid;
        if (row.value
            case {
              'username': final String name,
              'password': final String password,
              'autoLogin': final bool autoLogin,
            }
            when name.trim().isNotEmpty &&
                name.length <= 320 &&
                password.isNotEmpty &&
                password.length <= 4096) {
          accepted[site] = SiteCredentials(
            name,
            password,
            autoLogin: autoLogin,
            classvivaRoute: site == Site.classviva
                ? ClassvivaLoginRoute.fromValue(
                    (row.value as Map)['classvivaRoute'],
                  )
                : ClassvivaLoginRoute.automatic,
          );
        } else {
          throw invalid;
        }
      }
      return PlatformBackup(accepted, portableSessions(sessions));
    }
    throw invalid;
  }
}

List<SessionCookie> portableSessions(List<Object?> rows) => [
  ...{
    for (final cookie
        in rows.whereType<Map>().take(256).map(SessionCookie.fromJson).nonNulls)
      if (isPortableSession(cookie)) cookie.key: cookie,
  }.values,
];
