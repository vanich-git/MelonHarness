'use strict';

const fs = require('fs');
const path = require('path');

function removeSidecars(dir) {
  let entries;
  try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
  for (const entry of entries) {
    const full = path.join(dir, entry.name);
    if (entry.name.startsWith('._') || entry.name === '.DS_Store') {
      try { fs.rmSync(full, { recursive: true, force: true }); } catch {}
    } else if (entry.isDirectory()) {
      removeSidecars(full);
    }
  }
}

module.exports = async function afterPack(context) {
  removeSidecars(context.appOutDir);
};
