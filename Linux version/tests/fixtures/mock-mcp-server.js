#!/usr/bin/env node
'use strict';

let buffer = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => {
  buffer += chunk;
  let newline;
  while ((newline = buffer.indexOf('\n')) !== -1) {
    const line = buffer.slice(0, newline).trim();
    buffer = buffer.slice(newline + 1);
    if (!line) continue;
    let message;
    try { message = JSON.parse(line); } catch { continue; }
    handle(message);
  }
});

function send(message) {
  process.stdout.write(JSON.stringify(message) + '\n');
}

function handle(message) {
  if (message.id == null) return;
  const id = message.id;
  switch (message.method) {
    case 'initialize':
      send({ jsonrpc: '2.0', id, result: { protocolVersion: '2024-11-05', capabilities: { tools: {}, resources: {} }, serverInfo: { name: 'mock-mcp', version: '1.0' } } });
      break;
    case 'tools/list':
      send({ jsonrpc: '2.0', id, result: { tools: [
        { name: 'echo', description: 'Echo text', inputSchema: { type: 'object', properties: { text: { type: 'string' } }, required: ['text'] } },
        { name: 'fail', description: 'Always fails', inputSchema: { type: 'object', properties: {} } }
      ] } });
      break;
    case 'tools/call': {
      const params = message.params || {};
      if (params.name === 'fail') {
        send({ jsonrpc: '2.0', id, result: { isError: true, content: [{ type: 'text', text: 'mock failure' }] } });
      } else if (params.name === 'echo') {
        const text = (params.arguments && params.arguments.text) || '';
        send({ jsonrpc: '2.0', id, result: { content: [{ type: 'text', text: 'echo:' + text }] } });
      } else {
        send({ jsonrpc: '2.0', id, result: { isError: true, content: [{ type: 'text', text: 'unknown tool' }] } });
      }
      break;
    }
    case 'resources/list':
      send({ jsonrpc: '2.0', id, result: { resources: [{ uri: 'mock://one', name: 'One', mimeType: 'text/plain' }] } });
      break;
    case 'resources/templates/list':
      send({ jsonrpc: '2.0', id, result: { resourceTemplates: [{ uriTemplate: 'mock://{id}', name: 'Mock', description: 'Mock template' }] } });
      break;
    case 'resources/read':
      send({ jsonrpc: '2.0', id, result: { contents: [{ uri: (message.params || {}).uri || 'mock://one', text: 'resource-body' }] } });
      break;
    case 'prompts/list':
      send({ jsonrpc: '2.0', id, result: { prompts: [{ name: 'mock-prompt', description: 'Prompt', arguments: [{ name: 'topic' }] }] } });
      break;
    default:
      send({ jsonrpc: '2.0', id, error: { code: -32601, message: 'Method not found' } });
  }
}
