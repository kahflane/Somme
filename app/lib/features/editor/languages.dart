import 'package:re_highlight/languages/all.dart';
import 'package:re_highlight/re_highlight.dart' show Mode;

/// A language the editor colors.
class Lang {
  const Lang(this.id, this.label);

  /// The name the highlighter knows it by.
  final String id;

  /// The name shown to the user.
  final String label;

  Mode? get mode => builtinAllLanguages[id];
}

const _shell = Lang('bash', 'Shell');
const _toml = Lang('ini', 'TOML');
const _make = Lang('makefile', 'Makefile');
const _cmake = Lang('cmake', 'CMake');
const _docker = Lang('dockerfile', 'Dockerfile');

const _byName = <String, Lang>{
  'makefile': _make,
  'gnumakefile': _make,
  'cmakelists.txt': _cmake,
  'dockerfile': _docker,
  'containerfile': _docker,
  '.bashrc': _shell,
  '.bash_profile': _shell,
  '.zshrc': _shell,
  '.zprofile': _shell,
  '.zshenv': _shell,
  '.profile': _shell,
  'cargo.lock': _toml,
  'gemfile': Lang('ruby', 'Ruby'),
  'rakefile': Lang('ruby', 'Ruby'),
  'nginx.conf': Lang('nginx', 'Nginx'),
  '.gitconfig': Lang('ini', 'Git config'),
  '.editorconfig': Lang('ini', 'EditorConfig'),
  '.env': Lang('properties', 'Environment'),
};

const _byEnding = <String, Lang>{
  'rs': Lang('rust', 'Rust'),
  'toml': _toml,
  'json': Lang('json', 'JSON'),
  'jsonc': Lang('json', 'JSON'),
  'jsonl': Lang('json', 'JSON Lines'),
  'ndjson': Lang('json', 'JSON Lines'),
  'js': Lang('javascript', 'JavaScript'),
  'mjs': Lang('javascript', 'JavaScript'),
  'cjs': Lang('javascript', 'JavaScript'),
  'jsx': Lang('javascript', 'JavaScript'),
  'ts': Lang('typescript', 'TypeScript'),
  'mts': Lang('typescript', 'TypeScript'),
  'cts': Lang('typescript', 'TypeScript'),
  'tsx': Lang('typescript', 'TSX'),
  'py': Lang('python', 'Python'),
  'pyi': Lang('python', 'Python'),
  'go': Lang('go', 'Go'),
  'sh': _shell,
  'bash': _shell,
  'zsh': _shell,
  'fish': _shell,
  'yml': Lang('yaml', 'YAML'),
  'yaml': Lang('yaml', 'YAML'),
  'md': Lang('markdown', 'Markdown'),
  'markdown': Lang('markdown', 'Markdown'),
  'mdx': Lang('markdown', 'Markdown'),
  'html': Lang('xml', 'HTML'),
  'htm': Lang('xml', 'HTML'),
  'xml': Lang('xml', 'XML'),
  'svg': Lang('xml', 'SVG'),
  'plist': Lang('xml', 'Property list'),
  'vue': Lang('vue', 'Vue'),
  'svelte': Lang('xml', 'Svelte'),
  'astro': Lang('xml', 'Astro'),
  'css': Lang('css', 'CSS'),
  'scss': Lang('scss', 'SCSS'),
  'less': Lang('less', 'Less'),
  'c': Lang('c', 'C'),
  'h': Lang('c', 'C'),
  'cpp': Lang('cpp', 'C++'),
  'cc': Lang('cpp', 'C++'),
  'cxx': Lang('cpp', 'C++'),
  'hpp': Lang('cpp', 'C++'),
  'hh': Lang('cpp', 'C++'),
  'hxx': Lang('cpp', 'C++'),
  'm': Lang('objectivec', 'Objective-C'),
  'mm': Lang('objectivec', 'Objective-C'),
  'cs': Lang('csharp', 'C#'),
  'java': Lang('java', 'Java'),
  'kt': Lang('kotlin', 'Kotlin'),
  'kts': Lang('kotlin', 'Kotlin'),
  'gradle': Lang('gradle', 'Gradle'),
  'groovy': Lang('groovy', 'Groovy'),
  'lua': Lang('lua', 'Lua'),
  'rb': Lang('ruby', 'Ruby'),
  'php': Lang('php', 'PHP'),
  'swift': Lang('swift', 'Swift'),
  'dart': Lang('dart', 'Dart'),
  'sql': Lang('sql', 'SQL'),
  'proto': Lang('protobuf', 'Protocol Buffers'),
  'graphql': Lang('graphql', 'GraphQL'),
  'gql': Lang('graphql', 'GraphQL'),
  'ex': Lang('elixir', 'Elixir'),
  'exs': Lang('elixir', 'Elixir'),
  'erl': Lang('erlang', 'Erlang'),
  'scala': Lang('scala', 'Scala'),
  'hs': Lang('haskell', 'Haskell'),
  'ml': Lang('ocaml', 'OCaml'),
  'clj': Lang('clojure', 'Clojure'),
  'r': Lang('r', 'R'),
  'pl': Lang('perl', 'Perl'),
  'nix': Lang('nix', 'Nix'),
  'tf': Lang('ini', 'Terraform'),
  'ini': Lang('ini', 'INI'),
  'cfg': Lang('ini', 'Config'),
  'conf': Lang('nginx', 'Config'),
  'properties': Lang('properties', 'Properties'),
  'env': Lang('properties', 'Environment'),
  'ps1': Lang('powershell', 'PowerShell'),
  'bat': Lang('dos', 'Batch'),
  'cmd': Lang('dos', 'Batch'),
  'vim': Lang('vim', 'Vim script'),
  'tex': Lang('latex', 'LaTeX'),
  'diff': Lang('diff', 'Diff'),
  'patch': Lang('diff', 'Diff'),
  'mk': _make,
  'cmake': _cmake,
  'wasm': Lang('wasm', 'WebAssembly'),
  'wat': Lang('wasm', 'WebAssembly'),
};

/// Finds the language from the file name, or null for plain text.
Lang? detectLanguage(String path) {
  final cut = path.lastIndexOf(RegExp(r'[/\\]'));
  final name = (cut < 0 ? path : path.substring(cut + 1)).toLowerCase();
  final named = _byName[name];
  if (named != null) return named;
  if (name.startsWith('dockerfile.') || name.endsWith('.dockerfile')) return _docker;
  if (name.startsWith('.env.')) return _byName['.env'];
  final dot = name.lastIndexOf('.');
  if (dot < 0) return null;
  return _byEnding[name.substring(dot + 1)];
}
