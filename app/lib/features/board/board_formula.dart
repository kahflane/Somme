import 'dart:math' as math;

/// Works out a table's cells, as a spreadsheet does: a cell that starts
/// with "=" is a formula, like =SUM(B2:B5) or =B2*1.1. Rows count from 1
/// and columns from A, the header row included.
class TableMath {
  TableMath(this.cells);
  final List<List<String>> cells;

  final Map<(int, int), _Value> _done = {};
  final Set<(int, int)> _working = {};

  /// What a cell shows: its own text, or what its formula comes to.
  String shown(int row, int col) {
    final raw = _raw(row, col);
    if (!raw.startsWith('=')) return raw;
    return _value(row, col).shown;
  }

  /// A cell as a number, or null when it is not one.
  double? number(int row, int col) => _value(row, col).number;

  String _raw(int row, int col) => row < cells.length && col < cells[row].length ? cells[row][col].trim() : '';

  _Value _value(int row, int col) {
    final key = (row, col);
    if (_done[key] case final v?) return v;
    final raw = _raw(row, col);
    if (!raw.startsWith('=')) {
      final v = _Value.of(raw);
      _done[key] = v;
      return v;
    }
    if (!_working.add(key)) return const _Value.error('#CYCLE');
    _Value v;
    try {
      final parser = _Parser(raw.substring(1), this);
      final result = parser.expression();
      parser.end();
      v = result.isNaN ? const _Value.error('#ERR') : (result.isInfinite ? const _Value.error('#DIV/0') : _Value.number(result));
    } on _Fail catch (e) {
      v = _Value.error(e.code);
    }
    _working.remove(key);
    _done[key] = v;
    return v;
  }

  /// "B3" as (row 2, column 1).
  static (int, int)? ref(String name) {
    final m = RegExp(r'^\$?([A-Za-z]{1,2})\$?(\d{1,4})$').firstMatch(name);
    if (m == null) return null;
    final letters = m.group(1)!.toUpperCase();
    var col = 0;
    for (final c in letters.codeUnits) {
      col = col * 26 + (c - 64);
    }
    return (int.parse(m.group(2)!) - 1, col - 1);
  }

  /// The name of a column: A, B, … Z, AA.
  static String columnName(int col) {
    var n = col + 1;
    var name = '';
    while (n > 0) {
      final r = (n - 1) % 26;
      name = String.fromCharCode(65 + r) + name;
      n = (n - 1) ~/ 26;
    }
    return name;
  }

  /// A number as a table shows it: whole numbers whole, others to two places.
  static String format(double v) {
    if (v == v.roundToDouble() && v.abs() < 1e15) return v.toInt().toString();
    final s = v.toStringAsFixed(v.abs() >= 100 ? 2 : 4);
    return s.contains('.') ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '') : s;
  }
}

class _Value {
  const _Value.number(double this.number) : raw = '', error = null;
  const _Value.error(String this.error) : number = null, raw = '';
  const _Value.text(this.raw) : number = null, error = null;
  final double? number;
  final String raw;
  final String? error;

  static _Value of(String raw) {
    final clean = raw.replaceAll(',', '').replaceFirst(RegExp(r'^\$'), '');
    final n = double.tryParse(clean.replaceFirst(RegExp(r'%$'), ''));
    if (n != null) return _Value.number(clean.endsWith('%') ? n / 100 : n);
    return _Value.text(raw);
  }

  /// What a formula cell shows.
  String get shown => error ?? (number != null ? TableMath.format(number!) : raw);
}

class _Fail implements Exception {
  const _Fail(this.code);
  final String code;
}

class _Parser {
  _Parser(this.src, this.table);
  final String src;
  final TableMath table;
  int at = 0;

  void _space() {
    while (at < src.length && src[at] == ' ') {
      at++;
    }
  }

  bool _take(String s) {
    _space();
    if (src.startsWith(s, at)) {
      at += s.length;
      return true;
    }
    return false;
  }

  void end() {
    _space();
    if (at != src.length) throw const _Fail('#ERR');
  }

  double expression() {
    var v = _term();
    while (true) {
      if (_take('+')) {
        v += _term();
      } else if (_take('-')) {
        v -= _term();
      } else {
        return v;
      }
    }
  }

  double _term() {
    var v = _power();
    while (true) {
      if (_take('*')) {
        v *= _power();
      } else if (_take('/')) {
        final d = _power();
        if (d == 0) throw const _Fail('#DIV/0');
        v /= d;
      } else {
        return v;
      }
    }
  }

  double _power() {
    final base = _factor();
    if (_take('^')) return math.pow(base, _power()).toDouble();
    return base;
  }

  double _factor() {
    _space();
    if (_take('-')) return -_factor();
    if (_take('+')) return _factor();
    if (_take('(')) {
      final v = expression();
      if (!_take(')')) throw const _Fail('#ERR');
      return _percent(v);
    }
    final number = RegExp(r'\d+(\.\d+)?|\.\d+').matchAsPrefix(src, at);
    if (number != null) {
      at = number.end;
      return _percent(double.parse(number.group(0)!));
    }
    final word = RegExp(r'\$?[A-Za-z]+\$?\d*').matchAsPrefix(src, at);
    if (word == null) throw const _Fail('#ERR');
    final name = word.group(0)!;
    at = word.end;
    if (_take('(')) return _function(name.toUpperCase());
    final cell = TableMath.ref(name);
    if (cell == null) throw const _Fail('#NAME?');
    return _percent(_cell(cell));
  }

  double _percent(double v) => _take('%') ? v / 100 : v;

  double _cell((int, int) at) {
    final v = table._value(at.$1, at.$2);
    if (v.error != null) throw _Fail(v.error!);
    return v.number ?? 0;
  }

  /// The numbers a function's arguments come to: ranges give all theirs.
  List<double> _args() {
    final out = <double>[];
    if (_take(')')) return out;
    do {
      _space();
      final range = RegExp(r'(\$?[A-Za-z]{1,2}\$?\d{1,4})\s*:\s*(\$?[A-Za-z]{1,2}\$?\d{1,4})').matchAsPrefix(src, at);
      if (range != null) {
        at = range.end;
        final a = TableMath.ref(range.group(1)!)!, b = TableMath.ref(range.group(2)!)!;
        for (var r = math.min(a.$1, b.$1); r <= math.max(a.$1, b.$1); r++) {
          for (var c = math.min(a.$2, b.$2); c <= math.max(a.$2, b.$2); c++) {
            final v = table._value(r, c);
            if (v.error != null) throw _Fail(v.error!);
            if (v.number != null) out.add(v.number!);
          }
        }
      } else {
        out.add(expression());
      }
    } while (_take(','));
    if (!_take(')')) throw const _Fail('#ERR');
    return out;
  }

  double _function(String name) {
    final args = _args();
    switch (name) {
      case 'SUM':
        return args.fold(0.0, (s, v) => s + v);
      case 'AVERAGE' || 'AVG' || 'MEAN':
        if (args.isEmpty) throw const _Fail('#DIV/0');
        return args.fold(0.0, (s, v) => s + v) / args.length;
      case 'MIN':
        return args.isEmpty ? 0 : args.reduce(math.min);
      case 'MAX':
        return args.isEmpty ? 0 : args.reduce(math.max);
      case 'COUNT':
        return args.length.toDouble();
      case 'ABS':
        if (args.length != 1) throw const _Fail('#ERR');
        return args.first.abs();
      case 'ROUND':
        if (args.isEmpty || args.length > 2) throw const _Fail('#ERR');
        final places = args.length == 2 ? args[1].round() : 0;
        final f = math.pow(10, places);
        return (args.first * f).roundToDouble() / f;
      case 'SQRT':
        if (args.length != 1 || args.first < 0) throw const _Fail('#ERR');
        return math.sqrt(args.first);
      default:
        throw const _Fail('#NAME?');
    }
  }
}
