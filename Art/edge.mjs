// Run after npm test to refresh the bundled, transparent full-body miniatures.
import { PNG } from 'pngjs';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const out = join(root, 'Sources/Resources/Edge');
mkdirSync(out, {recursive: true});

function trim(name, source) {
  if (process.argv.includes('--fortune-only') && !name.startsWith('fortune-')) return;
  const image = PNG.sync.read(readFileSync(join(root, source)));
  let x0 = image.width, y0 = image.height, x1 = -1, y1 = -1;
  for (let y = 0; y < image.height; y++) {
    for (let x = 0; x < image.width; x++) {
      if (image.data[(y * image.width + x) * 4 + 3] < 4) continue;
      x0 = Math.min(x0, x); y0 = Math.min(y0, y);
      x1 = Math.max(x1, x); y1 = Math.max(y1, y);
    }
  }
  if (x1 < x0 || y1 < y0) throw new Error(`Empty pose: ${source}`);
  const width = x1 - x0 + 1, height = y1 - y0 + 1;
  const result = new PNG({width: width+4, height: height+4});
  result.data.fill(0);
  PNG.bitblt(image, result, x0, y0, width, height, 2, 2);
  writeFileSync(join(out, `${name}.png`), PNG.sync.write(result));
  console.log(name, width, height);
}

for (const [skin, scene] of [['fortune', 'Fortune'], ['studio', 'SantaPet']]) {
  for (const pose of ['idle', 'sleep']) trim(`${skin}-${pose}`, `build/checks/${scene}-620-${pose}.png`);
}
trim('santa-idle', 'Sources/Resources/Sprites/idle.png');
