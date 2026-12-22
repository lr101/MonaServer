import { expect, test } from '@playwright/test';
import type { Page } from '@playwright/test';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { dataPath } from '../test-data-path.js';

type E2eData = {
  username: string;
  password: string;
  groupName: string;
  publicUnjoinedGroupName?: string;
  publicUnjoinedGroupId?: string;
};

function readE2eData(): E2eData {
  return JSON.parse(readFileSync(dataPath(), 'utf8')) as E2eData;
}

const uiErrors = new WeakMap<Page, string[]>();

test.beforeEach(async ({ page }) => {
  const errors: string[] = [];
  uiErrors.set(page, errors);
  page.on('pageerror', (error) => errors.push(error.message));
  page.on('console', (message) => {
    if (message.type() === 'error') errors.push(message.text());
  });
});

test.afterEach(async ({ page }) => {
  expect(uiErrors.get(page), 'browser UI errors').toEqual([]);
});

test('email-code sign-in remains the default and can switch to password', async ({ page }) => {
  let emailLinkRequests = 0;
  await page.route('**/api/v3/public/auth/email-link/request', async (route) => {
    emailLinkRequests++;
    await route.fulfill({
      status: 202,
      contentType: 'application/json',
      body: '{"accepted":true}',
    });
  });

  await page.goto('/');
  await enableAccessibility(page);
  await expect(page.locator('body')).not.toContainText(/Buff\s+Lisa/i);
  await expect(page.locator('body')).not.toContainText('to continue to');
  await expect(page.getByText('Need an account?', { exact: true })).toBeVisible();
  const identifier = page.locator('input[aria-label="Email or username"]');
  await expect(identifier).toBeVisible();
  await expect(page.getByRole('button', { name: 'Continue', exact: true })).toBeVisible();

  await page.getByRole('button', { name: 'Sign in with password', exact: true }).click();
  await expect(page.locator('#stick-it-login-username')).toBeVisible();
  await expect(page.locator('#stick-it-login-password')).toBeVisible();
  await page.getByRole('button', { name: 'Use email code instead', exact: true }).click();
  await expect(identifier).toBeVisible();
  await expect(page.getByRole('button', { name: 'Continue', exact: true })).toBeVisible();

  await enterFlutterText(page, 'Email or username', 'person@example.com');
  await page.getByRole('button', { name: 'Continue', exact: true }).click();
  await expect(page.locator('input[aria-label="Sign-in code"]')).toBeVisible();
  expect(emailLinkRequests).toBe(1);

  await page.getByRole('button', { name: 'Back', exact: true }).click();
  await expect(identifier).toBeVisible();
});

test('password form keeps browser focus and advances on Enter', async ({ page }) => {
  await page.goto('/');
  await enableAccessibility(page);
  await page.getByRole('button', { name: 'Sign in with password', exact: true }).click();
  const username = page.locator('#stick-it-login-username');
  const password = page.locator('#stick-it-login-password');
  await username.click();
  await expect(username).toBeFocused();
  await username.pressSequentially('exampleuser');
  await expect(username).toHaveValue('exampleuser');
  await username.press('Enter');
  await expect(password).toBeFocused();
  await password.pressSequentially('examplepassword');
  await expect(password).toHaveValue('examplepassword');
});

test('password sign-in publishes browser autofill metadata', async ({ page }) => {
  await page.goto('/');
  await enableAccessibility(page);
  await page.getByRole('button', { name: 'Sign in with password', exact: true }).click();

  const username = page.locator('#stick-it-login-username');
  const password = page.locator('#stick-it-login-password');
  await expect(username).toHaveAttribute('autocomplete', 'username');
  await expect(username).toHaveAttribute('name', 'username');
  await expect(password).toHaveAttribute('autocomplete', 'current-password');
  await expect(password).toHaveAttribute('name', 'password');
  await expect(username).toBeVisible();
  await expect(password).toBeVisible();
  expect(
    await username.evaluate((input: HTMLInputElement) => input.form?.id),
  ).toBe('stick-it-login-autofill-form');
  expect(
    await password.evaluate((input: HTMLInputElement) => input.form?.id),
  ).toBe('stick-it-login-autofill-form');
});

test('secondary auth actions retain 48-pixel hit areas', async ({ page }) => {
  await page.goto('/');
  await enableAccessibility(page);

  for (const name of ['Sign in with password', 'Create account']) {
    const bounds = await page.getByRole('button', { name, exact: true }).boundingBox();
    expect(bounds?.height, `${name} hit area`).toBeGreaterThanOrEqual(48);
  }
});

test('logout clears the session and allows a clean login again', async ({ page }) => {
  test.setTimeout(90_000);
  const data = readE2eData();
  await login(page, data);
  await logout(page);

  // Reuse this running app to exercise a newly created account scope.
  await submitLogin(page, data);
  await page.getByRole('tab', { name: 'Groups', exact: true }).click();
  await expect(page.locator('body')).toContainText(data.groupName, { timeout: 30_000 });
  await logout(page);

  // A full reload must remain signed out, then still allow a fresh login.
  await login(page, data);
  await page.getByRole('tab', { name: 'Groups', exact: true }).click();
  await expect(page.locator('body')).toContainText(data.groupName, { timeout: 30_000 });
});

test('clearing cached data keeps the session and reloads the profile', async ({ page }) => {
  test.setTimeout(60_000);
  const data = readE2eData();
  await login(page, data);
  await page.getByRole('tab', { name: 'Profile', exact: true }).click();
  await expect(page.getByRole('heading', { name: data.username })).toBeVisible();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.mouse.move(225, 650);
  await page.mouse.wheel(0, 1600);
  await page.getByRole('button', { name: /^Clear cached data/ }).click();

  const synced = page.waitForResponse((response) =>
    new URL(response.url()).pathname === '/api/v3/sync' && response.ok());
  await page.getByRole('alertdialog').getByRole('button', { name: 'Delete cache', exact: true }).click();
  await synced;
  await page.waitForURL(/#\/home/);
  await page.getByRole('tab', { name: 'Profile', exact: true }).click();
  await expect(page.getByRole('heading', { name: data.username })).toBeVisible();
  await page.getByRole('tab', { name: 'Groups', exact: true }).click();
  await expect(page.locator('body')).toContainText(data.groupName, { timeout: 30_000 });
});

async function logout(page: Page): Promise<void> {
  await page.getByRole('tab', { name: 'Profile', exact: true }).click();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.mouse.move(225, 650);
  await page.mouse.wheel(0, 1600);
  await page.getByRole('button', { name: 'Log out Sign out on this device', exact: true }).click();
  await page.getByRole('alertdialog').getByRole('button', { name: 'Log out', exact: true }).click();
  await page.waitForURL(/#\/login/, { timeout: 30_000 });
  await expect(page.locator('input[aria-label="Email or username"]')).toBeVisible();
}

test('login survives a month idle and reopening the browser tab', async ({ page, context }) => {
  test.setTimeout(90_000);
  const data = readE2eData();
  // Wasm captures Date.now when loading its imports, so install the clock first.
  const signedInAt = new Date();
  await page.clock.setFixedTime(signedInAt);
  await login(page, data);

  // Advance Date without running a month's worth of animation/polling timers.
  await page.clock.setFixedTime(new Date(signedInAt.getTime() + 31 * 24 * 60 * 60 * 1000));
  const renewed = page.waitForResponse((response) =>
    new URL(response.url()).pathname === '/api/v2/public/refresh' && response.ok());
  const searched = page.waitForResponse((response) =>
    new URL(response.url()).pathname === '/api/v2/groups' && response.ok());
  await page.getByRole('tab', { name: 'Groups', exact: true }).click();
  await page.getByRole('button', { name: 'Find groups', exact: true }).click();
  await renewed;
  await searched;
  await expect(page.locator('input').first()).toBeVisible();
  await expect(page).not.toHaveURL(/#\/login/);

  // A new page has no in-memory access token or sessionStorage from this tab.
  // It must restore the refresh credentials from persistent browser storage.
  const reopened = await context.newPage();
  reopened.on('pageerror', (error) => uiErrors.get(page)!.push(error.message));
  reopened.on('console', (message) => {
    if (message.type() === 'error') uiErrors.get(page)!.push(message.text());
  });
  const restored = reopened.waitForResponse((response) =>
    new URL(response.url()).pathname === '/api/v2/public/refresh' && response.ok());
  await page.close();
  await reopened.goto('/');
  await enableAccessibility(reopened);
  await restored;
  await reopened.getByRole('tab', { name: 'Groups', exact: true }).click();
  await expect(reopened.locator('body')).toContainText(data.groupName, { timeout: 30_000 });
  await expect(reopened).not.toHaveURL(/#\/login/);
});

test('rejected refresh returns to login, survives reload, and permits reauthentication', async ({ page }) => {
  test.setTimeout(90_000);
  const data = readE2eData();
  await login(page, data);
  let rejections = 0;
  await page.route('**/api/v2/public/refresh', async (route) => {
    rejections++;
    await route.fulfill({
      status: 410,
      contentType: 'text/plain',
      body: 'refresh token expired',
    });
  });
  // In-flight batch requests can be rejected after the forced session expiry.
  ignoreExpiredBatchConsoleError(page, () => rejections > 0);
  // The refresh response itself is injected above.
  page.on('console', (message) => {
    if (message.type() === 'error' &&
        message.location().url.endsWith('/api/v2/public/refresh') &&
        message.text() === 'Failed to load resource: the server responded with a status of 410 (Gone)') {
      const errors = uiErrors.get(page)!;
      const index = errors.lastIndexOf(message.text());
      if (index >= 0) errors.splice(index, 1);
    }
  });
  await page.reload();
  await page.waitForURL(/#\/login/, { timeout: 30_000 });
  await enableAccessibility(page);
  await expect(page.getByText('Your session expired. Sign in again to continue.')).toBeVisible();
  expect(rejections).toBe(1);

  await page.reload();
  await enableAccessibility(page);
  await expect(page.getByText('Your session expired. Sign in again to continue.')).toBeVisible();
  expect(rejections).toBe(1);
  await page.unroute('**/api/v2/public/refresh');
  await submitLogin(page, data);
  await page.getByRole('tab', { name: 'Groups', exact: true }).click();
  await expect(page.locator('body')).toContainText(data.groupName, { timeout: 30_000 });
});

test('expired refresh during group creation returns to sign-in without a network error', async ({ page }) => {
  test.setTimeout(90_000);
  const data = readE2eData();
  await login(page, data);
  await page.getByRole('tab', { name: 'Groups', exact: true }).click();
  await page.getByRole('button', { name: 'Create group', exact: true }).click();

  const chooser = page.waitForEvent('filechooser');
  await page.getByRole('button', { name: 'Change image' }).click();
  await (await chooser).setFiles(resolve(process.cwd(), '../assets/achievements/art.jpeg'));
  await page.locator('.cropper-container').waitFor({ state: 'visible' });
  await page.waitForTimeout(400);
  await page.mouse.click(await page.evaluate(() => window.innerWidth - 24), 28);

  await page.getByRole('textbox', { name: 'Group name' }).click();
  await page.keyboard.type('Invalid refresh create regression');
  await page.getByRole('textbox', { name: 'Description' }).click();
  await page.keyboard.type('This intercepted request must not create a group.');

  let createRequests = 0;
  let refreshRequests = 0;
  await page.route('**/api/v2/groups', async (route) => {
    if (route.request().method() === 'POST') {
      createRequests++;
      await route.fulfill({ status: 401, contentType: 'application/json', body: '{}' });
      return;
    }
    await route.continue();
  });
  await page.route('**/api/v2/public/refresh', async (route) => {
    refreshRequests++;
    await route.fulfill({
      status: 410,
      contentType: 'text/plain',
      body: 'refresh token expired',
    });
  });
  ignoreExpiredBatchConsoleError(page, () => refreshRequests > 0);
  for (const [pathname, status, reason] of [
    ['/api/v2/groups', 401, 'Unauthorized'],
    ['/api/v2/public/refresh', 410, 'Gone'],
  ] as const) {
    const expected = `Failed to load resource: the server responded with a status of ${status} (${reason})`;
    page.on('console', (message) => {
      if (
        message.type() === 'error' &&
        message.location().url.endsWith(pathname) &&
        message.text() === expected
      ) {
        const errors = uiErrors.get(page)!;
        const index = errors.lastIndexOf(message.text());
        if (index >= 0) errors.splice(index, 1);
      }
    });
  }

  await page.getByRole('button', { name: 'Create group', exact: true }).click();
  await page.waitForURL(/#\/login/, { timeout: 30_000 });
  await expect(page.getByText('Your session expired. Sign in again to continue.')).toBeVisible();
  await page.waitForTimeout(500);
  await expect(page.locator('body')).not.toContainText(/HTTP connection failed|Exception occurred.*\/api\/v2\/groups/i);
  expect(createRequests).toBe(1);
  expect(refreshRequests).toBe(1);
});

test('login and restored sessions each sync once without navigation retriggers', async ({ page }) => {
  const data = readE2eData();
  let syncRequests = 0;
  page.on('request', (request) => {
    if (new URL(request.url()).pathname === '/api/v3/sync') syncRequests++;
  });
  const firstSync = page.waitForResponse((response) =>
    new URL(response.url()).pathname === '/api/v3/sync' && response.ok());
  await login(page, data);
  await firstSync;
  await page.getByRole('tab', { name: 'Groups', exact: true }).click();
  await expect(page.locator('body')).toContainText(data.groupName, { timeout: 30_000 });
  await page.getByRole('tab', { name: 'Profile', exact: true }).click();
  await page.getByRole('tab', { name: 'Groups', exact: true }).click();
  expect(syncRequests).toBe(1);

  const restoredSync = page.waitForResponse((response) =>
    new URL(response.url()).pathname === '/api/v3/sync' && response.ok());
  await page.reload();
  await enableAccessibility(page);
  await restoredSync;
  await page.getByRole('tab', { name: 'Groups', exact: true }).click();
  await expect(page.locator('body')).toContainText(data.groupName, { timeout: 30_000 });
  expect(syncRequests).toBe(2);
});

test('logs in and renders the seeded group', async ({ page }) => {
  const data = readE2eData();

  await login(page, data);
  await page.locator('[role="tab"][aria-label="Groups"]').click();
  await expect(page.locator('body')).toContainText('Your groups', { timeout: 30_000 });
  await expect(page.locator('body')).toContainText(data.groupName, { timeout: 30_000 });
});

test('settings navigation exposes its sections and hidden-user empty state', async ({ page }) => {
  await login(page, readE2eData());
  await page.getByRole('tab', { name: 'Profile', exact: true }).click();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();

  await expect(page.getByRole('switch', { name: /Dark appearance/ })).toBeVisible();
  await expect(page.getByRole('group', { name: 'Privacy & data' })).toBeVisible();
  await page.getByRole('button', { name: 'Hidden users', exact: true }).click();
  await expect(page.getByRole('heading', { name: 'Hidden users' })).toBeVisible();
  const accessibilityTree = await page.locator('body').ariaSnapshot();
  expect(accessibilityTree).toContain('No hidden users');
  expect(accessibilityTree).toContain(
    'Users you hide from the map and feed will appear here.',
  );
});

test('loads pins for a public group opened through group search', async ({ page }) => {
  const data = readE2eData();
  const groupName = data.publicUnjoinedGroupName;
  const groupId = data.publicUnjoinedGroupId;
  if (!groupName || !groupId) {
    test.skip(
      true,
      'requires the reusable testdata fixture; source testdata/.env.test before running E2E',
    );
    return;
  }

  await login(page, data);
  await page.locator('[role="tab"][aria-label="Groups"]').click();
  await page
    .getByRole('button', { name: 'Find groups' })
    .click();

  const searchRequest = page.waitForResponse((response) => {
    const url = new URL(response.url());
    return (
      url.pathname === '/api/v2/groups' &&
      url.searchParams.get('search') === groupName &&
      response.ok()
    );
  });
  // Click waits for the Flutter route transition to settle before editing.
  await page.locator('input').first().click();
  await page.locator('input').first().fill(groupName);
  await searchRequest;

  const groupRow = page.getByRole(
    'button',
    { name: new RegExp(escapeRegExp(groupName)) },
  );
  await expect(groupRow).toBeVisible({ timeout: 30_000 });

  const pinsRequest = page.waitForResponse((response) => {
    const url = new URL(response.url());
    return (
      url.pathname === '/api/v2/pins' &&
      url.searchParams.get('groupId') === groupId &&
      response.ok()
    );
  });

  // Metadata and batch reads can supply URLs without per-pin image API calls.
  // Verify the browser actually downloads every visible thumbnail or image.
  const loadedObjectImages = new Set<string>();
  page.on('response', (response) => {
    const url = new URL(response.url());
    const objectMatch = url.pathname.match(
      /^\/monaserver\/pins\/([^/]+)\.png(?:\.thumbnail\.jpg)?$/,
    );
    if (objectMatch && response.ok()) {
      loadedObjectImages.add(objectMatch[1]);
    }
  });

  await groupRow.click();
  const pinsBody = (await (await pinsRequest).json()) as {
    items?: Array<{ id?: string }>;
  };
  const pinIds = new Set(
    (pinsBody.items ?? []).flatMap((pin) => (pin.id ? [pin.id] : [])),
  );
  expect(pinIds.size).toBeGreaterThan(0);
  await expect(page.getByRole('button', { name: 'Join' })).toBeVisible({
    timeout: 30_000,
  });

  await page.getByRole('tab').nth(1).click();
  await expect
    .poll(
      () => [...pinIds].filter((pinId) => loadedObjectImages.has(pinId)).length,
      { timeout: 30_000 },
    )
    .toBe(pinIds.size);
  const pinsPanel = page.locator('[role="tabpanel"]').last();
  const panelBounds = await pinsPanel.boundingBox();
  const viewport = page.viewportSize();
  if (!panelBounds || !viewport) {
    throw new Error('pin grid panel or browser viewport is unavailable');
  }
  // Flutter paints the grid on its canvas, so send a pointer event to the
  // center of the first square tile instead of targeting an ARIA role.
  await page.mouse.click(
    viewport.width / 6,
    panelBounds.y + viewport.width / 6,
  );
  await expect(page.getByText('Pin details', { exact: true })).toBeVisible({
    timeout: 10_000,
  });
});

async function login(
  page: Page,
  data: E2eData,
): Promise<void> {
  await page.goto('/');
  await enableAccessibility(page);
  await submitLogin(page, data);
}

function ignoreExpiredBatchConsoleError(page: Page, expired: () => boolean): void {
  page.on('console', (message) => {
    if (expired() && message.type() === 'error' &&
        new URL(message.location().url || page.url()).pathname === '/api/v3/batch' &&
        message.text() === 'Failed to load resource: the server responded with a status of 401 (Unauthorized)') {
      const errors = uiErrors.get(page)!;
      const index = errors.lastIndexOf(message.text());
      if (index >= 0) errors.splice(index, 1);
    }
  });
}

async function enableAccessibility(page: Page): Promise<void> {
  await page.waitForFunction(
    () => document.querySelector('#splash-screen') === null,
    undefined,
    { timeout: 30_000 },
  );

  const accessibilityPlaceholder = page.locator('flt-semantics-placeholder');
  await accessibilityPlaceholder.waitFor({ state: 'attached', timeout: 15_000 });
  await page.waitForTimeout(500);
  await accessibilityPlaceholder.focus();
  await page.keyboard.press('Enter');
}

async function submitLogin(page: Page, data: E2eData): Promise<void> {
  await page.getByRole('button', { name: 'Sign in with password', exact: true }).click();
  await enterFlutterText(page, 'Username', data.username);
  await enterFlutterText(page, 'Password', data.password);
  await page
    .getByRole('button', { name: 'Sign in', exact: true })
    .click();

  await page.waitForURL(/#\/home/, { timeout: 30_000 });
}

async function enterFlutterText(page: Page, label: string, value: string): Promise<void> {
  const input = page.locator(label === 'Username' ? '#stick-it-login-username' : label === 'Password' ? '#stick-it-login-password' : `input[aria-label="${label}"]`);
  await input.click();
  await expect(input).toBeFocused();
  // Flutter attaches its editing client after DOM focus. Typing in that same
  // frame can lose the first character, especially after a logout transition.
  await page.waitForTimeout(150);
  await input.fill('');
  await input.pressSequentially(value, { delay: 30 });
  await expect(input).toHaveValue(value);
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}


test.use({
  channel: 'chromium',
  launchOptions: { args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] },
});

test.describe('web camera access', () => {
  test.use({
    permissions: ['camera'],
  });

  test('opens a full-frame preview without probing every camera', async ({ page }) => {
    test.setTimeout(60_000);
    await page.addInitScript(() => {
      const devices = navigator.mediaDevices;
      const original = devices.getUserMedia.bind(devices);
      let requests = 0;
      Object.defineProperty(window, '__cameraRequests', { get: () => requests });
      devices.getUserMedia = async (constraints) => {
        requests++;
        return original(constraints);
      };
    });
    await login(page, readE2eData());
    expect(await page.evaluate(() => (window as Window & { __cameraRequests: number }).__cameraRequests)).toBe(0);
    await page.getByRole('tab', { name: 'Camera', exact: true }).click();
    const video = page.locator('video');
    await expect(video).toBeVisible({ timeout: 30_000 });
    await expect(video).toHaveCSS('object-fit', 'cover');
    await expect.poll(() => video.evaluate((element: HTMLVideoElement) => element.readyState)).toBe(4);
    expect(await page.evaluate(() => (window as Window & { __cameraRequests: number }).__cameraRequests)).toBe(2);
    await expect(page.getByRole('button', { name: 'Select camera' })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Take photo', exact: true })).toBeVisible();
    await page.screenshot({ path: 'test-results/camera-portrait.png' });
    await page.setViewportSize({ width: 900, height: 450 });
    await expect(video).toBeVisible();
    await page.screenshot({ path: 'test-results/camera-landscape.png' });
    // Mobile browsers may renegotiate stream dimensions after rotation.
    await video.evaluate(async (element: HTMLVideoElement) => {
      const track = (element.srcObject as MediaStream).getVideoTracks()[0];
      await track.applyConstraints({ width: { exact: 640 }, height: { exact: 480 } });
    });
    await expect.poll(() => video.evaluate((element: HTMLVideoElement) =>
      [element.videoWidth, element.videoHeight])).toEqual([640, 480]);
    await expect.poll(() => video.evaluate((element: HTMLVideoElement) => {
      const bounds = element.getBoundingClientRect();
      return bounds.width / bounds.height;
    })).toBeCloseTo(3 / 4, 2);
    await page.getByRole('button', { name: 'Take photo', exact: true }).click();
    await expect(page.getByRole('heading', { name: 'Select Location' })).toBeVisible({ timeout: 30_000 });
    await page.goBack();
    await expect(video).toBeVisible();
    await expect(page.getByText('Hold steady capturing ...', { exact: true })).toHaveCount(0);
    await expect.poll(() => video.evaluate((element: HTMLVideoElement) => element.paused)).toBe(false);
    await page.getByRole('button', { name: 'Take photo', exact: true }).click();
    await expect(page.getByRole('heading', { name: 'Select Location' })).toBeVisible({ timeout: 30_000 });
    await page.getByRole('button', { name: 'Next', exact: true }).click();
    await expect(page.getByRole('heading', { name: 'Approve' })).toBeVisible();
    await page.getByRole('button', { name: 'Back', exact: true }).click();
    await page.getByRole('heading', { name: 'Select Location' }).waitFor();
    await page.getByRole('button', { name: /^Back/ }).click();
    await expect(video).toBeVisible();
    await expect.poll(() => video.evaluate((element: HTMLVideoElement) => element.paused)).toBe(false);
    await expect(page.getByText('Hold steady capturing ...', { exact: true })).toHaveCount(0);
    await page.getByRole('button', { name: 'Take photo', exact: true }).click();
    await expect(page.getByRole('heading', { name: 'Select Location' })).toBeVisible({ timeout: 30_000 });
  });
  test('camera permission denial is actionable and retry restores preview', async ({ page }) => {
    await page.addInitScript(() => {
      const devices = navigator.mediaDevices;
      const original = devices.getUserMedia.bind(devices);
      let deny = true;
      devices.getUserMedia = async (constraints) => {
        if (deny) {
          deny = false;
          throw new DOMException('Permission denied', 'NotAllowedError');
        }
        return original(constraints);
      };
    });
    await login(page, readE2eData());
    await page.getByRole('tab', { name: 'Camera', exact: true }).click();
    await expect(page.getByRole('group', { name: /Allow camera access/ })).toBeVisible();
    await page.getByRole('button', { name: 'Retry', exact: true }).click();
    await expect(page.locator('video')).toBeVisible({ timeout: 30_000 });
  });

});
