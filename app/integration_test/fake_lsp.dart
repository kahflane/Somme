// A stand-in language server for tests, so none has to be installed. It
// is a Python script that speaks the protocol on its standard streams.
// The core's own tests read the script out of this file too.
//
// What it knows:
// - `oops` in the text is an error, `todo` a warning.
// - After a dot it suggests `len`, `pop` and `push`; elsewhere `main`,
//   `panic`, `print` and `println`.
// - Hovering a word says it is a function.
// - A word is defined on the first line that has `fn <word>`.
// - Tidying takes spaces off the ends of lines.
import 'dart:io';

const fakeLsp = r'''
#!/usr/bin/env python3
import json
import re
import sys


def read():
    length = 0
    while True:
        line = sys.stdin.buffer.readline()
        if not line:
            return None
        line = line.strip()
        if not line:
            break
        name, _, value = line.partition(b":")
        if name.lower() == b"content-length":
            length = int(value)
    return json.loads(sys.stdin.buffer.read(length))


def send(message):
    message["jsonrpc"] = "2.0"
    body = json.dumps(message).encode()
    sys.stdout.buffer.write(b"Content-Length: %d\r\n\r\n" % len(body) + body)
    sys.stdout.buffer.flush()


def span(line, start, end):
    return {"start": {"line": line, "character": start}, "end": {"line": line, "character": end}}


docs = {}


def check(uri):
    problems = []
    for n, line in enumerate(docs[uri].split("\n")):
        for word, severity, message in (("oops", 1, "`oops` is not a thing"), ("todo", 2, "finish this")):
            at = line.find(word)
            if at >= 0:
                problems.append({"range": span(n, at, at + 4), "severity": severity, "source": "fake", "message": message})
    send({"method": "textDocument/publishDiagnostics", "params": {"uri": uri, "diagnostics": problems}})


def word_at(params):
    lines = docs[params["textDocument"]["uri"]].split("\n")
    place = params["position"]
    if place["line"] >= len(lines):
        return None
    for found in re.finditer(r"\w+", lines[place["line"]]):
        if found.start() <= place["character"] <= found.end():
            return found.group()
    return None


def answer(method, params):
    if method == "initialize":
        return {
            "capabilities": {
                "textDocumentSync": 1,
                "completionProvider": {"triggerCharacters": ["."]},
                "hoverProvider": True,
                "definitionProvider": True,
                "documentFormattingProvider": True,
            }
        }
    if method == "textDocument/completion":
        after_dot = (params.get("context") or {}).get("triggerKind") == 2
        names = ["len", "pop", "push"] if after_dot else ["main", "panic", "print", "println"]
        items = [
            {
                "label": name,
                "kind": 3,
                "detail": "fn " + name + "()",
                "documentation": {"kind": "markdown", "value": "The `" + name + "` function."},
            }
            for name in names
        ]
        return {"isIncomplete": False, "items": items}
    if method == "textDocument/hover":
        word = word_at(params)
        if word is None:
            return None
        return {"contents": {"kind": "markdown", "value": "```zig\nfn " + word + "()\n```\n\nA function named `" + word + "`."}}
    if method == "textDocument/definition":
        word = word_at(params)
        uri = params["textDocument"]["uri"]
        for n, line in enumerate(docs[uri].split("\n")):
            at = line.find("fn " + str(word))
            if word is not None and at >= 0:
                return {"uri": uri, "range": span(n, at + 3, at + 3 + len(word))}
        return None
    if method == "textDocument/formatting":
        edits = []
        for n, line in enumerate(docs[params["textDocument"]["uri"]].split("\n")):
            kept = line.rstrip(" ")
            if kept != line:
                edits.append({"range": span(n, len(kept), len(line)), "newText": ""})
        return edits
    return None


while True:
    message = read()
    if message is None:
        break
    method, params = message.get("method"), message.get("params") or {}
    if method == "textDocument/didOpen":
        docs[params["textDocument"]["uri"]] = params["textDocument"]["text"]
        check(params["textDocument"]["uri"])
    elif method == "textDocument/didChange":
        docs[params["textDocument"]["uri"]] = params["contentChanges"][-1]["text"]
        check(params["textDocument"]["uri"])
    elif method == "textDocument/didClose":
        docs.pop(params["textDocument"]["uri"], None)
    elif method == "exit":
        break
    elif "id" in message and method is not None:
        send({"id": message["id"], "result": answer(method, params)})
''';

/// Puts the stand-in server in `dir` under the name of a real one, ready
/// to run. Null when this computer has no Python to run it with.
File? writeFakeLsp(Directory dir, String name) {
  final python = ['/usr/bin/python3', '/usr/local/bin/python3', '/opt/homebrew/bin/python3'].where((path) => File(path).existsSync()).firstOrNull;
  if (python == null) return null;
  final file = File('${dir.path}/$name')..writeAsStringSync(fakeLsp.trimLeft().replaceFirst('/usr/bin/env python3', python));
  Process.runSync('chmod', ['+x', file.path]);
  return file;
}
