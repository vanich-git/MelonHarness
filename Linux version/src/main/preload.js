'use strict';

const { contextBridge, ipcRenderer } = require('electron');

const INVOKE_CHANNELS = new Set([
  'account:checkin', 'account:refresh', 'account:signout', 'account:start-otp',
  'account:status', 'account:verify-2fa', 'account:verify-otp',
  'app:info', 'chat:continue', 'chat:retry', 'chat:send', 'chat:stop', 'chat:pause', 'chat:resume', 'config:update', 'connection:test',
  'jobs:snapshot', 'jobs:kill', 'jobs:clear-finished',
  'chat:queue-update', 'chat:queue-remove',
  'file:create', 'file:delete', 'file:list', 'file:read', 'file:rename', 'file:write', 'git:changes', 'git:init',
  'remote:status', 'remote:start', 'remote:stop', 'remote:toggle', 'remote:regenerate', 'remote:pair', 'remote:revoke',
  'run:status', 'run:start', 'run:stop', 'run:set-command',
  'system:diagnostics', 'system:export-diagnostics', 'system:backup', 'system:restore', 'system:open-logs',
  'subagent:send', 'subagent:interrupt',
  'bundle:list', 'bundle:remove', 'bundle:toggle', 'bundle:install-url', 'bundle:install-folder', 'bundle:install-zip',
  'skill:install-folder', 'skill:install-zip', 'thread:side',
  'mcp:add-preset', 'mcp:delete', 'mcp:import-claude', 'mcp:import-codex', 'mcp:list',
  'mcp:presets', 'mcp:save', 'model:select', 'models:list', 'plugin:toggle',
  'project:add-dialog', 'project:remove', 'project:select',
  'provider:delete', 'provider:save', 'question:answer',
  'shell:open-external', 'shell:open-path', 'shell:show-item', 'state:get',
  'terminal:close', 'terminal:list', 'terminal:open', 'terminal:read', 'terminal:signal', 'terminal:write',
  'thread:archive', 'thread:clear', 'thread:compact', 'thread:context', 'thread:delete', 'thread:export', 'thread:fork',
  'thread:import', 'thread:import-deepseek', 'thread:new', 'thread:rename', 'thread:select', 'thread:set-draft',
  'thread:toggle-chat-mode', 'thread:toggle-unread', 'thread:update',
  'update:check', 'update:install',
  'core:check', 'core:apply', 'core:set-url'
]);

const EVENT_CHANNELS = new Set([
  'agents:changed', 'app:about', 'app:command', 'browser:show', 'chat:delta', 'chat:error', 'chat:round',
  'chat:running', 'chat:tool', 'jobs:changed', 'question:answered', 'question:ask',
  'run:output', 'run:state', 'state:changed', 'subagent:delta', 'terminal:output', 'terminal:update', 'update:phase'
]);

contextBridge.exposeInMainWorld('melon', {
  invoke: (channel, ...args) => {
    if (!INVOKE_CHANNELS.has(channel)) {
      return Promise.resolve({ ok: false, error: 'Неизвестный IPC-канал: ' + String(channel) });
    }
    return ipcRenderer.invoke(channel, ...args);
  },
  on: (channel, listener) => {
    if (!EVENT_CHANNELS.has(channel) || typeof listener !== 'function') return () => {};
    const handler = (_event, payload) => {
      try { listener(payload); } catch (error) { console.error(error); }
    };
    ipcRenderer.on(channel, handler);
    return () => ipcRenderer.removeListener(channel, handler);
  },
  versions: {
    electron: process.versions.electron,
    chrome: process.versions.chrome,
    node: process.versions.node
  }
});
