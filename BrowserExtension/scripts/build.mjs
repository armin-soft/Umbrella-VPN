import { cpSync, mkdirSync, rmSync, copyFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const shared = ['background.js', 'lib', 'popup', 'icons'];

for (const target of ['chrome', 'firefox']) {
  const out = join(root, 'dist', target);
  rmSync(out, { recursive: true, force: true });
  mkdirSync(out, { recursive: true });
  for (const item of shared) {
    cpSync(join(root, item), join(out, item), { recursive: true });
  }
  copyFileSync(join(root, `manifest.${target}.json`), join(out, 'manifest.json'));
  console.log(`built dist/${target}`);
}
