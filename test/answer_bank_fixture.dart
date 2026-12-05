import 'dart:convert';
import 'dart:io';

class AnswerBankFixture {
  AnswerBankFixture(this.server) {
    server.listen(_handle);
  }

  final HttpServer server;
  final files = <String, String>{};
  int writes = 0;
  int listRequests = 0;
  int getRequests = 0;
  bool allowWrite = true;
  bool sawAuthorization = false;

  Uri get site => Uri.http('127.0.0.1:${server.port}');

  static Future<AnswerBankFixture> start() async =>
      AnswerBankFixture(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  Future<void> close() async => server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    sawAuthorization |=
        request.headers.value(HttpHeaders.authorizationHeader) != null;
    final path = request.uri.path;
    switch ((request.method, path)) {
      case ('POST', '/api/fs/list'):
        listRequests++;
        response.write(
          jsonEncode({
            'code': 200,
            'data': {
              'content': [
                for (final key in files.keys) {'name': key.split('/').last},
              ],
            },
          }),
        );
      case ('POST', '/api/fs/get'):
        getRequests++;
        final input =
            jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final key = input['path'];
        response.write(
          jsonEncode(
            files.containsKey(key) && input['password'] == ''
                ? {
                    'code': 200,
                    'data': {'raw_url': '/d$key'},
                  }
                : {'code': 500, 'message': 'object not found'},
          ),
        );
      case ('PUT', '/api/fs/put'):
        final key = Uri.decodeComponent(request.headers.value('File-Path')!);
        final body = await utf8.decoder.bind(request).join();
        if (!allowWrite ||
            files.containsKey(key) ||
            request.headers.value('Overwrite') != 'false' ||
            request.headers.value('As-Task') != 'false') {
          response.write('{"code":403}');
        } else {
          files[key] = body;
          writes++;
          response.write('{"code":200}');
        }
      case ('GET', _)
          when path.startsWith('/d/') && files.containsKey(path.substring(2)):
        response.write(files[path.substring(2)]);
      default:
        response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }
}
