import {test,expect} from '@playwright/test';

test.beforeEach(async({page})=>{
  await page.route('**/api/**',route=>route.fulfill({json:{items:[]}}));
  await page.route('**/api/user/profile',route=>route.fulfill({json:{id:991,nickname:'布局测试',role:'user'}}));
});
test('课表在侧栏和今日概览切换布局时保持空态操作同排', async ({page}) => {
  await page.goto('schedule');
  const buttons = page.locator('.schedule-empty-hint .btn');
  await expect(buttons).toHaveCount(3);
  for (const width of [601, 860, 861, 960, 961, 1024, 1440]) {
    await page.setViewportSize({width, height: 900});
    expect(await buttons.evaluateAll(items => new Set(items.map(item => item.getBoundingClientRect().top)).size)).toBe(1);
    const summary = page.locator('.sidebar-more summary');
    expect(await summary.evaluate(el => getComputedStyle(el).fontSize === '0px')).toBe(width <= 860);
  }
});

test('原型主要页签和右栏范围恢复',async({page})=>{
  await page.goto('canteen');
  for(const name of ['食堂主页','店铺菜品','食堂排行','我的贡献'])await expect(page.getByRole('tab',{name,exact:true})).toBeVisible();
  await page.getByRole('tab',{name:'食堂排行'}).click();await expect(page).toHaveURL(/tab=ranking/);
  await page.goto('competition');
  for(const name of ['推荐','竞赛目录','我的日历','我的获奖','能力档案'])await expect(page.getByRole('tab',{name,exact:true})).toBeVisible();
  await page.goto('community');
  await expect(page.getByRole('tab',{name:'我的发布'})).toBeVisible();await expect(page.getByRole('tab',{name:'收藏'})).toBeVisible();
  await page.goto('campus');
  await expect(page.getByRole('navigation',{name:'校园服务入口'}).locator('.quick')).toHaveText([
    '校园公告','校历','校园地图','食堂','竞赛中心','教师评价','工具箱',
  ]);
  await expect(page.locator('.right-rail')).toHaveCount(0);
  await page.goto('market');await expect(page.locator('.right-rail')).toHaveCount(0);
});
test('工具箱在宽屏多列、窄屏单列，切换主题不破坏布局',async({page})=>{
  for(const width of [1920,1440,1040,600,360]){
    await page.setViewportSize({width,height:1000});await page.goto('toolbox');
    const cards=page.locator('.tool-grid').first().locator('.tool-tile');await expect(cards).toHaveCount(5);
    const points=await cards.evaluateAll(es=>es.slice(0,2).map(e=>{const r=e.getBoundingClientRect();return {x:r.x,y:r.y}}));
    // 与 App 断点一致：内容区不足 380px 时单列，其余多列
    if(width>=600)expect(Math.abs(points[0].y-points[1].y)).toBeLessThan(2);else expect(points[1].y).toBeGreaterThan(points[0].y);
    if(width<=600){
      await page.goto('./');await page.getByRole('button',{name:'打开导航'}).click();
      await page.getByRole('button',{name:'切换主题'}).click();await page.keyboard.press('Escape');await page.goto('toolbox');
    }else await page.getByRole('button',{name:'切换主题'}).click();
    await expect(page.locator('html')).toHaveAttribute('data-theme',/dark|light/);
  }
});
test('保存竞赛偏好使用服务端字段并更新回读',async({page})=>{
  let saved:Record<string,unknown>|undefined;
  await page.route('**/api/user/competition-preference',async route=>{
    if(route.request().method()==='PUT'){saved=route.request().postDataJSON();await route.fulfill({json:{message:'已保存'}})}
    else await route.fulfill({json:{goals:['ability'],preferred_roles:['developer'],direction_tags:['算法'],skill_tags:['TypeScript'],weekly_hours:5,experience_level:'beginner'}});
  });
  await page.goto('competition');await page.getByRole('button',{name:'偏好设置'}).click();
  await page.getByLabel('每周可投入小时').fill('8');await page.getByRole('button',{name:'保存',exact:true}).click();
  await expect(page.getByRole('dialog')).toHaveCount(0);
  expect(saved).toMatchObject({goals:['ability'],preferred_roles:['developer'],weekly_hours:8,direction_tags:['算法'],skill_tags:['TypeScript']});
});
