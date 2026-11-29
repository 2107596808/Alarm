import 'study.dart';

class SessionCookie {
  const SessionCookie({
    required this.url,
    required this.name,
    required this.value,
    required this.domain,
    required this.path,
    required this.secure,
    required this.httpOnly,
    this.expires,
    this.sameSite,
  });

  final Uri url;
  final String name;
  final String value;
  final String domain;
  final String path;
  final bool secure;
  final bool httpOnly;
  final int? expires;
  final String? sameSite;

  Site get site => Site.values.firstWhere((site) => site.permits(url));
  String get key => '$domain\n$path\n$name';
  bool get expired =>
      expires != null && expires! <= DateTime.now().millisecondsSinceEpoch;

  bool matches(Uri target) {
    final host = domain.replaceFirst(RegExp(r'^\.'), '');
    final hostMatches =
        target.host == host ||
        domain.startsWith('.') && target.host.endsWith('.$host');
    final targetPath = target.path.isEmpty ? '/' : target.path;
    return site.permits(target) &&
        hostMatches &&
        (targetPath == path ||
            targetPath.startsWith(path.endsWith('/') ? path : '$path/'));
  }

  Map<String, Object?> toJson() => {
    'url': url.toString(),
    'name': name,
    'value': value,
    'domain': domain,
    'path': path,
    'secure': secure,
    'httpOnly': httpOnly,
    'expires': expires,
    'sameSite': sameSite,
  };

  static SessionCookie? fromJson(Map data) {
    final url = data['url'] is String ? Uri.tryParse(data['url']) : null;
    if (url == null ||
        url.hasQuery ||
        url.hasFragment ||
        !Site.values.any((site) => site.permits(url))) {
      return null;
    }
    final name = data['name'];
    final value = data['value'];
    final domain = data['domain'];
    final path = data['path'];
    final expires = data['expires'];
    final sameSite = data['sameSite'];
    if (name is! String ||
        !RegExp(r'^[!#$%&*+\-.^_`|~0-9A-Za-z]+$').hasMatch(name) ||
        value is! String ||
        value.isEmpty ||
        value.length > 16000 ||
        RegExp(r'[\x00-\x1f\x7f;]').hasMatch(value) ||
        domain is! String ||
        path is! String ||
        !path.startsWith('/') ||
        path.contains(RegExp(r'[\r\n;]')) ||
        expires != null && (expires is! int || expires > 8640000000000000) ||
        data['secure'] is! bool ||
        data['httpOnly'] is! bool ||
        sameSite != null &&
            !const {'Strict', 'Lax', 'None'}.contains(sameSite)) {
      return null;
    }
    final host = domain.replaceFirst(RegExp(r'^\.'), '');
    if (url.host != host &&
        !(domain.startsWith('.') && url.host.endsWith('.$host'))) {
      return null;
    }
    final allowed = switch (Site.values.firstWhere(
      (site) => site.permits(url),
    )) {
      Site.gdut => host == 'gdut.edu.cn' || host.endsWith('.gdut.edu.cn'),
      Site.classviva =>
        host == 'hkust-gz.edu.cn' ||
            host.endsWith('.hkust-gz.edu.cn') ||
            host == 'login.microsoftonline.com',
      Site.chaoxing => host == 'chaoxing.com' || host.endsWith('.chaoxing.com'),
      Site.unipus => host == 'unipus.cn' || host.endsWith('.unipus.cn'),
    };
    if (!allowed) return null;
    final cookie = SessionCookie(
      url: url,
      name: name,
      value: value,
      domain: domain,
      path: path,
      secure: data['secure'],
      httpOnly: data['httpOnly'],
      expires: expires as int?,
      sameSite: sameSite as String?,
    );
    return cookie.expired ? null : cookie;
  }
}
