# 官网搜索收录

官网规范地址是 `https://sylulive.online`。官网代码里的收录配置见 `sylulive_site_v5/README.md` 的「搜索收录」一节。

## GitHub About

仓库首页 About 旁的齿轮里填写：

- **Description**：沈理校园（SYLUlive）是沈阳理工大学学生自主开发的非官方校园 App，提供课程表、成绩查询、GPA、考试安排、培养方案与学分、食堂评价、校园社区和竞赛组队。Student-built, unofficial campus app for Shenyang Ligong University.
- **Website**：`https://sylulive.online/`，不勾选 Use your GitHub Pages website。
- **Topics**（20 个）：

```text
sylulive sylu shenyang-ligong-university campus-app smart-campus university student timetable course-schedule gpa student-portal campus-community flutter dart golang python postgresql rag mcp android
```

许可证是 MITNC-1.0，带非商业和排除条款，不属于 OSI 开源许可，所以不加 `open-source` 标签。

## 需要在服务器和站长平台完成

1. 用 `update-sylulive-site-v5` 发布官网。发布后确认 `https://sylulive.online/robots.txt` 和 `/sitemap.xml` 返回文件本身，而不是首页。
2. 按 `nginx/sylulive-www-redirect.conf` 把 www 跳转到 `https://sylulive.online`，并执行 `nginx -t`。
3. Google Search Console：添加网域资源 `sylulive.online`，用 DNS TXT 验证，提交 `https://sylulive.online/sitemap.xml`。
4. Bing Webmaster Tools：可从 Google Search Console 导入站点，再提交同一个站点地图。
5. 百度搜索资源平台：添加 `https://sylulive.online`，按平台给的文件或 meta 标签验证，再提交站点地图。百度验证文件放进 `sylulive_site_v5/` 根目录后随官网发布。

## 公开功能页草稿

以下文案只介绍功能，不包含任何学生的课表、成绩或账号信息。确认内容后再做成页面并加入 `sitemap.xml`。

### /schedule.html 沈阳理工大学课程表

- 标题：沈阳理工大学课程表 · 沈理校园 SYLUlive
- 正文：沈理校园的课程表支持多学期和周次切换，课程按色块排在时间轴上，可以查看课程详情、在本地调课和保存课表存档，Android 还有桌面小组件。登录并完成教务绑定后显示你自己的课表。

### /grades.html 沈阳理工大学成绩查询与 GPA

- 标题：沈阳理工大学成绩查询与 GPA · 沈理校园 SYLUlive
- 正文：在沈理校园里按学期查看课程成绩、课程绩点和学期 GPA，也可以按课程筛选。考试安排支持手动维护和 JSON 导入导出。研究生教务目前支持登录与课表，成绩、考试和 GPA 尚未接入。

### /academic.html 培养方案与学分

- 标题：沈阳理工大学培养方案与学分要求 · 沈理校园 SYLUlive
- 正文：学业总览按培养方案列出各模块的学分要求和完成状态，哪些已修完、哪些还在进行中一目了然，还包括二课和体测记录。

### /canteen.html 沈阳理工大学食堂评价

- 标题：沈阳理工大学食堂评价 · 沈理校园 SYLUlive
- 正文：同学们给食堂店铺和菜品打分、写评价、上传实拍，沈理校园汇总成综合排行，帮你决定今天午饭吃什么。

### /community.html 沈理校园社区

- 标题：沈理校园社区：帖子、二手、失物招领与竞赛组队 · SYLUlive
- 正文：校园社区支持发帖、评论、关注、匿名和投票，也有二手交易和失物招领。竞赛中心收录赛事信息，可以发布组队招募、记录获奖。

### 常见问题补充

- 沈理校园是沈阳理工大学官方的吗？不是。沈理校园由学生开发和维护，不代表学校官方立场，教务安排以学校正式通知为准。
- 沈理校园在哪里下载？在 `https://sylulive.online/download.html` 下载 Android APK 或 iOS IPA，也可以在浏览器里使用 Web 端。
- 沈理校园会保存我的教务密码吗？以当前版本的隐私说明为准，见仓库 `docs/privacy-data-inventory.md`。
