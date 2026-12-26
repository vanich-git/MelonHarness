'use strict';

const PARALLEL_SAFE_TOOLS = new Set([
  'read', 'read_file', 'grep', 'search_files', 'glob', 'list_files',
  'read_image', 'skill', 'web_search', 'web_fetch', 'fetch_url',
  'list_session', 'list_workspace', 'list_agents', 'list_subagent_models', 'job_list'
]);

function isParallelSafeTool(name) {
  return PARALLEL_SAFE_TOOLS.has(String(name || ''));
}

/// Groups consecutive read-only calls into parallel batches (max `limit`),
/// keeping mutating/interactive calls as their own sequential batches.
function batchToolCalls(calls, isSafe = isParallelSafeTool, limit = 3) {
  const batches = [];
  let current = [];
  for (const call of calls || []) {
    if (isSafe(call && call.name)) {
      current.push(call);
      if (current.length >= limit) {
        batches.push(current);
        current = [];
      }
    } else {
      if (current.length) { batches.push(current); current = []; }
      batches.push([call]);
    }
  }
  if (current.length) batches.push(current);
  return batches;
}

async function runWithConcurrency(items, limit, worker) {
  const list = Array.isArray(items) ? items : [];
  if (!list.length) return [];
  const results = new Array(list.length);
  let next = 0;
  const runners = Math.max(1, Math.min(Number(limit) || 3, list.length));
  const loop = async () => {
    while (true) {
      const index = next++;
      if (index >= list.length) return;
      results[index] = await worker(list[index], index);
    }
  };
  await Promise.all(Array.from({ length: runners }, () => loop()));
  return results;
}

module.exports = { isParallelSafeTool, batchToolCalls, runWithConcurrency, PARALLEL_SAFE_TOOLS };
