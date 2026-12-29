// Writes a .br copy beside each large file the web app always loads.
// The relay sends these to browsers that accept them.
import { promises as fs } from 'node:fs';
import { promisify } from 'node:util';
import { brotliCompress, constants as c } from 'node:zlib';

const root = process.argv[2], squeeze = promisify(brotliCompress);
const files = [];
for (const d of ['.', 'canvaskit', 'canvaskit/chromium', 'pkg', 'zxing', 'assets/assets/fonts', 'assets/assets', 'assets/packages/lucide_icons_flutter/assets']) {
  for (const f of await fs.readdir(`${root}/${d}`).catch(() => [])) {
    if (/\.(js|wasm|ttf|otf|txt)$/.test(f) && !/skwasm|wimp/.test(f)) files.push(`${root}/${d}/${f}`);
  }
}
await Promise.all(files.map(async f => {
  const raw = await fs.readFile(f);
  if (raw.length < 4096) return;
  await fs.writeFile(f + '.br', await squeeze(raw, { params: { [c.BROTLI_PARAM_QUALITY]: 11, [c.BROTLI_PARAM_LGWIN]: 22, [c.BROTLI_PARAM_SIZE_HINT]: raw.length } }));
}));
