import { test, expect, type Page } from "@playwright/test";

async function setupMarket(page: Page) {
  const image = (id: number, width: number, height: number) => ({ id, thumb_url: `/uploads/market-test-${id}.svg`, origin_url: `/uploads/market-test-${id}.svg`, width, height });
  const base = { board_id: 2, type: "marketplace_sell", content: "校园闲置", author_id: 7, author: { id: 7, nickname: "测试校友" }, created_at: "2026-10-08T10:30:00+08:00", status: "normal", price: 88, reply_count: 3, images: [image(1, 600, 900)] };
  const state = {
    mode: "filled", requests: [] as URL[], writes: [] as string[], errors: [] as string[],
    posts: [
      { ...base, id: 675, title: "竖图商品：大学英语教材和学习资料" },
      { ...base, id: 676, title: "横图商品：自行车", images: [image(2, 900, 400)] },
      { ...base, id: 677, title: "图片损坏也能进入详情", images: [image(3, 500, 500)] },
      { ...base, id: 678, title: "无图片商品", images: [] },
      { ...base, id: 679, title: "已售商品", status: "sold" },
    ],
  };
  page.on("pageerror", (error) => state.errors.push(error.message));
  await page.route("**/uploads/market-test-*.svg", (route) => route.request().url().endsWith("3.svg")
    ? route.fulfill({ status: 503, body: "" })
    : route.fulfill({ contentType: "image/svg+xml", body: '<svg xmlns="http://www.w3.org/2000/svg" width="600" height="900"><rect width="600" height="900" fill="#d8eee9"/></svg>' }));
  await page.route("**/api/**", async (route) => {
    const url = new URL(route.request().url());
    if (route.request().method() !== "GET") state.writes.push(url.pathname);
    if (["/api/user/profile", "/api/refresh"].includes(url.pathname)) return route.fulfill({ status: 401, json: { message: "未登录" } });
    if (url.pathname === "/api/posts") {
      state.requests.push(url);
      if (state.mode === "slow") await new Promise((resolve) => setTimeout(resolve, 600));
      if (state.mode === "error") return route.fulfill({ status: 503, json: { message: "集市暂时不可用" } });
      return route.fulfill({ json: { posts: state.mode === "empty" ? [] : state.posts, has_more: false } });
    }
    if (/^\/api\/posts\/\d+$/.test(url.pathname)) return route.fulfill({ json: { post: state.posts.find((post) => String(post.id) === url.pathname.split("/").at(-1)) } });
    return route.fulfill({ json: { items: [] } });
  });
  return state;
}

test("集市筛选使用真实参数，进入详情并返回保留筛选；游客发布先登录", async ({ page }) => {
  const state = await setupMarket(page);
  state.posts.push({ ...state.posts[0], id: 680, post_type: "found", type: "found", title: "综合A110拾到钥匙", price: 0 } as any);
  await page.goto("market");
  await expect(page.locator(".market-card")).toHaveCount(6);
  for (const label of ["全部闲置", "出售", "求购", "办事", "失物招领"]) {
    await expect(page.getByRole("button", { name: label, exact: true })).toBeVisible();
  }
  await expect.poll(() => state.requests.at(-1)?.searchParams.get("type")).toBe("trade");
  await page.getByRole("button", { name: "失物招领", exact: true }).click();
  await expect.poll(() => state.requests.at(-1)?.searchParams.get("type")).toBe("lost_found");
  const foundCard = page.locator(".market-card").filter({ hasText: "综合A110拾到钥匙" });
  await expect(foundCard.locator(".market-status")).toHaveText("招领");
  await expect(foundCard.locator(".price")).toHaveText("待认领");
  expect(state.requests.at(-1)?.searchParams.get("sort")).toBe("time");
  expect(state.requests.at(-1)?.searchParams.get("board")).toBe("2");
  await page.getByRole("button", { name: "招领", exact: true }).click();
  await expect.poll(() => state.requests.at(-1)?.searchParams.get("type")).toBe("found");
  await page.getByRole("button", { name: "交易与办事", exact: true }).click();
  await page.getByRole("button", { name: "求购", exact: true }).click();
  await expect(page.getByRole("button", { name: "求购", exact: true })).toHaveAttribute("aria-pressed", "true");
  await page.getByLabel("搜索内容").fill("教材");
  await page.getByRole("button", { name: "搜索", exact: true }).click();
  await expect(page).toHaveURL(/q=/);
  await expect.poll(() => state.requests.at(-1)?.searchParams.get("q")).toBe("教材");
  await expect(page.getByLabel("搜索内容")).toHaveValue("教材");
  await page.getByLabel("价格排序").selectOption("price");
  await expect(page).toHaveURL(/sort=price/);
  await expect.poll(() => state.requests.at(-1)?.searchParams.get("sort")).toBe("price");
  await expect(page.getByLabel("价格排序")).toHaveValue("price");
  await expect(page.getByLabel("仅看未售")).toHaveCount(0);
  const params = state.requests.at(-1)!.searchParams;
  expect(params.get("type")).toBe("buy");
  expect(params.get("status")).toBeNull();
  expect(params.get("q")).toBe("教材");
  expect(params.get("sort")).toBe("price");
  await page.locator(".market-card").first().click();
  await expect(page.getByRole("heading", { name: "竖图商品：大学英语教材和学习资料" })).toBeVisible();
  await expect(page.locator(".post-market-price")).toContainText("88");
  expect(await page.locator(".post-market-summary").evaluate((el) => {
    const summary = el.getBoundingClientRect();
    const gallery = document.querySelector(".post-detail-gallery")!.getBoundingClientRect();
    return summary.bottom <= gallery.top + 1 || summary.left >= gallery.right - 1;
  })).toBe(true);
  await page.getByRole("button", { name: "返回列表" }).click();
  await expect(page.getByLabel("搜索内容")).toHaveValue("教材");
  await expect(page.getByRole("button", { name: "求购", exact: true })).toHaveAttribute("aria-pressed", "true");
  await page.getByRole("button", { name: "发布闲置", exact: true }).click();
  await expect(page.getByRole("dialog", { name: "登录沈理校园" })).toBeVisible();
  expect(state.writes.filter((path) => path !== "/api/refresh")).toEqual([]);
  expect(state.errors).toEqual([]);
});

test("社区与集市网络中断显示中文恢复入口，重试保留筛选", async ({ page }) => {
  const state = await setupMarket(page);
  let disconnected = true;
  await page.route("**/api/posts?**", route => disconnected ? route.abort("failed") : route.fallback());
  for (const route of ["market?q=教材&sort=price&type=marketplace_sell&available=1", "community?q=校园"]) {
    disconnected = true;
    await page.goto(route);
    await expect(page.getByRole("heading", { name: "网络连接暂不可用", exact: true })).toBeVisible();
    await expect(page.getByText("暂时无法连接服务器，请检查网络后重试。", { exact: true })).toBeVisible();
    await expect(page.getByText("Failed to fetch", { exact: true })).toHaveCount(0);
    // 等初次身份恢复及其查询失效完成，避免后台刷新抢先移除重试按钮。
    await page.waitForLoadState("networkidle");
    const before = new URL(page.url()).search;
    if (route.startsWith("market")) {
      await expect(page.getByRole("button", { name: "出售", exact: true })).toHaveAttribute("aria-pressed", "true");
    }
    disconnected = false;
    await page.locator(route.startsWith("market") ? ".market-page" : ".community-page").getByRole("button", { name: "重试", exact: true }).click();
    await expect(page.locator(route.startsWith("market") ? ".market-card" : ".community-feed .feed-card")).toHaveCount(state.posts.length);
    expect(new URL(page.url()).search).toBe(before);
    await expect(page.getByRole("heading", { name: "网络连接暂不可用", exact: true })).toHaveCount(0);
  }
  expect(state.errors).toEqual([]);
});

test("商品图不覆盖标题价格，窄屏无横向溢出，损坏与无图片有可读占位", async ({ page }) => {
  const state = await setupMarket(page);
  await page.goto("market");
  await expect(page.locator(".market-card")).toHaveCount(5);
  await expect(page.getByText("图片暂不可用")).toBeVisible();
  await expect(page.getByText("暂无图片", { exact: true })).toBeVisible();
  for (const width of [1900, 1440, 1040, 860, 390, 320]) {
    await page.setViewportSize({ width, height: 1000 });
    await expect.poll(() => page.locator(".market-img").first().evaluate((el) => Math.abs(el.getBoundingClientRect().width - el.getBoundingClientRect().height))).toBeLessThan(2);
    const geometry = await page.evaluate(() => ({
      overflow: document.documentElement.scrollWidth > innerWidth,
      cards: Array.from(document.querySelectorAll(".market-card")).map((card) => {
        const picture = card.querySelector(".market-img")!.getBoundingClientRect();
        const title = card.querySelector("h3")!.getBoundingClientRect();
        const price = card.querySelector(".price")!.getBoundingClientRect();
        const img = card.querySelector(".market-img img")?.getBoundingClientRect();
        return { titleBelow: title.top >= picture.bottom, priceBelow: price.top >= title.bottom, imageInside: !img || img.bottom <= picture.bottom + 1 };
      }),
    }));
    expect(geometry.overflow, `${width}px overflow`).toBe(false);
    expect(geometry.cards.every((card) => card.titleBelow && card.priceBelow && card.imageInside), `${width}px image overlap`).toBe(true);
  }
  await page.locator(".market-card").filter({ hasText: "图片损坏也能进入详情" }).click();
  await expect(page.getByRole("heading", { name: "图片损坏也能进入详情" })).toBeVisible();
  expect(state.errors).toEqual([]);
});

test("集市加载、失败重试与空态保留筛选", async ({ page }) => {
  const state = await setupMarket(page);
  state.mode = "slow";
  await page.goto("market?q=教材");
  await expect(page.getByText("正在加载…", { exact: true })).toBeVisible();
  await expect(page.locator(".market-card")).toHaveCount(5);
  state.mode = "error";
  await page.getByLabel("价格排序").selectOption("price_desc");
  await expect(page.getByText("集市暂时不可用", { exact: true })).toBeVisible();
  await expect(page.getByLabel("搜索内容")).toHaveValue("教材");
  state.mode = "empty";
  await page.getByRole("button", { name: "重试", exact: true }).click();
  await expect(page.getByText("没有找到闲置", { exact: true })).toBeVisible();
  await expect(page.getByText("试试调整搜索词或筛选条件。", { exact: true })).toBeVisible();
  expect(state.errors).toEqual([]);
});

test("进入集市导航收成图标，离开与浏览器返回恢复，快速切换和减少动态效果不残留", async ({ page }) => {
  await setupMarket(page);
  await page.goto("community");
  const sidebar = page.getByLabel("主导航");
  const sidebarWidth = () => sidebar.evaluate((el) => el.getBoundingClientRect().width);
  await expect.poll(sidebarWidth).toBe(208);
  await sidebar.evaluate((el) => {
    (window as any).__navWidths = [];
    el.addEventListener("transitionrun", () => {
      const start = performance.now();
      const measure = () => {
        (window as any).__navWidths.push(el.getBoundingClientRect().width);
        if (performance.now() - start < 250) requestAnimationFrame(measure);
      };
      requestAnimationFrame(measure);
    }, { once: true });
  });
  await sidebar.getByRole("link", { name: "二手集市", exact: true }).click();
  await expect.poll(sidebarWidth).toBe(60);
  expect(await page.evaluate(() => (window as any).__navWidths.some((width: number) => width > 60 && width < 208))).toBe(true);
  await expect(sidebar.getByRole("link", { name: "食堂", exact: true })).toHaveAttribute("title", "食堂");
  await sidebar.getByRole("link", { name: "食堂", exact: true }).click();
  await expect.poll(sidebarWidth).toBe(208);
  await page.goBack();
  await expect.poll(sidebarWidth).toBe(60);
  await page.goForward();
  await expect.poll(sidebarWidth).toBe(208);
  await sidebar.getByRole("link", { name: "二手集市", exact: true }).press("Enter");
  await expect(page.locator(".app-shell")).toHaveClass(/market-shell/);
  expect(await sidebar.evaluate((el) => getComputedStyle(el).transitionProperty)).toBe("none");
  await sidebar.getByRole("link", { name: "食堂", exact: true }).click();
  await expect.poll(sidebarWidth).toBe(208);
  await sidebar.getByRole("link", { name: "二手集市", exact: true }).click();
  await sidebar.getByRole("link", { name: "校园首页", exact: true }).click();
  await expect.poll(sidebarWidth).toBe(208);
  await page.emulateMedia({ reducedMotion: "reduce" });
  await sidebar.getByRole("link", { name: "二手集市", exact: true }).click();
  await expect(page).toHaveURL(/\/market$/);
  await expect(page.locator(".app-shell")).toHaveClass(/market-shell/);
  expect(await sidebarWidth()).toBe(60);
  expect(await sidebar.evaluate((el) => getComputedStyle(el).transitionProperty)).toBe("none");
  await page.setViewportSize({ width: 390, height: 844 });
  await page.getByRole("navigation", { name: "底部导航" }).getByRole("link", { name: "首页", exact: true }).click();
  await page.getByRole("button", { name: "打开导航" }).click();
  await expect(sidebar.getByRole("link", { name: "校园社区", exact: true })).toBeVisible();
  await expect(sidebar.locator(".nav-text").filter({ hasText: "校园社区" })).toBeVisible();
  await sidebar.getByRole("link", { name: "校园社区", exact: true }).click();
  await expect(sidebar).not.toHaveClass(/open/);
});

test("集市深色和 130% 文字保持商品信息可读", async ({ page }) => {
  await setupMarket(page);
  await page.addInitScript(() => localStorage.setItem("sylulive-theme", "dark"));
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto("market");
  await expect(page.locator(".market-card")).toHaveCount(5);
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
  await page.evaluate(() => {
    const sizes = Array.from(document.body.querySelectorAll<HTMLElement>("*"))
      .map((el) => ({ el, font: parseFloat(getComputedStyle(el).fontSize) }));
    sizes.forEach(({ el, font }) => { el.style.fontSize = `${font * 1.3}px`; });
  });
  expect(await page.evaluate(() => document.documentElement.scrollWidth > innerWidth)).toBe(false);
  expect(await page.locator(".market-card").evaluateAll((cards) => cards.every((card) => card.querySelector(".price")!.getBoundingClientRect().top >= card.querySelector("h3")!.getBoundingClientRect().bottom))).toBe(true);
  await page.screenshot({ path: "artifacts/web-social-redesign-2026-10-09/market-mobile-dark-large-text.png" });
});

type ShellFrame = { route: string; marketShell: boolean; width: number; x: number; icons: number[]; brand: number; opacity: number; overflow: boolean; columns: string; cardWidth: number; bg: string };

async function recordShell(page: Page, reverse = false) {
  await page.evaluate((reverse) => {
    const frames: ShellFrame[] = [];
    const sample = () => {
      const workspace = document.querySelector(".workspace")!;
      const card = document.querySelector(".market-card");
      const grid = document.querySelector(".market-grid");
      const shell = document.querySelector(".app-shell")!;
      frames.push({
        route: location.pathname,
        marketShell: shell.classList.contains("market-shell"),
        width: document.querySelector(".sidebar")!.getBoundingClientRect().width,
        x: workspace.getBoundingClientRect().left,
        icons: Array.from(document.querySelectorAll(".sidebar .nav-icon")).filter(el => !el.closest("details:not([open])")).map((el) => el.getBoundingClientRect().top),
        brand: document.querySelector(".brand")!.getBoundingClientRect().left,
        opacity: Number(getComputedStyle(document.querySelector(".page")!).opacity),
        overflow: document.documentElement.scrollWidth > innerWidth,
        columns: grid ? getComputedStyle(grid).gridTemplateColumns : "",
        cardWidth: card?.getBoundingClientRect().width ?? 0,
        bg: getComputedStyle(shell).backgroundColor,
      });
    };
    (window as any).__shellFrames = frames;
    (window as any).__shellDone = false;
    document.addEventListener("click", () => {
      sample();
      let step = 0, animationStep = 0;
      let currentAnimation: Animation | undefined;
      const tick = () => {
        // 在真实浏览器布局中按60Hz固定采样WAAPI动画，避免繁忙机器漏帧
        // 被误判成动画自身跳位。生产曲线、几何和原有阈值均保持不变。
        const animation = document.querySelector(".workspace")!.getAnimations()[0];
        if (animation && animation !== currentAnimation) {
          currentAnimation = animation;
          animationStep = 0;
          animation.pause();
        }
        if (animation) animation.currentTime = animationStep++ * (1000 / 60);
        sample();
        if (reverse && step === 4) document.querySelector<HTMLAnchorElement>('.sidebar a[href="/web/community"]')!.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1 }));
        if (++step < 27) requestAnimationFrame(tick);
        else {
          currentAnimation?.finish();
          (window as any).__shellDone = true;
        }
      };
      requestAnimationFrame(tick);
    }, { capture: true, once: true });
  }, reverse);
}

async function shellFrames(page: Page): Promise<ShellFrame[]> {
  await expect.poll(() => page.evaluate(() => (window as any).__shellDone)).toBe(true);
  return page.evaluate(() => (window as any).__shellFrames);
}

test("公共外壳一致，收展逐帧没有图标跳位、透明闪屏、网格换列或横向溢出", async ({ page }) => {
  await setupMarket(page);
  for (const width of [1440, 1040, 820]) {
    await page.setViewportSize({ width, height: 1000 });
    await page.goto("community");
    await expect(page.getByRole("heading", { name: "校园社区", exact: true })).toBeVisible();
    await recordShell(page);
    await page.getByLabel("主导航").getByRole("link", { name: "二手集市", exact: true }).click();
    const frames = await shellFrames(page);
    const activeFrames = frames.filter(frame => frame.marketShell);
    const movedIcons = activeFrames.flatMap((frame, sample) => frame.icons.flatMap((top, icon) => Math.abs(top - activeFrames[0].icons[icon]) >= 1 ? [{ width, sample, icon, delta: top - activeFrames[0].icons[icon] }] : []));
    expect(movedIcons).toEqual([]);
    const centeredGap = await page.evaluate(() => {
      const nav = document.querySelector(".sidebar")!.getBoundingClientRect();
      const scroll = document.querySelector(".sidebar-scroll")!.getBoundingClientRect();
      return Math.abs((scroll.top - nav.top) - (nav.bottom - scroll.bottom));
    });
    expect(centeredGap).toBeLessThan(28);
    const railInsets = await page.locator(".market-shell .sidebar-scroll").evaluate(rail => {
      const bounds = rail.getBoundingClientRect();
      return [...rail.querySelectorAll(".nav-item.active, .sidebar-more summary")].map(control => {
        const rect = control.getBoundingClientRect();
        return { left: rect.left - bounds.left, right: bounds.right - rect.right };
      });
    });
    expect(railInsets).toHaveLength(2);
    for (const { left, right } of railInsets) {
      expect(left).toBeGreaterThan(0);
      expect(right).toBeCloseTo(left);
    }
    const changedShell = frames.filter(frame => frame.brand !== frames[0].brand || frame.bg !== frames[0].bg || frame.opacity !== 1 || frame.overflow);
    expect(changedShell.map(frame => ({ width, route: frame.route, brand: frame.brand, initialBrand: frames[0].brand, opacity: frame.opacity, overflow: frame.overflow, bg: frame.bg, initialBg: frames[0].bg }))).toEqual([]);
    const products = frames.filter((frame) => frame.cardWidth > 0);
    expect(products.length).toBeGreaterThan(2);
    expect(new Set(products.map((frame) => frame.columns)).size).toBe(1);
    expect(Math.max(...products.map((frame) => frame.cardWidth)) - Math.min(...products.map((frame) => frame.cardWidth))).toBeLessThan(1);
    if (width > 860) {
      expect(frames.filter((frame) => frame.x < frames[0].x - 1 && frame.x > frames.at(-1)!.x + 1).length).toBeGreaterThan(2);
      expect(Math.max(...frames.slice(1).map((frame, i) => Math.abs(frame.x - frames[i].x)))).toBeLessThan(80);
    }
    await recordShell(page);
    await page.getByLabel("主导航").getByRole("link", { name: "校园首页", exact: true }).click();
    const expanded = await shellFrames(page);
    const homeFrames = expanded.filter(frame => !frame.marketShell);
    expect(homeFrames.every((frame) => frame.icons.every((top, i) => Math.abs(top - homeFrames[0].icons[i]) < 1) && frame.bg === frames[0].bg && !frame.overflow)).toBe(true);
    const material = await page.locator(".today-card").evaluate((el) => {
      const style = getComputedStyle(el);
      return { image: style.backgroundImage, backdrop: style.backdropFilter, shadow: style.boxShadow, contentShadow: getComputedStyle(document.querySelector(".dashboard-feed .feed-card")!).boxShadow };
    });
    expect(material.image).toBe("none");
    expect(material.backdrop).toBe("none");
    // 右栏卡片与信息流卡片使用同一层浅阴影，不叠加渐变或毛玻璃
    expect(material.shadow).toBe(material.contentShadow);
  }
});

test("过渡中途反向沿当前位置继续，缩放、键盘与减少动态效果不会留下位移", async ({ page }) => {
  const state = await setupMarket(page);
  state.mode = "slow";
  await page.goto("community");
  await recordShell(page, true);
  await page.getByLabel("主导航").getByRole("link", { name: "二手集市", exact: true }).click();
  const frames = await shellFrames(page);
  expect(frames.some((frame) => frame.route.endsWith("/market"))).toBe(true);
  expect(frames.at(-1)!.route).toMatch(/\/community$/);
  expect(Math.max(...frames.slice(1).map((frame, i) => Math.abs(frame.x - frames[i].x)))).toBeLessThan(80);
  expect(frames.at(-1)!.x).toBe(frames[0].x);
  expect(await page.locator(".workspace").evaluate((el) => el.getAnimations().length)).toBe(0);
  await page.getByLabel("主导航").getByRole("link", { name: "二手集市", exact: true }).press("Enter");
  expect(await page.locator(".workspace").evaluate((el) => el.getAnimations().length)).toBe(0);
  expect(await page.locator(".sidebar .nav-text").first().evaluate((el) => getComputedStyle(el).transitionProperty)).toBe("none");
  await page.getByLabel("主导航").getByRole("link", { name: "食堂", exact: true }).click();
  await page.setViewportSize({ width: 820, height: 900 });
  expect(await page.locator(".workspace").evaluate((el) => getComputedStyle(el).transform)).toBe("none");
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.setViewportSize({ width: 1440, height: 1000 });
  await page.getByLabel("主导航").getByRole("link", { name: "二手集市", exact: true }).click();
  expect(await page.locator(".workspace").evaluate((el) => el.getAnimations().length)).toBe(0);
  expect(await page.locator(".sidebar .nav-text").first().evaluate((el) => getComputedStyle(el).transitionProperty)).toBe("none");
  expect(state.errors).toEqual([]);
});
