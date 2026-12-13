// A stand-in for GitHub's API on this computer, with one made-up
// repository. It keeps what the app changes, so reading again shows it.

import 'dart:convert';
import 'dart:io';

/// What octocat shows on their profile, with the HTML such pages mix in.
const profileReadme = '''
<div align="center">
  <img src="./banner.svg" alt="Banner" width="320">

  <h2>Hi there, I am octocat</h2>

  I build **small parts** for apps.<br>
  <a href="https://acme.example">My site</a>
</div>

### Now

- Dark mode for [widgets][w]
- <b>Faster</b> search

```sh
echo "<b>stays as it is</b>"
```

[w]: https://github.com/acme/widgets
''';

Map<String, Object?> _user(String login) => {'login': login, 'avatar_url': null};

const _patch = '''
diff --git a/lib/theme.dart b/lib/theme.dart
index 1111111..2222222 100644
--- a/lib/theme.dart
+++ b/lib/theme.dart
@@ -1,4 +1,6 @@
 class Theme {
-  final bool dark = false;
+  final bool dark;
+
+  const Theme({this.dark = false});
 }

diff --git a/README.md b/README.md
index 3333333..4444444 100644
--- a/README.md
+++ b/README.md
@@ -1,2 +1,3 @@
 # Widgets
 Small parts for apps.
+Now with a dark mode.
''';

class FakeGitHub {
  FakeGitHub._(this._server);

  final HttpServer _server;
  String get base => 'http://127.0.0.1:${_server.port}';

  /// Every request the app made, like `POST /repos/acme/widgets/issues`.
  final List<String> asked = [];

  static const _repo = 'acme/widgets';
  static const _bug = {'name': 'bug', 'color': 'd73a4a'};
  static const _feature = {'name': 'enhancement', 'color': 'a2eeef'};
  int _nextId = 100;

  /// By number: `pull` tells which kind it is.
  final Map<int, Map<String, Object?>> _items = {
    12: {
      'pull': true,
      'title': 'Add dark mode',
      'body': 'Adds a **dark** theme.\n\n- [x] colors\n- [ ] docs\n\nSee `lib/theme.dart`.',
      'state': 'open',
      'user': 'octocat',
      'labels': [_feature],
      'created_at': '2026-12-10T08:00:00Z',
      'draft': false,
      'merged': false,
      'review': 'APPROVED',
      'checks': 'SUCCESS',
      'events': <Map<String, Object?>>[
        {
          'event': 'committed',
          'sha': 'a1b2c3d4e5f60718293a4b5c6d7e8f9012345678',
          'message': 'Add the switch\n\nIn settings.',
          'author': {'name': 'octocat', 'date': '2026-12-10T08:10:00Z'},
        },
        {'event': 'labeled', 'actor': _user('octocat'), 'created_at': '2026-12-10T08:12:00Z', 'label': _feature},
        {'event': 'commented', 'id': 1, 'user': _user('hubot'), 'body': 'Does it follow the system setting?', 'created_at': '2026-12-10T09:00:00Z'},
        {'event': 'reviewed', 'id': 2, 'user': _user('mona'), 'state': 'approved', 'body': 'Nice and small.', 'submitted_at': '2026-12-11T10:00:00Z'},
      ],
    },
    11: {
      'pull': true,
      'title': 'Fix crash on start',
      'body': null,
      'state': 'open',
      'user': 'hubot',
      'labels': [_bug],
      'created_at': '2026-12-09T08:00:00Z',
      'draft': true,
      'merged': false,
      'review': null,
      'checks': 'FAILURE',
      'events': <Map<String, Object?>>[],
    },
    9: {
      'pull': true,
      'title': 'First parts',
      'body': 'The first few.',
      'state': 'closed',
      'user': 'mona',
      'labels': <Object?>[],
      'created_at': '2026-11-01T08:00:00Z',
      'closed_at': '2026-11-02T08:00:00Z',
      'draft': false,
      'merged': true,
      'review': null,
      'checks': null,
      'events': <Map<String, Object?>>[],
    },
    7: {
      'pull': false,
      'title': 'Tab key adds spaces',
      'body': 'In a file that uses tabs, Tab puts in spaces.',
      'state': 'open',
      'user': 'mona',
      'labels': [_bug],
      'created_at': '2026-12-08T08:00:00Z',
      'events': <Map<String, Object?>>[],
    },
    5: {
      'pull': false,
      'title': 'Old question',
      'body': 'Answered.',
      'state': 'closed',
      'state_reason': 'completed',
      'user': 'hubot',
      'labels': <Object?>[],
      'created_at': '2026-10-01T08:00:00Z',
      'closed_at': '2026-10-02T08:00:00Z',
      'events': <Map<String, Object?>>[],
    },
  };

  static Future<FakeGitHub> start() async {
    final fake = FakeGitHub._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    fake._server.listen(fake._serve);
    return fake;
  }

  Future<void> stop() => _server.close(force: true);

  int _count(bool pull, bool open) => _items.values.where((item) => item['pull'] == pull && (item['state'] == 'open') == open).length;

  List<Map<String, Object?>> _events(int number) => _items[number]!['events']! as List<Map<String, Object?>>;

  int _comments(int number) => _events(number).where((event) => event['event'] == 'commented').length;

  Map<String, Object?> _node(int number) {
    final item = _items[number]!;
    final pull = item['pull'] == true;
    final merged = item['merged'] == true;
    return {
      'number': number,
      'title': item['title'],
      'state': merged ? 'MERGED' : (item['state'] == 'open' ? 'OPEN' : 'CLOSED'),
      if (!pull) 'stateReason': (item['state_reason'] as String?)?.toUpperCase(),
      if (pull) 'isDraft': item['draft'],
      'createdAt': item['created_at'],
      'closedAt': item['closed_at'],
      if (pull) 'mergedAt': merged ? item['closed_at'] : null,
      if (pull) 'reviewDecision': item['review'],
      'author': _user(item['user']! as String),
      'labels': {'nodes': item['labels']},
      'comments': {'totalCount': _comments(number)},
      if (pull)
        'commits': {
          'nodes': [
            {
              'commit': {
                'statusCheckRollup': item['checks'] == null ? null : {'state': item['checks']},
              },
            },
          ],
        },
    };
  }

  Map<String, Object?> _detail(int number) {
    final item = _items[number]!;
    final pull = item['pull'] == true;
    final open = item['state'] == 'open';
    return {
      'node_id': 'node-$number',
      'number': number,
      'title': item['title'],
      'body': item['body'],
      'state': item['state'],
      'state_reason': item['state_reason'],
      'user': _user(item['user']! as String),
      'labels': item['labels'],
      'assignees': number == 12 ? [_user('octocat')] : <Object?>[],
      'milestone': null,
      'comments': _comments(number),
      'created_at': item['created_at'],
      'locked': false,
      if (pull) ...{
        'draft': item['draft'],
        'merged': item['merged'],
        'merged_at': item['merged'] == true ? item['closed_at'] : null,
        'merged_by': item['merged'] == true ? _user('mona') : null,
        'mergeable': open ? true : null,
        'mergeable_state': item['draft'] == true ? 'draft' : 'clean',
        'requested_reviewers': number == 12 ? [_user('hubot')] : <Object?>[],
        'head': {
          'ref': 'dark-mode',
          'label': '${item['user']}:dark-mode',
          'sha': 'a1b2c3d4e5f60718293a4b5c6d7e8f9012345678',
          'repo': {'full_name': _repo},
        },
        'base': {
          'ref': 'main',
          'label': 'acme:main',
          'sha': '0000000000000000000000000000000000000000',
          'repo': {'full_name': _repo},
        },
        'commits': 2,
        'additions': 4,
        'deletions': 1,
        'changed_files': 2,
      },
    };
  }

  Object? _graphql(Map<String, Object?> body) {
    final query = body['query']! as String;
    final vars = (body['variables'] as Map?)?.cast<String, Object?>() ?? const {};
    if (query.contains('mentionableUsers')) {
      final typed = (vars['query'] as String? ?? '').toLowerCase();
      const people = [('octocat', 'The Octocat'), ('hubot', 'Hu Bot'), ('mona', 'Mona Lisa')];
      return {
        'repository': {
          'mentionableUsers': {
            'nodes': [
              for (final (login, name) in people)
                if (login.startsWith(typed) || name.toLowerCase().split(' ').any((word) => word.startsWith(typed)))
                  {'login': login, 'name': name, 'avatarUrl': null},
            ],
          },
        },
      };
    }
    if (query.contains('markPullRequestReadyForReview')) {
      final number = int.parse((vars['id']! as String).split('-').last);
      _items[number]!['draft'] = false;
      return {
        'markPullRequestReadyForReview': {'clientMutationId': null},
      };
    }
    if (query.contains('search(')) {
      final items = vars['items']! as String;
      final pull = items.contains('is:pr');
      final open = items.contains('is:open');
      final numbers = _items.keys.where((n) => _items[n]!['pull'] == pull && (_items[n]!['state'] == 'open') == open).toList()..sort((a, b) => b.compareTo(a));
      return {
        'open': {'issueCount': _count(pull, true)},
        'closed': {'issueCount': _count(pull, false)},
        'items': {
          'pageInfo': {'hasNextPage': false, 'endCursor': null},
          'nodes': [for (final n in numbers) _node(n)],
        },
      };
    }
    // How many are open.
    return {
      'repository': {
        'nameWithOwner': _repo,
        'pullRequests': {'totalCount': _count(true, true)},
        'issues': {'totalCount': _count(false, true)},
      },
    };
  }

  Future<void> _serve(HttpRequest request) async {
    final path = request.uri.path;
    asked.add('${request.method} $path');
    final text = await utf8.decoder.bind(request).join();
    final body = text.isEmpty ? const <String, Object?>{} : (jsonDecode(text) as Map).cast<String, Object?>();
    Object? answer;
    var status = 200;
    try {
      answer = _answer(request, path, body);
    } on Object catch (e) {
      status = 404;
      answer = {'message': 'Not Found ($e)'};
    }
    request.response.statusCode = status;
    if (answer is String) {
      request.response.headers.contentType = ContentType.text;
      request.response.write(answer);
    } else {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(answer));
    }
    await request.response.close();
  }

  Object? _answer(HttpRequest request, String path, Map<String, Object?> body) {
    final method = request.method;
    if (path == '/graphql') return {'data': _graphql(body)};
    if (path == '/users/octocat') {
      return {
        'login': 'octocat',
        'name': 'The Octocat',
        'avatar_url': null,
        'bio': 'Builds small parts for apps.',
        'company': '@acme',
        'location': 'San Francisco',
        'blog': 'acme.example',
        'twitter_username': 'octocat',
        'followers': 1,
        'following': 9,
      };
    }
    if (path == '/repos/octocat/octocat/readme') return profileReadme;
    const root = '/repos/$_repo';
    if (!path.startsWith(root)) throw StateError('no such repository');
    final parts = path.substring(root.length).split('/').where((part) => part.isNotEmpty).toList();
    switch (parts) {
      case []:
        return {
          'permissions': {'push': true},
          'allow_merge_commit': true,
          'allow_squash_merge': true,
          'allow_rebase_merge': false,
          'delete_branch_on_merge': false,
        };
      case ['labels']:
        return [_bug, _feature];
      case ['issues'] when method == 'POST':
        final number = _items.keys.reduce((a, b) => a > b ? a : b) + 1;
        _items[number] = {
          'pull': false,
          'title': body['title'],
          'body': body['body'],
          'state': 'open',
          'user': 'octocat',
          'labels': <Object?>[],
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'events': <Map<String, Object?>>[],
        };
        return {'number': number};
      case ['pulls', final n] when method == 'GET':
        final number = int.parse(n);
        if (_items[number]?['pull'] != true) throw StateError('no such pull request');
        final wants = request.headers.value(HttpHeaders.acceptHeader) ?? '';
        return wants.contains('diff') ? _patch : _detail(number);
      case ['issues', final n] when method == 'GET':
        return _detail(int.parse(n));
      case ['issues', final n] when method == 'PATCH':
        final item = _items[int.parse(n)]!;
        if (body['title'] case final String title) item['title'] = title;
        if (body['state'] case final String state) {
          item['state'] = state;
          item['state_reason'] = body['state_reason'];
          item['closed_at'] = state == 'closed' ? DateTime.now().toUtc().toIso8601String() : null;
          _events(
            int.parse(n),
          ).add({'event': state == 'closed' ? 'closed' : 'reopened', 'actor': _user('octocat'), 'created_at': DateTime.now().toUtc().toIso8601String()});
        }
        return _detail(int.parse(n));
      case ['issues', final n, 'timeline']:
        return _events(int.parse(n));
      case ['issues', final n, 'comments'] when method == 'POST':
        _events(
          int.parse(n),
        ).add({'event': 'commented', 'id': _nextId++, 'user': _user('octocat'), 'body': body['body'], 'created_at': DateTime.now().toUtc().toIso8601String()});
        return {'id': _nextId};
      case ['issues', final n, 'labels'] when method == 'PUT':
        final names = (body['labels']! as List).cast<String>();
        _items[int.parse(n)]!['labels'] = [
          for (final label in [_bug, _feature])
            if (names.contains(label['name'])) label,
        ];
        return _items[int.parse(n)]!['labels'];
      case ['pulls', _, 'comments']:
        return <Object?>[];
      case ['pulls', _, 'commits']:
        return [
          for (final (i, message) in ['Add the switch\n\nIn settings.', 'Use it in the theme'].indexed)
            {
              'sha': '${i == 0 ? 'a1b2c3d' : 'b2c3d4e'}4e5f60718293a4b5c6d7e8f90123456',
              'commit': {
                'message': message,
                'author': {'name': 'octocat', 'date': '2026-12-10T08:1$i:00Z'},
              },
              'author': _user('octocat'),
            },
        ];
      case ['pulls', final n, 'merge'] when method == 'PUT':
        final item = _items[int.parse(n)]!;
        item['merged'] = true;
        item['state'] = 'closed';
        item['closed_at'] = DateTime.now().toUtc().toIso8601String();
        _events(
          int.parse(n),
        ).add({'event': 'merged', 'actor': _user('octocat'), 'commit_id': '9f8e7d6c5b4a39281706f5e4d3c2b1a098765432', 'created_at': item['closed_at']});
        return {'merged': true};
      case ['pulls', final n, 'reviews'] when method == 'POST':
        _events(int.parse(n)).add({
          'event': 'reviewed',
          'id': _nextId++,
          'user': _user('octocat'),
          'state': switch (body['event']) {
            'APPROVE' => 'approved',
            'REQUEST_CHANGES' => 'changes_requested',
            _ => 'commented',
          },
          'body': body['body'] ?? '',
          'submitted_at': DateTime.now().toUtc().toIso8601String(),
        });
        return {'id': _nextId};
      case ['commits', _, 'check-runs']:
        return {
          'check_runs': [
            {
              'name': 'build',
              'status': 'completed',
              'conclusion': 'success',
              'app': {'name': 'CI'},
              'html_url': null,
            },
          ],
        };
      case ['commits', _, 'status']:
        return {'statuses': <Object?>[]};
      case ['git', 'refs', 'heads', ...]:
        _events(12).add({'event': 'head_ref_deleted', 'actor': _user('octocat'), 'created_at': DateTime.now().toUtc().toIso8601String()});
        return <String, Object?>{};
    }
    throw StateError('nothing at $method $path');
  }
}
