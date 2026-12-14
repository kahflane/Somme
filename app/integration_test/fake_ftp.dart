// A small FTP server for tests, on this computer: it serves one folder, in
// passive mode, with the commands Somme's FTP client uses. Nothing leaves
// the computer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

class FakeFtp {
  FakeFtp._(this._server, this.root, this.user, this.password);

  final ServerSocket _server;

  /// The folder it serves, as /.
  final Directory root;
  final String user, password;

  /// Each command it was sent, like `STOR /notes.txt`.
  final said = <String>[];

  int get port => _server.port;

  static Future<FakeFtp> start({required Directory root, String user = 'sam', String password = 'open sesame'}) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeFtp._(server, root, user, password);
    server.listen(fake._session);
    return fake;
  }

  Future<void> stop() => _server.close();

  String _local(String cwd, String path) {
    final abs = path.startsWith('/') ? path : (cwd.endsWith('/') ? '$cwd$path' : '$cwd/$path');
    final parts = <String>[];
    for (final part in abs.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
        continue;
      }
      parts.add(part);
    }
    return '${root.path}/${parts.join('/')}';
  }

  String _abs(String cwd, String path) {
    final local = _local(cwd, path);
    final rel = local.substring(root.path.length);
    return rel.isEmpty ? '/' : rel;
  }

  Future<void> _session(Socket control) async {
    var cwd = '/';
    var loggedIn = false;
    String? renaming;
    ServerSocket? passive;
    final lines = control.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
    void reply(String text) => control.write('$text\r\n');
    reply('220 Fake FTP ready');

    Future<Socket?> dataSocket() async {
      final listening = passive;
      if (listening == null) return null;
      passive = null;
      final socket = await listening.first.timeout(const Duration(seconds: 10));
      await listening.close();
      return socket;
    }

    String facts(FileSystemEntity entity) {
      final stat = entity.statSync();
      final dir = stat.type == FileSystemEntityType.directory;
      final m = stat.modified.toUtc();
      String two(int n) => n.toString().padLeft(2, '0');
      final modify = '${m.year}${two(m.month)}${two(m.day)}${two(m.hour)}${two(m.minute)}${two(m.second)}';
      return 'type=${dir ? 'dir' : 'file'};size=${dir ? 0 : stat.size};modify=$modify; ${entity.uri.pathSegments.where((s) => s.isNotEmpty).last}';
    }

    await for (final line in lines) {
      final space = line.indexOf(' ');
      final verb = (space < 0 ? line : line.substring(0, space)).toUpperCase();
      final arg = space < 0 ? '' : line.substring(space + 1);
      said.add(verb == 'PASS' ? 'PASS ****' : line);
      if (!loggedIn && !{'USER', 'PASS', 'QUIT', 'FEAT', 'AUTH', 'OPTS'}.contains(verb)) {
        reply('530 Please log in');
        continue;
      }
      switch (verb) {
        case 'USER':
          reply(arg == user ? '331 Password please' : '530 No such user');
        case 'PASS':
          loggedIn = arg == password;
          reply(loggedIn ? '230 Logged in' : '530 Wrong password');
        case 'AUTH':
          reply('502 No TLS here');
        case 'FEAT':
          reply('211-Features:');
          reply(' MLST type*;size*;modify*;');
          reply(' EPSV');
          reply(' UTF8');
          reply('211 End');
        case 'OPTS' || 'TYPE':
          reply('200 OK');
        case 'PWD':
          reply('257 "$cwd" is the current directory');
        case 'CWD':
          final to = _local(cwd, arg);
          if (Directory(to).existsSync()) {
            cwd = _abs(cwd, arg);
            reply('250 OK');
          } else {
            reply('550 No such folder');
          }
        case 'EPSV' || 'PASV':
          passive = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
          final p = passive!.port;
          reply(verb == 'EPSV' ? '229 Entering Extended Passive Mode (|||$p|)' : '227 Entering Passive Mode (127,0,0,1,${p ~/ 256},${p % 256})');
        case 'MLSD' || 'LIST':
          final dir = Directory(_local(cwd, arg.replaceFirst(RegExp(r'^-a\s*'), '')));
          final data = await dataSocket();
          if (data == null || !dir.existsSync()) {
            reply('550 No such folder');
            await data?.close();
            continue;
          }
          reply('150 Here it comes');
          for (final entity in dir.listSync()) {
            data.write('${facts(entity)}\r\n');
          }
          await data.close();
          reply('226 Done');
        case 'MLST':
          final path = _local(cwd, arg);
          final type = FileSystemEntity.typeSync(path);
          if (type == FileSystemEntityType.notFound) {
            reply('550 Not there');
          } else {
            reply('250-Listing');
            reply(' ${facts(type == FileSystemEntityType.directory ? Directory(path) : File(path))}');
            reply('250 End');
          }
        case 'SIZE':
          final file = File(_local(cwd, arg));
          reply(file.existsSync() ? '213 ${file.lengthSync()}' : '550 Not there');
        case 'RETR':
          final file = File(_local(cwd, arg));
          final data = await dataSocket();
          if (data == null || !file.existsSync()) {
            reply('550 Not there');
            await data?.close();
            continue;
          }
          reply('150 Sending');
          await data.addStream(file.openRead());
          await data.close();
          reply('226 Sent');
        case 'STOR':
          final file = File(_local(cwd, arg));
          final data = await dataSocket();
          if (data == null) {
            reply('425 No data connection');
            continue;
          }
          reply('150 Send it');
          final sink = file.openWrite();
          await sink.addStream(data);
          await sink.close();
          reply('226 Stored');
        case 'MKD':
          Directory(_local(cwd, arg)).createSync();
          reply('257 "${_abs(cwd, arg)}" made');
        case 'RMD':
          final dir = Directory(_local(cwd, arg));
          if (dir.existsSync() && dir.listSync().isEmpty) {
            dir.deleteSync();
            reply('250 Gone');
          } else {
            reply('550 Not empty');
          }
        case 'DELE':
          final file = File(_local(cwd, arg));
          if (file.existsSync()) {
            file.deleteSync();
            reply('250 Gone');
          } else {
            reply('550 Not there');
          }
        case 'RNFR':
          renaming = _local(cwd, arg);
          reply(FileSystemEntity.typeSync(renaming) == FileSystemEntityType.notFound ? '550 Not there' : '350 Ready');
        case 'RNTO':
          final from = renaming;
          renaming = null;
          if (from == null) {
            reply('503 RNFR first');
          } else {
            await FileSystemEntity.isDirectory(from) ? Directory(from).renameSync(_local(cwd, arg)) : File(from).renameSync(_local(cwd, arg));
            reply('250 Renamed');
          }
        case 'QUIT':
          reply('221 Bye');
          await control.close();
          return;
        default:
          reply('502 Not here');
      }
    }
  }
}
