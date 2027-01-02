import { test, expect } from '@playwright/test';
import { measureTextContrast } from './visual-contrast';

test.use({ reducedMotion: 'reduce' });

test.beforeEach(async ({ page }) => {
  await page.route('**/api/**', route => {
    const path = new URL(route.request().url()).pathname;
    return ['/api/user/profile', '/api/refresh'].includes(path)
      ? route.fulfill({ status: 401, json: { message: '未登录' } })
      : route.fulfill({ json: { items: [] } });
  });
});

for (const width of [390, 1440]) {
  for (const failure of ['blocked', 'quota'] as const) {
    test(`本地存储${failure === 'blocked' ? '被禁用' : '已满'}时页面和主题切换仍可用 ${width}px`, async ({ page }, testInfo) => {
      const errors: string[] = [];
      page.on('pageerror', error => errors.push(error.message));
      await page.setViewportSize({ width, height: 1000 });
      await page.addInitScript(mode => {
        if (mode === 'blocked') {
          Object.defineProperty(window, 'localStorage', {
            get() { throw new DOMException('Storage disabled', 'SecurityError'); },
          });
        } else {
          localStorage.setItem('sylulive-theme', 'dark');
          Storage.prototype.setItem = function () {
            throw new DOMException('Storage full', 'QuotaExceededError');
          };
        }
      }, failure);
      await page.goto('./');
      await expect(page.locator('#mainContent')).toBeVisible();
      await expect(page.locator('html')).toHaveAttribute('data-theme', failure === 'blocked' ? 'light' : 'dark');
      if (width <= 600) await page.getByRole('button', { name: '打开导航', exact: true }).click();
      await page.getByRole('button', { name: '切换主题', exact: true }).click();
      await expect(page.locator('html')).toHaveAttribute('data-theme', failure === 'blocked' ? 'dark' : 'light');
      await page.keyboard.press('Escape');
      await page.keyboard.press('Control+k');
      await page.getByRole('dialog', { name: '搜索功能', exact: true }).getByRole('button', { name: '课表', exact: true }).click();
      await expect(page).toHaveURL(/\/schedule$/);
      await expect(page.locator('#mainContent').getByText('还没有课表', { exact: true })).toBeVisible();
      await expect(page.locator('html')).toHaveAttribute('data-theme', failure === 'blocked' ? 'dark' : 'light');
      await page.screenshot({ path: testInfo.outputPath(`storage-${failure}-${width}.png`) });
      expect(errors).toEqual([]);
    });
  }
}

for (const theme of ['light', 'dark']) {
  test(`未登录按钮在 ${theme} 常规和悬停时均可读`, async ({ page }) => {
    await page.addInitScript(value => localStorage.setItem('sylulive-theme', value), theme);
    await page.goto('./');
    await expect(page.locator('html')).toHaveAttribute('data-theme', theme);
    const login = page.locator('.login-button');
    await expect(login).toBeVisible();
    for (const hover of [false, true]) {
      if (hover) await login.hover();
      await login.evaluate(element => Promise.all(element.getAnimations().map(animation => animation.finished)));
      const [contrast] = await login.evaluateAll(measureTextContrast);
      expect(contrast.ratio).toBeGreaterThanOrEqual(4.5);
    }
  });
}

test('只迁移未标记版本的旧默认外观，用户选择单独保存版本', async ({ page }) => {
  const key = 'sylulive-appearance';
  const legacy = { accent: '#3d63f0', wash: 'section' };
  const migrated = { v: 2, accent: '#0d7a6f', wash: 'section' };
  const stored = () => page.evaluate(name => JSON.parse(localStorage.getItem(name) || 'null'), key);
  await page.goto('./');
  const settings = page.getByRole('button', { name: '外观设置', exact: true });
  await expect(settings).toBeVisible();
  expect(await stored()).toBeNull();
  for (const record of [{ ...legacy, accent: '#235789' }, { ...legacy, wash: 'plain' }, { ...legacy, v: 2 }, legacy]) {
    await page.evaluate(({ key, record }) => localStorage.setItem(key, JSON.stringify(record)), { key, record });
    await page.reload();
    const expected = record === legacy ? migrated : record;
    await expect(page.locator('html')).toHaveAttribute('data-wash', expected.wash);
    expect(await page.evaluate(() => document.documentElement.style.getPropertyValue('--user-accent')))
      .toBe(record === legacy ? '' : record.accent);
    expect(await stored()).toEqual(expected);
  }
  await settings.click();
  await page.getByRole('button', { name: '校园绿', exact: true }).click();
  await page.getByRole('button', { name: '主题淡色', exact: true }).click();
  expect(await stored()).toEqual({ v: 2, accent: '#2b7d48', wash: 'accent' });
});

test('短窗口外观面板可滚动，命令搜索不会叠开，清空后可继续输入', async ({ page }) => {
  await page.setViewportSize({ width: 768, height: 360 });
  await page.goto('./');
  const settings = page.getByRole('button', { name: '外观设置', exact: true });
  await settings.click();
  const gallery = page.getByRole('link', { name: '主题商城' });
  await gallery.focus();
  await expect(gallery).toBeInViewport();
  await page.keyboard.press('Control+k');
  await expect(settings).toHaveAttribute('aria-expanded', 'false');
  const input = page.getByRole('textbox', { name: '搜索功能' });
  await input.fill('没有匹配项');
  await page.getByRole('button', { name: '清空搜索' }).click();
  await expect(input).toBeFocused();
  await page.keyboard.press('Escape');
  await expect(settings).toBeFocused();
});

test('存储正常时保留已有深色设置，切换后的主题在刷新后恢复', async ({ page }) => {
  await page.goto('./');
  await page.evaluate(() => localStorage.setItem('sylulive-theme', 'dark'));
  await page.reload();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  await page.getByRole('button', { name: '切换主题', exact: true }).click();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light');
  await page.reload();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light');
});

test('存储受限时跨手机断点恢复桌面，外观选中态与根节点主题保持一致', async ({ page }) => {
  await page.addInitScript(() => {
    localStorage.setItem('sylulive-appearance', JSON.stringify({ v: 2, accent: '#0d7a6f', wash: 'section' }));
    Storage.prototype.setItem = function () {
      throw new DOMException('Storage full', 'QuotaExceededError');
    };
  });
  await page.setViewportSize({ width: 1440, height: 900 });
  await page.goto('./');
  await page.getByRole('button', { name: '外观设置', exact: true }).click();
  await page.getByRole('button', { name: '校园绿', exact: true }).click();
  await page.setViewportSize({ width: 500, height: 900 });
  await page.setViewportSize({ width: 1440, height: 900 });
  await page.getByRole('button', { name: '外观设置', exact: true }).click();
  await expect(page.getByRole('button', { name: '校园绿', exact: true })).toHaveAttribute('aria-pressed', 'true');
  await page.getByRole('button', { name: '纯色', exact: true }).click();
  expect(await page.evaluate(() => document.documentElement.style.getPropertyValue('--user-accent'))).toBe('#2b7d48');
});
