import { expect, test as base } from '@playwright/test';
import { fileURLToPath } from 'node:url';

const tile = fileURLToPath(new URL('../assets/image/pin_border.png', import.meta.url));

export const test = base.extend({
  context: async ({ context }, use) => {
    const failures: string[] = [];
    context.on('console', (message) => {
      if (message.text().startsWith('failure site=')) failures.push(message.text());
    });
    await context.route('https://map.lr-projects.de/tile/**', (route) =>
      route.fulfill({ path: tile, headers: { 'access-control-allow-origin': '*', 'content-type': 'image/png' } }));
    await use(context);
    expect(failures, 'failures the app reported').toEqual([]);
  },
});
