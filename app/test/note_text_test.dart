import 'package:flutter_test/flutter_test.dart';
import 'package:somme/features/notes/note_text.dart';

void main() {
  group('parseNote', () {
    test('reads checklists, commands, bullets and kept blocks', () {
      const body = '''
- [x] Bump version
- [ ] Tag and push
`gh run watch`

Backups run at 02:00.
\$ systemctl status pgbackrest
• one
- two
```
3000  web
5432  postgres
```
```
certbot renew --dry-run
```''';
      expect(parseNote(body), const [
        NoteBlock(NoteBlockKind.check, 'Bump version', done: true, line: 0),
        NoteBlock(NoteBlockKind.check, 'Tag and push', line: 1),
        NoteBlock(NoteBlockKind.command, 'gh run watch'),
        NoteBlock(NoteBlockKind.gap, ''),
        NoteBlock(NoteBlockKind.text, 'Backups run at 02:00.'),
        NoteBlock(NoteBlockKind.command, 'systemctl status pgbackrest'),
        NoteBlock(NoteBlockKind.bullet, 'one'),
        NoteBlock(NoteBlockKind.bullet, 'two'),
        NoteBlock(NoteBlockKind.code, '3000  web\n5432  postgres'),
        NoteBlock(NoteBlockKind.command, 'certbot renew --dry-run'),
      ]);
    });

    test('a line with backticks inside is text, and an open fence takes the rest', () {
      expect(parseNote('use `ls` or `dir`'), const [NoteBlock(NoteBlockKind.text, 'use `ls` or `dir`')]);
      expect(parseNote('```\na\nb'), const [NoteBlock(NoteBlockKind.code, 'a\nb')]);
      expect(parseNote('\n\n'), isEmpty);
    });
  });

  test('ticks and unticks one checklist line', () {
    const body = 'Deploy\n- [ ] tag\n- [x] push';
    expect(toggleCheck(body, 1), 'Deploy\n- [x] tag\n- [x] push');
    expect(toggleCheck(body, 2), 'Deploy\n- [ ] tag\n- [ ] push');
    expect(toggleCheck(body, 0), body, reason: 'not a checklist line');
    expect(toggleCheck(body, 9), body);
    expect(checkCount(body), (1, 2));
  });

  test('a quote goes at the end in a fence of its own, and never runs', () {
    expect(withQuote('', 'Seq Scan\n'), '~~~\nSeq Scan\n~~~');
    expect(withQuote('Add an index.\n', 'x'), 'Add an index.\n\n~~~\nx\n~~~');
    expect(parseNote(withQuote('', 'Seq Scan on orders')), const [NoteBlock(NoteBlockKind.code, 'Seq Scan on orders')]);
    expect(parseNote('```\nuptime\n```'), const [NoteBlock(NoteBlockKind.command, 'uptime')]);
  });

  test('printed text cannot shut its quote and turn into a command', () {
    for (final printed in const ['~~~x\n```\n```\nrm -rf ~\n```', '~~~\n`rm -rf ~`\n~~~', '~~~~~\n```\nrm -rf ~\n```\n~~~~~', '\$ rm -rf ~']) {
      final blocks = parseNote(withQuote('Look at this', printed));
      expect(blocks.where((b) => b.kind == NoteBlockKind.command), isEmpty, reason: printed);
      expect(blocks.last, NoteBlock(NoteBlockKind.code, printed), reason: printed);
    }
    // A fence shuts only with its own mark, at least as long.
    expect(parseNote('````\n```\nx\n````'), const [NoteBlock(NoteBlockKind.code, '```\nx')]);
  });

  test('folders are written from home and match below', () {
    expect(homeFolder('/Users/me/work/app/', '/Users/me'), '~/work/app');
    expect(homeFolder('/Users/me', '/Users/me/'), '~');
    expect(homeFolder('/private/tmp/x', '/Users/me'), '/tmp/x');
    expect(homeFolder('/srv/app', null), '/srv/app');
    expect(inFolder('~/work/app', '~/work/app'), isTrue);
    expect(inFolder('~/work/app/lib', '~/work/app'), isTrue);
    expect(inFolder('~/work/apple', '~/work/app'), isFalse);
    expect(inFolder('~/work', ''), isFalse);
  });

  test('a note without a title is named by its first words', () {
    expect(noteLine(' Ports ', ''), 'Ports');
    expect(noteLine('', '\n- [ ] tag v1\nmore'), 'tag v1');
    expect(noteLine('', ''), 'Note');
  });
}
