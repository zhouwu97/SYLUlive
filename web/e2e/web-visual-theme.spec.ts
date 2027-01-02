import { test, expect, type Page } from "@playwright/test";
import { measureTextContrast } from './visual-contrast';

test('对比度逐层合成接近透明的背景，不把透明白色当成黑底', async ({ page }) => {
  await page.setContent('<div style="background:#fff"><span class="contrast-fixture" style="color:#3358e0">浅色</span><span class="contrast-fixture" style="color:#3358e0;background:rgba(255,255,255,.001)">透明浅色</span></div><div style="background:#000"><span class="contrast-fixture" style="color:#fff">深色</span><span class="contrast-fixture" style="color:#fff;background:rgba(255,255,255,.001)">透明深色</span></div>');
  const result = await page.locator('.contrast-fixture').evaluateAll(measureTextContrast);
  expect(result[0].ratio).toBeCloseTo(5.8123, 3);
  expect(result[1].ratio).toBeCloseTo(result[0].ratio, 2);
  expect(result[2].ratio).toBe(21);
  expect(result[3].ratio).toBeGreaterThan(20);
});

async function visualFixture(page: Page) {
  const errors: string[] = [];
  page.on("pageerror", (error) => errors.push(error.message));
  const post = { id: 675, board_id: 1, title: "视觉验收：校园学习与生活", content: "此处为受控测试数据，用于检查中文排版、真实比例图片和互动栏。", author_id: 7, author: { id: 7, nickname: "测试同学", level: 3 }, created_at: "2026-10-09T09:00:00+08:00", like_count: 4, reply_count: 1, price: 88, images: [{ id: 1, thumb_url: "/uploads/theme-fixture.svg", origin_url: "/uploads/theme-fixture.svg", width: 600, height: 900 }] };
  await page.route("**/uploads/theme-fixture.svg", (route) => route.fulfill({ contentType: "image/svg+xml", body: '<svg xmlns="http://www.w3.org/2000/svg" width="600" height="900"><rect width="600" height="900" fill="#e8ebf4"/><rect x="100" y="100" width="400" height="700" rx="15" fill="#9ba8c7"/><text x="300" y="450" text-anchor="middle" font-size="40" fill="#27314b">TEST FIXTURE</text></svg>' }));
  await page.route("**/api/**", (route) => {
    const url = new URL(route.request().url());
    if (url.pathname === "/api/user/profile") return route.fulfill({ json: { id: 3, nickname: "视觉测试同学", role: "user" } });
    if (url.pathname === "/api/posts") return route.fulfill({ json: { posts: url.searchParams.get("board") === "2" ? Array.from({ length: 5 }, (_, i) => ({ ...post, id: 675 + i, board_id: 2, type: "marketplace_sell", title: `测试教材 ${i + 1}` })) : [post], has_more: false } });
    if (url.pathname === "/api/posts/675") return route.fulfill({ json: { post } });
    if (url.pathname === "/api/posts/675/replies") return route.fulfill({ json: { replies: [{ id: 101, author_id: 8, author: { nickname: "回复测试同学" }, content: "评论正文与操作应保持清楚可读。", created_at: post.created_at }], total: 1 } });
    if (url.pathname === "/api/water/sections") return route.fulfill({ json: { sections: [{ id: 1, slug: "study", title: "课程学习", description: "测试分区说明：课程评价、学习资料和选课建议。" }] } });
    return route.fulfill({ json: { items: [] } });
  });
  return errors;
}

for (const theme of ["light", "dark"]) {
  for (const width of [320, 375, 414, 768, 1132, 1280, 1440, 1900]) {
    // 每个主题和尺寸独立隔离，保留全部断言，避免 64 次导航共用一次超时。
    test(`新主题四个主页面可读、无重叠，保留键盘焦点 ${theme} ${width}px`, async ({ page }) => {
      const errors = await visualFixture(page);
      await page.addInitScript(value => localStorage.setItem("sylulive-theme", value), theme);
      await page.setViewportSize({ width, height: width === 1280 ? 800 : 1000 });
      for (const route of ["./", "community", "post/675", "market"]) {
        await page.goto(route);
        await expect(page.locator(".post-author, .market-card").first()).toBeVisible();
        const result = await page.evaluate(() => {
          const cards = Array.from(document.querySelectorAll(".market-card")).map((el) => ({ picture: el.querySelector(".market-img")!.getBoundingClientRect().bottom, title: el.querySelector("h3")!.getBoundingClientRect(), price: el.querySelector(".price")!.getBoundingClientRect().top }));
          const mediaOutside = Array.from(document.querySelectorAll(".community-feed .media-gallery-1 img, .post-detail-gallery.media-gallery-1 img")).some((img) => {
            const picture = img.getBoundingClientRect(), frame = img.parentElement!.getBoundingClientRect();
            return picture.left < frame.left - 1 || picture.right > frame.right + 1 || picture.top < frame.top - 1 || picture.bottom > frame.bottom + 1;
          });
          const containers = Array.from(document.querySelectorAll<HTMLElement>(".right-rail .rail-card, .market-card")).filter((el) => el.getClientRects().length && getComputedStyle(el).visibility !== "hidden");
          const unbounded = containers.filter((el) => {
            const style = getComputedStyle(el);
            return style.backgroundColor === "rgba(0, 0, 0, 0)" || style.borderTopStyle === "none" || parseFloat(style.borderTopWidth) < 1;
          }).map((el) => el.className);
          const nav = document.querySelector<HTMLElement>(".sidebar")!;
          const frame = nav.getBoundingClientRect();
          const navStyle = getComputedStyle(nav);
          const flatNavigation = parseFloat(navStyle.borderRightWidth) === 0 && navStyle.borderRadius === "0px" && navStyle.boxShadow === "none";
          const cardShortcuts = Array.from(document.querySelectorAll<HTMLElement>(".compact-quick .quick")).every((el) => {
            const style = getComputedStyle(el), icon = getComputedStyle(el.querySelector("i")!);
            return parseFloat(style.borderTopWidth) >= 1 && style.boxShadow === "none" && el.getBoundingClientRect().height >= 44 && icon.backgroundColor !== "rgba(0, 0, 0, 0)" && icon.boxShadow === "none";
          });
          const navOutside = innerWidth > 600 && Array.from(nav.querySelectorAll(".nav-item")).filter(el => !el.closest("details:not([open])") && el.getClientRects().length && getComputedStyle(el).visibility !== "hidden").some((el) => {
            const item = el.getBoundingClientRect();
            return item.left < frame.left || item.right > frame.right || item.width < 44 || item.height < 44;
          });
          const quickOutside = Array.from(document.querySelectorAll(".quick")).some((el) => {
            const button = el.getBoundingClientRect();
            return Array.from(el.querySelectorAll(".quick-copy b")).some((copy) => {
              const text = copy.getBoundingClientRect();
              return text.left < button.left || text.right > button.right || text.bottom > button.bottom;
            });
          });
          const headerOutside = Array.from(document.querySelectorAll<HTMLElement>(".topbar button, .topbar .brand")).filter((el) => el.getClientRects().length).some((el) => {
            const bounds = el.getBoundingClientRect();
            return bounds.left < -1 || bounds.right > innerWidth + 1;
          });
          return { overflow: document.documentElement.scrollWidth > innerWidth, headerOutside, unbounded, flatNavigation, cardShortcuts, navOutside, overlap: quickOutside || mediaOutside || cards.some((card) => card.picture > card.title.top || card.title.bottom > card.price) };
        });
        const contrast = await page.locator(".page-title h1, .page-title p, .btn.primary, .market-price-row .price, .post-market-price, .post-body, .rail-item p, .post-context-copy p, .post-comment-main > p, .today-card h2, .today-card p, .today-card .btn, .today-label, .today-time, .today-side > span, .nav-item.active, .quick-copy b, .profile-rail-head p, .profile-rail-stats small, .post-interaction, .author-follow, .author-level, .market-page .filter-row select, .market-page .filter-row > label, .market-status, .market-meta time, .market-seller > span:last-child, .filter-row input[placeholder]").evaluateAll(measureTextContrast);
        expect(result.overflow, `${theme} ${width} ${route}`).toBe(false);
        expect(result.headerOutside, `${theme} ${width} ${route} header controls fully visible`).toBe(false);
        expect(result.overlap, `${theme} ${width} ${route}`).toBe(false);
        expect(result.unbounded, `${theme} ${width} ${route} visible widget containers`).toEqual([]);
        expect(result.flatNavigation, `${theme} ${width} ${route} integrated navigation`).toBe(true);
        expect(result.cardShortcuts, `${theme} ${width} ${route} community shortcut cards and hit areas`).toBe(true);
        expect(result.navOutside, `${theme} ${width} ${route} navigation hit areas`).toBe(false);
        expect(contrast.filter((item) => item.ratio < 4.5), `${theme} ${width} ${route} contrast`).toEqual([]);
        if (route === "./" && width <= 600) {
          await expect(page.getByRole("searchbox", { name: "搜索帖子" }).or(page.getByRole("textbox", { name: "搜索帖子" }))).toBeVisible();
          const publish = page.getByRole("button", { name: "发布校园内容", exact: true });
          const dock = page.getByRole("navigation", { name: "底部导航" });
          const publishBounds = await publish.boundingBox(), dockBounds = await dock.boundingBox();
          expect(publishBounds!.y + publishBounds!.height, `${theme} ${width} publish stays above navigation`).toBeLessThan(dockBounds!.y);
        }
        if (width === 1280 && ["./", "market"].includes(route)) {
          const aboveFold = await page.locator(route === "market" ? ".market-page > .page-head, .market-page > .filter-row" : ".today-card").evaluateAll((elements) => elements.every((el) => el.getBoundingClientRect().bottom <= innerHeight));
          expect(aboveFold, `${theme} ${route} essential controls at 1280×800`).toBe(true);
        }
        if (width === 1440 || width === 375) await page.screenshot({ path: `artifacts/web-content-ui-2026-10-09/${theme}-${width}-${route === "./" ? "dashboard" : route.replace("/", "-")}.png` });
      }
      if (width === 1440 || width === 375) {
        const publish = page.getByRole("button", { name: "发布闲置", exact: true });
        await publish.click();
        const dialog = page.locator('.post-editor-page');
        await expect(dialog).toBeVisible();
        await expect(page).toHaveURL(/\/compose\?board=2$/);
        await expect(page.getByRole('dialog')).toHaveCount(0);
        await expect(dialog.getByLabel("物品名称", {exact: true})).toBeFocused();
        await expect(dialog).toHaveCSS("opacity", "1");
        const presentation = await dialog.evaluate((el) => {
          return {
            overflow: document.documentElement.scrollWidth > innerWidth,
            primaryBackground: getComputedStyle(el.querySelector(".btn.primary")!).backgroundImage,
          };
        });
        // 标题与正文是透明背景，沿用页面同一套背景合成测量；隐藏的原生选图输入不展示文字。
        const controlContrast = await dialog.locator('input:not([type="file"]), select, textarea, .btn.primary').evaluateAll(measureTextContrast);
        expect(presentation.overflow).toBe(false);
        expect(controlContrast.filter(item => item.ratio < 4.5)).toEqual([]);
        expect(presentation.primaryBackground).toBe("none");
        await dialog.getByLabel("物品名称", { exact: true }).focus();
        expect(await dialog.getByLabel("物品名称", { exact: true }).evaluate((el) => getComputedStyle(el).outlineWidth)).toBe("2px");
        await page.screenshot({ path: `artifacts/web-content-ui-2026-10-09/${theme}-${width}-publish-page.png` });
        await dialog.getByRole('button', {name: '返回上一页', exact: true}).click();
        await expect(dialog).toHaveCount(0);
        await expect(publish).toBeVisible();
      }
      // 返回现在通过页面按钮完成；先进入键盘操作模式，再验证 :focus-visible。
      await page.keyboard.press('Tab');
      await page.getByRole("button", { name: "发布闲置", exact: true }).focus();
      expect(await page.getByRole("button", { name: "发布闲置", exact: true }).evaluate(el => getComputedStyle(el).outlineWidth)).toBe("2px");
      expect(errors).toEqual([]);
    });
  }
}

test('暗色高对比模式的集市筛选只保留系统箭头', async ({ page }) => {
  await visualFixture(page);
  await page.goto('market');
  await page.evaluate(() => document.documentElement.dataset.theme = 'dark');
  const select = page.locator('.market-page .filter-row select').first();
  await expect(select).toHaveCSS('padding-right', '32px');
  await expect(select).toHaveCSS('background-image', /svg/);
  await page.emulateMedia({ forcedColors: 'active' });
  await expect(select).toHaveCSS('appearance', 'auto');
  await expect(select).toHaveCSS('background-image', 'none');
});

test('私信双向时间戳和自定义主题色下的白字保持可读', async ({ page }) => {
  await visualFixture(page);
  await page.route('**/api/messages/conversations', route => route.fulfill({ json: {
    conversations: [{ id: 9, user1_id: 3, user2: { id: 7, nickname: '校园同学' } }],
  } }));
  await page.route('**/api/messages/conversations/9', route => route.fulfill({ json: {
    messages: [3, 7].map(sender_id => ({ id: sender_id, sender_id, content: '测试消息', created_at: '2026-11-16T11:18:00+08:00' })),
  } }));
  await page.goto('messages');
  const text = page.locator('.message-bubble p, .message-bubble small');
  await expect(text).toHaveCount(4);
  for (const theme of ['light', 'dark']) {
    await page.evaluate(value => document.documentElement.dataset.theme = value, theme);
    for (const color of ['#0d7a6f', '#00ff00', '#00ffff']) {
      await page.getByRole('button', { name: '外观设置', exact: true }).click();
      await page.getByLabel('自定义主题色').fill(color);
      await page.keyboard.press('Escape');
      expect((await text.evaluateAll(measureTextContrast)).filter(item => item.ratio < 4.5)).toEqual([]);
    }
  }
});

test("游客在窄屏深浅主题下可完整访问登录入口", async ({ page }) => {
  const errors = await visualFixture(page);
  await page.route("**/api/user/profile", route => route.fulfill({ status: 401, json: { message: "未登录" } }));
  await page.route("**/api/refresh", route => route.fulfill({ status: 401, json: { message: "未登录" } }));
  for (const theme of ["light", "dark"]) {
    await page.addInitScript(value => localStorage.setItem("sylulive-theme", value), theme);
    for (const width of [320, 375]) {
      await page.setViewportSize({ width, height: 900 });
      await page.goto("community");
      const login = page.getByRole("button", { name: "登录", exact: true });
      await expect(login).toBeVisible();
      expect(await login.evaluate(el => { const bounds = el.getBoundingClientRect(); return bounds.left >= 0 && bounds.right <= innerWidth; }), `${theme} ${width} guest login is not clipped`).toBe(true);
      await expect(page.locator(".profile-rail-stats")).toHaveCount(0);
      await login.click();
      await expect(page.getByRole("dialog", { name: "登录沈理校园", exact: true })).toBeVisible();
      await page.keyboard.press("Escape");
      await expect(page.getByRole("dialog")).toHaveCount(0);
    }
  }
  expect(errors).toEqual([]);
});
