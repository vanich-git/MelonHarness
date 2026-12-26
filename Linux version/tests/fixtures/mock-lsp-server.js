'use strict';

let buffer = Buffer.alloc(0);
function send(message) {
  const body = Buffer.from(JSON.stringify(message), 'utf8');
  process.stdout.write(`Content-Length: ${body.length}\r\n\r\n`);
  process.stdout.write(body);
}

process.stdin.on('data', (chunk) => {
  buffer = Buffer.concat([buffer, chunk]);
  while (true) {
    const headerEnd = buffer.indexOf('\r\n\r\n');
    if (headerEnd === -1) break;
    const header = buffer.slice(0, headerEnd).toString('utf8');
    const match = header.match(/content-length:\s*(\d+)/i);
    if (!match) { buffer = buffer.slice(headerEnd + 4); continue; }
    const length = parseInt(match[1], 10);
    const start = headerEnd + 4;
    if (buffer.length < start + length) break;
    const body = buffer.slice(start, start + length).toString('utf8');
    buffer = buffer.slice(start + length);
    let message;
    try { message = JSON.parse(body); } catch { continue; }
    handle(message);
  }
});

function handle(message) {
  if (message.method === 'initialize') {
    send({ jsonrpc: '2.0', id: message.id, result: { capabilities: { hoverProvider: true, definitionProvider: true, documentSymbolProvider: true, completionProvider: {} } } });
    return;
  }
  if (message.method === 'initialized') return;
  if (message.method === 'textDocument/didOpen') {
    const uri = message.params.textDocument.uri;
    send({ jsonrpc: '2.0', method: 'textDocument/publishDiagnostics', params: { uri, diagnostics: [{ range: { start: { line: 0, character: 2 }, end: { line: 0, character: 5 } }, severity: 1, message: 'mock diagnostic' }] } });
    return;
  }
  if (message.method === 'textDocument/hover') {
    send({ jsonrpc: '2.0', id: message.id, result: { contents: { kind: 'markdown', value: 'Mock hover info' } } });
    return;
  }
  if (message.method === 'textDocument/definition') {
    send({ jsonrpc: '2.0', id: message.id, result: { uri: 'file:///tmp/mock.js', range: { start: { line: 3, character: 4 }, end: { line: 3, character: 8 } } } });
    return;
  }
  if (message.method === 'textDocument/references' || message.method === 'textDocument/implementation') {
    send({ jsonrpc: '2.0', id: message.id, result: [{ uri: 'file:///tmp/mock.js', range: { start: { line: 1, character: 2 }, end: { line: 1, character: 4 } } }] });
    return;
  }
  if (message.method === 'textDocument/documentSymbol') {
    send({ jsonrpc: '2.0', id: message.id, result: [{ name: 'mockFn', kind: 12, range: { start: { line: 0, character: 0 }, end: { line: 2, character: 0 } }, selectionRange: { start: { line: 0, character: 0 }, end: { line: 0, character: 6 } } }] });
    return;
  }
  if (message.method === 'textDocument/completion') {
    send({ jsonrpc: '2.0', id: message.id, result: { isIncomplete: false, items: [{ label: 'mockCompletion', kind: 3, detail: 'function' }] } });
    return;
  }
  if (message.id != null) send({ jsonrpc: '2.0', id: message.id, result: null });
}
