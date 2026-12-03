# 学校适配与证据矩阵

2026-12-04。内置目录含 327 个入口和 315 个不同脚本。327 个入口通过 Android System WebView 离线启动冒烟，15 个入口另有合成课表结果断言。当前「暂不支持」为 0。本机自定义学校复用现有正方、强智、青果、乘方脚本，独立于内置目录计数。本人账号与 iOS 真机的本轮验收待补。[学校目录](../../apps/guga_schedule/assets/schools.json) · [许可证与版本](../../apps/guga_schedule/assets/licenses/adapter-sources.txt)

| 来源 | 固定提交 | 入口 | 不同脚本 |
| --- | --- | ---: | ---: |
| 拾光 warehouse，MIT | `a7d7dde8b8e853bae00b8488eabd5a56fe89a86e` | 310 | 299 |
| 南哪，Apache-2.0 | `03ae14ef2799089248b930d8797e72869f8f9639` | 13 | 13 |
| 沈阳理工大学本科，自有适配 | `sylu.js` | 1 | 1 |
| 遵义医科大学、河南工学院，自有适配 | `zmu.js`、`hait.js` | 2 | 2 |
| 湖北师范大学文理学院，复用拾光 `wenhua_01.js` | — | 1 | 0 |

按学校名称去重有 294 个目录名称，327 个变体中的 12 个重复引用在包内共用对应脚本，设备按目录 ID 分别执行。已逐项对照上游学校入口 URL 和脚本路径，两个固定提交的工作区均干净，两份许可逐字节一致。[上游核对](../../_codex_evidence/independent-timetable-mobile/catalog-provenance.log)

## 合成课表结果验证

| 教务与学校变体 | 目录 ID | Android System WebView 合成夹具 | 本人账号与 iOS |
| --- | --- | --- | --- |
| 正方 · 文华学院 | sg/WENHUA_01 | 根路径与 /jwglxt、个人周课表、单周、学期原始 ID、同名不同教学班、合法空表和登录失效 | 待验证 |
| 强智 · 衡阳师范学院 | sg/HYNU_01 | /jsxsd 与嵌套前缀、根路径与门户页回退、课表接口 404、学期、周次与作息、空课表和过期登录页 | 待验证 |
| 树维 · 上海师范大学 | sg/SHNU_01 | EAMS 个人参数、学期选择、TaskActivity 文本与周次位图。目录登记 CAS 跳转域和独立采集域 | 待验证 |
| URP · 内蒙古大学 | sg/IMU_01 | 学年输入、选择学期、原始 planCode、周次位图、字符串节次和节次钟点 | 待验证 |
| 青果 · 马鞍山学院 | sg/MASU_01 | DOM 行序、跨节、11 节作息、同源 iframe、部分解析。另在咕嘎正常入口走到预览与磁盘提交 | 待验证 |
| 南哪 · 南京大学本科生教务 | nju/0 | 课程号、URI 编码、连续节次、学期名。表格结构改变时阻止将解析失败当成空表 | 待验证 |
| 强智 · 菏泽学院 | sg/HZU | 夏季模板只覆盖基础作息的第 5–8 节。验证学期、课程、日期边界、基础钟点和夏季钟点。 | 待验证 |
| 南哪 · 南京大学研究生选课 | nju/3 | 从已选课程 JSON 页提取课程号、周次、连续节次，解开嵌套课程数组。验证登录页拒绝导入。 | 待验证 |
| 南哪 · 上海交通大学研究生选课 | nju/6 | 用该校独立 Android 脚本执行上述 JSON 页正反例。 | 待验证 |
| 树维 · 成都信息工程大学旧教务 | sg/CUIT_02 | 挂起入口响应时草稿保持待采集。放行后解析含裸键、单引号与尾逗号的学期数据，核对课程、选择的学期和 12 节作息。 | 待验证 |
| 福信智慧教务 · 福建信息职业技术学院 | sg/FJPIT_01 | 从未登录进入等待，在同一页提供合成登录状态后自动继续，合并两周排课并核对开学日与作息。独立用例覆盖五分钟登录期限。 | 待验证 |
| 乘方 · 遵义医科大学 | zmu/undergraduate | 新版 week.page 学期默认值、businessHours 作息、逐周场地拆分、教师职称清理、由课次日期推算开学周一；旧版 getXsgrbkList 学期、getKbRq 全学期课次合并周次、第 1 周日期行；两条线都无学期时报登录失效。 | 待验证 |
| 青果 · 河南工学院 | hait/undergraduate | /hngxyjw 和另一合成上下文、学期列表、内部学号、GBK 课表网格单周、教学日历第 1 周日期作为开学日默认值。 | 待验证 |
| 正方 · 湖北师范大学文理学院 | hbnuwl/undergraduate | 与文华学院共用 wenhua_01.js，沿用上面的正方夹具；入口为 IP 加端口的 HTTP 地址，Android 与 iOS 按精确主机放行明文。 | 待验证 |
| 正方 · 沈阳理工大学本科 | sylu/undergraduate | 根路径 POST、页面学年默认值、第二及短学期、单双周、连节、同班多个教室、12 节共享作息、第一周日期、合法空表、登录失效及异常响应。 | 待验证 |

## 静态审计与桥接

`node apps/guga_schedule/tool/audit_adapters.cjs` 解析包内 JS，检查每个脚本与实际桥接包装的组合语法。审计记录上游路径、四个桥接对象与别名、方法、自由标识符、显式 window 属性及计算属性。方法统计覆盖属性调用、解构与字符串分派，同一个入口调用同一方法只计一次。[逐入口 TSV](adapter-audit.tsv) · [审计代码](../../apps/guga_schedule/tool/audit_adapters.cjs)

`notifyTaskCompletion`（314）, `saveComboSchedule`（8）, `saveCourseConfig`（260）, `saveImportedCourses`（314）, `savePresetTimeSlots`（301）, `showAlert`（261）, `showPrompt`（83）, `showSingleSelection`（252）, `showToast`（312）。

| 使用方式 | 本机处理 |
| --- | --- |
| 弹窗、校验、单选 | 原按钮、默认值与命名验证器。无效输入显示错误并保留输入，公告取消返回 false，输入及单选取消返回 null。旧 AndroidBridge 系列名称指向同一套草稿接口。 |
| 课程、作息、学期 | 支持多批课程、节次与自定义钟点。组合作息必须先成功保存基础作息，再按闭日期区间叠加模板，缺失节次继承基础作息。预览确认后一次写入。 |
| 提示与任务结束 | 26 份脚本补齐内层异步入口、定时器或 DOM 就绪回调的返回。进度提示保留在采集页，完成后的草稿才进入预览。福信智慧教务保留五分钟登录等待，登录后恢复取数时限。 |
| 页面全局与依赖 | 使用系统 DOM、Fetch、XHR、Web Storage、编码、日期与同源 frame。jQuery、mini、BH_UTILS、WIS_EMAP_SERV 等由对应学校页面按脚本条件提供。可见性与函数接收者保持在页面上下文。 |
| 南哪 | 采用固定目录引用的 Android 解析文件，处理 URI 编码、嵌套 JSON、目标页和已登记预备动作。学校作息、开学日和周数进入同一草稿。 |
| 网络与脚本来源 | 登录与采集按各入口的协议、主机与端口校验。自定义入口可经确认记住 HTTPS 认证域，采集仍限于教务网址原域。适配器从应用包本地读取，13 份树维学期数据通过字面量解析器读取，大连海事的节次表达式按数字运算解析。静态检查会报出直接执行网页数据或丢弃已知异步入口的调用。每次采集的调试输出留在局部静默 console。 |

补充回归用挂起的接口响应区分启动与完成，覆盖云南财经大学选择学期后取消、成都信息工程大学延迟取数、福信智慧教务等待登录与恢复。[首次失败](../../_codex_evidence/independent-timetable-mobile/catalog-async-red.log) · [回归结果](../../_codex_evidence/independent-timetable-mobile/catalog-async-green.log)

## 逐入口 Android 冒烟

Android API 37 x86_64 模拟器，系统 WebView `145.0.7632.218`。测试为每个 ID 创建新 WebView，加载内存生成的未登录页，禁用外网并拦截导航，用本地 401 响应驱动 Fetch。导航请求核对目标来源，本人登录等待作为独立观测项。每行均断言宿主返回启动成功、已进入该入口的脚本体、到达首个交互或可识别结果，并检查 JS 错误和未处理的 Promise 拒绝。遇到交互时本轮冒烟在首个问题处结束。15 个合成验证入口另用可回答问题的夹具走到结果断言。[原生测试](../../apps/guga_schedule/android/app/src/androidTest/kotlin/app/guga/schedule/SchoolCaptureTest.kt) · [设备日志](../../_codex_evidence/guga-ui-parity/webview.log) · [逐入口原始输出](../../_codex_evidence/guga-ui-parity/webview-smoke.tsv)

2026-12-04 在 Android API 35 x86_64、系统 WebView `124.0.6367.219` 下覆盖安装并重跑，`SchoolCaptureTest` 全类 22 项通过。327 个入口的首个观测为提示交互 alert 226 个、提示交互 input 4 个、提示交互 select 6 个、未登录或未进入课表 85 个、离线教务请求失败 3 个、等待本人登录 1 个、请求打开学校目标页 2 个。所有入口均使用合成页面。搜索页对「暂不支持」入口显示原因并禁用采集。

| 目录 ID | 学校入口 | 包内脚本 | Android 冒烟观测 | 搜索状态 |
| --- | --- | --- | --- | --- |
| `sylu/undergraduate` | 沈阳理工大学本科教务 | [sylu.js](../../apps/guga_schedule/assets/adapters/sylu.js) | 通过 · 提示交互 input | 已合成验证 |
| `zmu/undergraduate` | 遵义医科大学乘方教务 | [zmu.js](../../apps/guga_schedule/assets/adapters/zmu.js) | 通过 · 提示交互 alert | 已合成验证 |
| `hait/undergraduate` | 河南工学院青果教务 | [hait.js](../../apps/guga_schedule/assets/adapters/hait.js) | 通过 · 提示交互 alert | 已合成验证 |
| `hbnuwl/undergraduate` | 湖北师范大学文理学院正方教务 | [wenhua_01.js](../../apps/guga_schedule/assets/adapters/wenhua_01.js) | 通过 · 未登录或未进入课表 · 导入失败: 课表页请求失败: 401 | 已合成验证 |
| `sg/BBGU_01` | 北部湾大学教务系统 | [sg-bbgu--bbgu.js](../../apps/guga_schedule/assets/adapters/sg-bbgu--bbgu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/BUPT_01` | 北京邮电大学本科教务 | [sg-bupt--bupt_01.js](../../apps/guga_schedule/assets/adapters/sg-bupt--bupt_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CQU` | 重庆大学教务 | [sg-cqu--cqu.js](../../apps/guga_schedule/assets/adapters/sg-cqu--cqu.js) | 通过 · 未登录或未进入课表 · 未检测到登录状态 | 有适配脚本·待实测 |
| `sg/CQJTU` | 重庆交通大学教务 | [sg-cqjtu--cqjtu.js](../../apps/guga_schedule/assets/adapters/sg-cqjtu--cqjtu.js) | 通过 · 未登录或未进入课表 · 尚未登录，请先登录！ | 有适配脚本·待实测 |
| `sg/CQCST_01` | 重庆城市科技学院强智适配 | [sg-cqcst--cqcst_01.js](../../apps/guga_schedule/assets/adapters/sg-cqcst--cqcst_01.js) | 通过 · 未登录或未进入课表 · 没找到课表！请确保您当前在“学期理论课表”页面。 | 有适配脚本·待实测 |
| `sg/CQUT` | 重庆理工大学教务 | [sg-cqut--cqut_01.js](../../apps/guga_schedule/assets/adapters/sg-cqut--cqut_01.js) | 通过 · 未登录或未进入课表 · 导入未完成：登录状态已失效，请重新登录后重试。 | 有适配脚本·待实测 |
| `sg/CQUST_01` | 重庆科技大学本科教务 (WebVPN/推荐) | [sg-cqust--cqust_01.js](../../apps/guga_schedule/assets/adapters/sg-cqust--cqust_01.js) | 通过 · 未登录或未进入课表 · 导入失败: 请先登录并进入教务系统页面 | 有适配脚本·待实测 |
| `sg/CQUST_02` | 重庆科技大学本科教务 (IPv6) | [sg-cqust--cqust_01.js](../../apps/guga_schedule/assets/adapters/sg-cqust--cqust_01.js) | 通过 · 未登录或未进入课表 · 导入失败: 请求接口异常: 401  | 有适配脚本·待实测 |
| `sg/CQUST_03` | 重庆科技大学本科教务 (IPv4/校园网) | [sg-cqust--cqust_01.js](../../apps/guga_schedule/assets/adapters/sg-cqust--cqust_01.js) | 通过 · 未登录或未进入课表 · 导入失败: 请求接口异常: 401  | 有适配脚本·待实测 |
| `sg/CQTBI_01` | 重庆工商职业学院教务系统 | [sg-cqtbi--cqtbi.js](../../apps/guga_schedule/assets/adapters/sg-cqtbi--cqtbi.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CUST_01` | 长春理工大学融合课表（朝阳校区·本科） | [sg-cust--cust_chaoyang.js](../../apps/guga_schedule/assets/adapters/sg-cust--cust_chaoyang.js) | 通过 · 请求打开学校目标页 | 有适配脚本·待实测 |
| `sg/CUST_02` | 长春理工大学融合课表（朝阳校区·研究生） | [sg-cust--cust_chaoyang.js](../../apps/guga_schedule/assets/adapters/sg-cust--cust_chaoyang.js) | 通过 · 请求打开学校目标页 | 有适配脚本·待实测 |
| `sg/CUIT_01` | 成都信息工程大学本科实践教学平台 | [sg-cuit--cuit_bk_new.js](../../apps/guga_schedule/assets/adapters/sg-cuit--cuit_bk_new.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CUIT_02` | 成都信息工程大学教务管理系统 | [sg-cuit--cuit_bk_old.js](../../apps/guga_schedule/assets/adapters/sg-cuit--cuit_bk_old.js) | 通过 · 未登录或未进入课表 · 导入失败: 请求失败: 401 | 已合成验证 |
| `sg/CDUTCM_01` | 成都中医药大学教务 | [sg-cdutcm--cdutcm_01.js](../../apps/guga_schedule/assets/adapters/sg-cdutcm--cdutcm_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SHZQ_01` | 上海中侨职业技术大学教务系统 | [sg-shzq--shzq.js](../../apps/guga_schedule/assets/adapters/sg-shzq--shzq.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SANYEDU` | 湖南三一工业职业技术学院教务系统 | [sg-sanyedu--sany.js](../../apps/guga_schedule/assets/adapters/sg-sanyedu--sany.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HNZY_01` | 河南职业技术学院课表 | [sg-hnzy--hnzy.js](../../apps/guga_schedule/assets/adapters/sg-hnzy--hnzy.js) | 通过 · 未登录或未进入课表 · 获取学年学期失败：请先登录学校教务后重试 | 有适配脚本·待实测 |
| `sg/JYVTC_01` | 济源职业技术学院教务系统 | [sg-jyvtc--jyvtc.js](../../apps/guga_schedule/assets/adapters/sg-jyvtc--jyvtc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/YNUFE_01` | 云南财经大学本科教务系统 | [sg-ynufe--ynufe.js](../../apps/guga_schedule/assets/adapters/sg-ynufe--ynufe.js) | 通过 · 未登录或未进入课表 · 未获取到学期列表，请检查登录状态。 | 有适配脚本·待实测 |
| `sg/KUST_01` | 昆明理工大学（呈贡校区） | [sg-kust--kust.js](../../apps/guga_schedule/assets/adapters/sg-kust--kust.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/KUST_02` | 昆明理工大学（迎新校区） | [sg-kust--kust.js](../../apps/guga_schedule/assets/adapters/sg-kust--kust.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HNSF_01` | 河南师范大学适配教务 | [sg-hnsf--hnsf_01.js](../../apps/guga_schedule/assets/adapters/sg-hnsf--hnsf_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HNSF_02` | 河南师范大学适配教务 | [sg-hnsf--hnsf_02.js](../../apps/guga_schedule/assets/adapters/sg-hnsf--hnsf_02.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HIST_01` | 河南科技学院适配教务 | [sg-hist--hist_01.js](../../apps/guga_schedule/assets/adapters/sg-hist--hist_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HNNU_01` | 淮南师范学院库表图门户 | [sg-hnnu--hnnu_01.js](../../apps/guga_schedule/assets/adapters/sg-hnnu--hnnu_01.js) | 通过 · 未登录或未进入课表 · 请先登录教务系统后再导入课程！ | 有适配脚本·待实测 |
| `sg/TARU_01` | 塔里木大学正方教务 | [sg-taru--taru_01.js](../../apps/guga_schedule/assets/adapters/sg-taru--taru_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/MASU_01` | 马鞍山学院教务系统 | [masu.js](../../apps/guga_schedule/assets/adapters/masu.js) | 通过 · 提示交互 alert | 已合成验证 |
| `sg/MMPT` | 茂名职业技术学院课表 | [sg-mmpt--mmpt.js](../../apps/guga_schedule/assets/adapters/sg-mmpt--mmpt.js) | 通过 · 提示交互 select | 有适配脚本·待实测 |
| `sg/MYSY` | 绵阳师范学院教务系统 | [sg-mysy--mysy.js](../../apps/guga_schedule/assets/adapters/sg-mysy--mysy.js) | 通过 · 未登录或未进入课表 · 未找到课表，请先打开“学期理论课表”并确认已加载 | 有适配脚本·待实测 |
| `sg/MKU_01` | 闽南科技学院教务系统 | [sg-mku--mku.js](../../apps/guga_schedule/assets/adapters/sg-mku--mku.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SWJTU_01` | 西南交通大学扬华学堂 | [sg-swjtu--swjtu_yhxt.js](../../apps/guga_schedule/assets/adapters/sg-swjtu--swjtu_yhxt.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SXGCXY_01` | 山西工程职业学院超星教务适配 | [sg-sxgcxy--sxgcxy_01.js](../../apps/guga_schedule/assets/adapters/sg-sxgcxy--sxgcxy_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XAWL_01` | 西安文理学院正方教务 | [sg-xawl--xawl_01.js](../../apps/guga_schedule/assets/adapters/sg-xawl--xawl_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HNVCC_01` | 湖南商务职业技术学院强智适配 | [sg-hnvcc--hnvcc_01.js](../../apps/guga_schedule/assets/adapters/sg-hnvcc--hnvcc_01.js) | 通过 · 提示交互 input | 有适配脚本·待实测 |
| `sg/HNPTC_01` | 湘邮教学管理平台 | [sg-hnptc--hnptc_01.js](../../apps/guga_schedule/assets/adapters/sg-hnptc--hnptc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/IMUT_01` | 内蒙古工业大学教务处适配 | [sg-imut--imut_01.js](../../apps/guga_schedule/assets/adapters/sg-imut--imut_01.js) | 通过 · 未登录或未进入课表 · 获取学生信息失败，请重试！ | 有适配脚本·待实测 |
| `sg/KSU_01` | 喀什大学正方教务 | [sg-ksu--ksu_01.js](../../apps/guga_schedule/assets/adapters/sg-ksu--ksu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/WHCB_1` | 武汉船舶职业技术学院 | [sg-whcb--whcb.js](../../apps/guga_schedule/assets/adapters/sg-whcb--whcb.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CTGU` | 三峡大学教务 | [sg-ctgu--ctgu.js](../../apps/guga_schedule/assets/adapters/sg-ctgu--ctgu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/JXUST` | 江西理工大学强智教务 | [sg-jxust--jxust.js](../../apps/guga_schedule/assets/adapters/sg-jxust--jxust.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GZST` | 广州松田职业学院教务 | [sg-gzst--gzst.js](../../apps/guga_schedule/assets/adapters/sg-gzst--gzst.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GZIST_01` | 广州理工学院（统一身份认证） | [sg-gzist--gzist_01.js](../../apps/guga_schedule/assets/adapters/sg-gzist--gzist_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GZIST_02` | 广州理工学院（WebVPN 校外） | [sg-gzist--gzist_01.js](../../apps/guga_schedule/assets/adapters/sg-gzist--gzist_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/FJCPC` | 福建船政交通职业学院教务 | [sg-fjcpc--fjcpc.js](../../apps/guga_schedule/assets/adapters/sg-fjcpc--fjcpc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/FAFU_01` | 福建农林大学教务系统 | [sg-fafu--fafu.js](../../apps/guga_schedule/assets/adapters/sg-fafu--fafu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/FJPIT_01` | 福建信息职业技术学院 | [sg-fjpit--fjpit_01.js](../../apps/guga_schedule/assets/adapters/sg-fjpit--fjpit_01.js) | 通过 · 等待本人登录 | 已合成验证 |
| `sg/FVTI_01` | 福州职业技术大学 | [sg-fvti--fvti_01.js](../../apps/guga_schedule/assets/adapters/sg-fvti--fvti_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/FZACC_01` | 福州英华职业学院 | [sg-fzacc--fzacc_01.js](../../apps/guga_schedule/assets/adapters/sg-fzacc--fzacc_01.js) | 通过 · 未登录或未进入课表 · 请先在教务系统完成登录，再点击"执行导入" | 有适配脚本·待实测 |
| `sg/FOSU_01` | 佛山大学强智教务系统 | [sg-fosu--fosu_01.js](../../apps/guga_schedule/assets/adapters/sg-fosu--fosu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SDDFVC` | 山东药品食品职业学院教务 | [sg-sddfvc--sddfvc.js](../../apps/guga_schedule/assets/adapters/sg-sddfvc--sddfvc.js) | 通过 · 未登录或未进入课表 · 未检测到登录 Token，请确保在课表页面运行 | 有适配脚本·待实测 |
| `sg/SDLIVC` | 山东轻工职业学院教务 | [sg-sdlivc--sdlivc.js](../../apps/guga_schedule/assets/adapters/sg-sdlivc--sdlivc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CQCIVC` | 重庆化工职业学院正方教务 | [sg-cqcivc--cqcivc.js](../../apps/guga_schedule/assets/adapters/sg-cqcivc--cqcivc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NEU_1` | 东北大学金智教育教务适配 | [sg-neu--neu.js](../../apps/guga_schedule/assets/adapters/sg-neu--neu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NEU_2` | 东北大学研究生金智教育教务适配 | [sg-neu--neuyjs.js](../../apps/guga_schedule/assets/adapters/sg-neu--neuyjs.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NJNU` | 南京师范大学金智教务 | [sg-njnu--njnu.js](../../apps/guga_schedule/assets/adapters/sg-njnu--njnu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NJUPT_01` | 南京邮电大学正方教务 | [sg-njupt--njupt_01.js](../../apps/guga_schedule/assets/adapters/sg-njupt--njupt_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NUAA_01` | 南京航空航天大学树维教务 | [sg-nuaa--nuaa_01.js](../../apps/guga_schedule/assets/adapters/sg-nuaa--nuaa_01.js) | 通过 · 未登录或未进入课表 · 网络请求失败: 401 | 有适配脚本·待实测 |
| `sg/USC_01` | 南华大学强智教务 | [sg-usc--usc_01.js](../../apps/guga_schedule/assets/adapters/sg-usc--usc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XMCU_01` | 厦门城市职业学院青果教务 | [sg-xmcu--xmcu_01.js](../../apps/guga_schedule/assets/adapters/sg-xmcu--xmcu_01.js) | 通过 · 未登录或未进入课表 · 请先登录教务系统再进行导入 | 有适配脚本·待实测 |
| `sg/XZIT_01` | 徐州工程学院教务系统 | [sg-xzit--xzit_01.js](../../apps/guga_schedule/assets/adapters/sg-xzit--xzit_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HBLGXY_01` | 淮北理工学院强智适配 | [sg-hblgxy--hblgxy_01.js](../../apps/guga_schedule/assets/adapters/sg-hblgxy--hblgxy_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XJIE_01` | 新疆工程学院强智适配 | [sg-xjie--xjie_01.js](../../apps/guga_schedule/assets/adapters/sg-xjie--xjie_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDPU_01` | 广东药科大学正方教务 | [sg-gdpu--gdpu_01.js](../../apps/guga_schedule/assets/adapters/sg-gdpu--gdpu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDUT_01` | 广东工业大学教务 | [sg-gdut--gdut.js](../../apps/guga_schedule/assets/adapters/sg-gdut--gdut.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HNUST_01` | 湖南科技大学适配教务 | [sg-hnust--hnust_01.js](../../apps/guga_schedule/assets/adapters/sg-hnust--hnust_01.js) | 通过 · 未登录或未进入课表 · 导入发生异常: 请求成功但未找到课表表格，请确认教务系统状态。 | 有适配脚本·待实测 |
| `sg/HUSE` | 湖南科技学院 | [sg-huse--huse.js](../../apps/guga_schedule/assets/adapters/sg-huse--huse.js) | 通过 · 未登录或未进入课表 · 导入失败：未找到课表格元素（#timetable），请确认教务系统页面已正常加载。 | 有适配脚本·待实测 |
| `sg/HUST_01` | 华中科技大学 HUB 系统 | [sg-hust--hust.js](../../apps/guga_schedule/assets/adapters/sg-hust--hust.js) | 通过 · 提示交互 select | 有适配脚本·待实测 |
| `sg/JSNU_01` | 江苏师范大学适配教务 | [sg-jsnu--jsnu_01.js](../../apps/guga_schedule/assets/adapters/sg-jsnu--jsnu_01.js) | 通过 · 未登录或未进入课表 · 导入发生异常: 请求成功但未找到课表表格，请确认教务系统状态。 | 有适配脚本·待实测 |
| `sg/JXFU_01` | 江西飞行学院适配教务 | [sg-jxfu--jxfu_01.js](../../apps/guga_schedule/assets/adapters/sg-jxfu--jxfu_01.js) | 通过 · 未登录或未进入课表 · 导入发生异常: 无法在页面中找到学期选项(xnxqdm)，请确认教务系统是否正常。 | 有适配脚本·待实测 |
| `sg/NEAU_01` | 东北农业大学适配教务 | [sg-neau--neau_01.js](../../apps/guga_schedule/assets/adapters/sg-neau--neau_01.js) | 通过 · 未登录或未进入课表 · 导入发生异常: 接口请求失败，状态码: 401 | 有适配脚本·待实测 |
| `sg/SUDA_01` | 苏州大学教务系统 | [sg-suda--suda.js](../../apps/guga_schedule/assets/adapters/sg-suda--suda.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CQRK_01` | 重庆人文科技学院强智适配 | [sg-cqrk--cqrk_01.js](../../apps/guga_schedule/assets/adapters/sg-cqrk--cqrk_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/WBU_02` | 武汉商学院-校园网访问 | [sg-wbu--wbu_02.js](../../apps/guga_schedule/assets/adapters/sg-wbu--wbu_02.js) | 通过 · 未登录或未进入课表 · 未找到课表页面，请手动打开“我的课表”后重试 | 有适配脚本·待实测 |
| `sg/WBU_03` | 武汉商学院-WebVPN访问 | [sg-wbu--wbu_02.js](../../apps/guga_schedule/assets/adapters/sg-wbu--wbu_02.js) | 通过 · 未登录或未进入课表 · 未找到课表页面，请手动打开“我的课表”后重试 | 有适配脚本·待实测 |
| `sg/NENU_01` | 东北师范大学适配教务 | [sg-nenu--nenu_01.js](../../apps/guga_schedule/assets/adapters/sg-nenu--nenu_01.js) | 通过 · 未登录或未进入课表 · 异常: 未找到学期列表。 | 有适配脚本·待实测 |
| `sg/HAUT_01` | 河南工业大学正方教务 | [sg-haut--haut_01.js](../../apps/guga_schedule/assets/adapters/sg-haut--haut_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/AHSZU_01` | 宿州学院青果教务 | [sg-ahszu--ahszu_01.js](../../apps/guga_schedule/assets/adapters/sg-ahszu--ahszu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XAUT_01` | 西安理工大学适配教务 | [sg-xaut--xaut_01.js](../../apps/guga_schedule/assets/adapters/sg-xaut--xaut_01.js) | 通过 · 未登录或未进入课表 · 导入发生异常: 请求成功但未找到课表表格，请确认教务系统状态。 | 有适配脚本·待实测 |
| `sg/HUAT` | 湖北汽车工业学院 | [sg-huat--huat.js](../../apps/guga_schedule/assets/adapters/sg-huat--huat.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CUP_01` | 中国石油大学(北京)本科教务系统 | [sg-cup--cup_01.js](../../apps/guga_schedule/assets/adapters/sg-cup--cup_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CUP_02` | 中国石油大学(北京)研究生教务系统 | [sg-cup--cup_02.js](../../apps/guga_schedule/assets/adapters/sg-cup--cup_02.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ZHKU_00` | 强智教务 - 学期理论课表 | [sg-zhku--zhku_lc6464.js](../../apps/guga_schedule/assets/adapters/sg-zhku--zhku_lc6464.js) | 通过 · 未登录或未进入课表 · 导入失败：获取学期理论课表失败：HTTP 401 | 有适配脚本·待实测 |
| `sg/GXDLXY_01` | 广西电力职业技术学院强智教务 | [sg-gxdlxy--gxdlxy_01.js](../../apps/guga_schedule/assets/adapters/sg-gxdlxy--gxdlxy_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/YU_01` | 长江大学教务系统适配 | [sg-yangtzeu--yu.js](../../apps/guga_schedule/assets/adapters/sg-yangtzeu--yu.js) | 通过 · 未登录或未进入课表 · 导入失败：网络请求失败: 401 | 有适配脚本·待实测 |
| `sg/CAPU` | 成都航空职业技术大学金智新教务 | [sg-capu--capadap.js](../../apps/guga_schedule/assets/adapters/sg-capu--capadap.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GSMC_01` | 甘肃医学院正方教务 | [sg-gsmc--gsmc_01.js](../../apps/guga_schedule/assets/adapters/sg-gsmc--gsmc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/TCU_01` | 天津城建大学URP教务 | [sg-tcu--tcu_01.js](../../apps/guga_schedule/assets/adapters/sg-tcu--tcu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/TUST_01` | 天津科技大学URP教务 | [sg-tust--tust_01.js](../../apps/guga_schedule/assets/adapters/sg-tust--tust_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SCUT_01` | 华南理工大学webvpn适配教务 | [sg-scut--scut_01.js](../../apps/guga_schedule/assets/adapters/sg-scut--scut_01.js) | 通过 · 未登录或未进入课表 · 导入异常: 网络请求失败，状态码：0 | 有适配脚本·待实测 |
| `sg/SCUT_02` | 华南理工大学内网适配教务 | [sg-scut--scut_01.js](../../apps/guga_schedule/assets/adapters/sg-scut--scut_01.js) | 通过 · 未登录或未进入课表 · 导入异常: 网络请求失败，状态码：0 | 有适配脚本·待实测 |
| `sg/HYNU_01` | 衡阳师范学院强智适配 | [hynu_01.js](../../apps/guga_schedule/assets/adapters/hynu_01.js) | 通过 · 提示交互 alert | 已合成验证 |
| `sg/JNU_01` | 暨南大学金智教务系统 | [sg-jnu--jnu_01.js](../../apps/guga_schedule/assets/adapters/sg-jnu--jnu_01.js) | 通过 · 未登录或未进入课表 · 未知错误 | 有适配脚本·待实测 |
| `sg/HQU` | 华侨大学教务 | [sg-hqu--hquadap.js](../../apps/guga_schedule/assets/adapters/sg-hqu--hquadap.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/UJN_01` | 济南大学教务系统 | [sg-ujn--school.js](../../apps/guga_schedule/assets/adapters/sg-ujn--school.js) | 通过 · 提示交互 select | 有适配脚本·待实测 |
| `sg/JNMC_01` | 济宁医学院教务 | [sg-jnmc--jnmc.js](../../apps/guga_schedule/assets/adapters/sg-jnmc--jnmc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HBGUHX` | 河北地质大学华信学院强智教务 | [sg-hbguhx--hbguhx_01.js](../../apps/guga_schedule/assets/adapters/sg-hbguhx--hbguhx_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/YXHMC` | 成都银杏酒店管理学院教务 | [sg-yxhmc--yxhmc.js](../../apps/guga_schedule/assets/adapters/sg-yxhmc--yxhmc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HNIU_01` | 湖南信息职业技术学院强智适配 | [sg-hniu--hniu_01.js](../../apps/guga_schedule/assets/adapters/sg-hniu--hniu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HUEL_01` | 河南财经政法大学 | [sg-huel--huel_01.js](../../apps/guga_schedule/assets/adapters/sg-huel--huel_01.js) | 通过 · 未登录或未进入课表 · 导入失败: 请求失败: 401 | 有适配脚本·待实测 |
| `sg/GLMU_01` | 桂林医科大学教务 | [sg-glmu--glmu.js](../../apps/guga_schedule/assets/adapters/sg-glmu--glmu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GXMU_01` | 广西医科大学智慧教务系统 | [sg-gxmu--gxmu.js](../../apps/guga_schedule/assets/adapters/sg-gxmu--gxmu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NJFU_01` | 南京林业大学 | [sg-njfu--njfu_01.js](../../apps/guga_schedule/assets/adapters/sg-njfu--njfu_01.js) | 通过 · 未登录或未进入课表 · 导入失败: 未获取到课表表格，请确认当前账号已登录教务系统。 | 有适配脚本·待实测 |
| `sg/GUIT_01` | 桂林信息科技学院 | [sg-guit--guit_01.js](../../apps/guga_schedule/assets/adapters/sg-guit--guit_01.js) | 通过 · 未登录或未进入课表 · 导入失败: 接口 /Admin_Areas/StInfo/studentInfo 请求失败，HTTP 401 | 有适配脚本·待实测 |
| `sg/DLMU_01` | 大连海事大学教务 | [sg-dlmu--dlmu_01.js](../../apps/guga_schedule/assets/adapters/sg-dlmu--dlmu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HIIT_01` | 河南信息科技学院 | [sg-hiit--hiit_01.js](../../apps/guga_schedule/assets/adapters/sg-hiit--hiit_01.js) | 通过 · 未登录或未进入课表 · 导入失败：请求失败（401）：http://39.164.230.243:91/eams/courseTableForStd.action?&sf_request_type=ajax | 有适配脚本·待实测 |
| `sg/NEUQ` | 东北大学秦皇岛分校树维教务 | [sg-neuq--neuq.js](../../apps/guga_schedule/assets/adapters/sg-neuq--neuq.js) | 通过 · 未登录或未进入课表 · 自动探测失败，请检查教务连接 | 有适配脚本·待实测 |
| `sg/UJS_01` | 江苏大学教务系统 | [sg-ujs--ujs_zhengfang_v9.0.js](../../apps/guga_schedule/assets/adapters/sg-ujs--ujs_zhengfang_v9.0.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/UJS_02` | 江苏大学研究生管理系统 | [sg-ujs--ujs_yjs_v1.0.js](../../apps/guga_schedule/assets/adapters/sg-ujs--ujs_yjs_v1.0.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CQUET_01` | 强智 | [sg-cquet--cquet_01.js](../../apps/guga_schedule/assets/adapters/sg-cquet--cquet_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/YIBINU_01` | 宜宾学院教务系统适配 | [sg-yibinu--yibinu_01.js](../../apps/guga_schedule/assets/adapters/sg-yibinu--yibinu_01.js) | 通过 · 未登录或未进入课表 · 请确保已登录智慧校园！ | 有适配脚本·待实测 |
| `sg/DLU_01` | 大连大学教务系统 | [sg-dlu--dlu.js](../../apps/guga_schedule/assets/adapters/sg-dlu--dlu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/DLNU_01` | 大连民族大学教务系统 | [sg-dlnu--dlnu.js](../../apps/guga_schedule/assets/adapters/sg-dlnu--dlnu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/DJTU_01` | 大连交通大学综合教务 | [sg-djtu--djtu_01.js](../../apps/guga_schedule/assets/adapters/sg-djtu--djtu_01.js) | 通过 · 未登录或未进入课表 · 导入失败：请先登录并打开本学期课表 | 有适配脚本·待实测 |
| `sg/HBMU_01` | 湖北医药学院教务 | [sg-hbmu--hbmu.js](../../apps/guga_schedule/assets/adapters/sg-hbmu--hbmu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HBMZU` | 湖北民族大学教务系统 | [sg-hbmzu--hbmzu.js](../../apps/guga_schedule/assets/adapters/sg-hbmzu--hbmzu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HBUAS_01` | 湖北文理学院超星教务适配 | [sg-hbuas--hbuas_01.js](../../apps/guga_schedule/assets/adapters/sg-hbuas--hbuas_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/TONGJI_01` | 同济大学 1 系统 | [sg-tongji--tongji_01.js](../../apps/guga_schedule/assets/adapters/sg-tongji--tongji_01.js) | 通过 · 未登录或未进入课表 · 错误: 请先登录 | 有适配脚本·待实测 |
| `sg/SDNU` | 山东师范大学教务系统 | [sg-sdnu--sdnu.js](../../apps/guga_schedule/assets/adapters/sg-sdnu--sdnu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CUPK_01` | 中国石油大学(北京)克拉玛依校区本科教务系统 | [sg-cupk--cupk_01.js](../../apps/guga_schedule/assets/adapters/sg-cupk--cupk_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NBUT_01` | 宁波工程学院教务系统适配 | [sg-nbut--nbut.js](../../apps/guga_schedule/assets/adapters/sg-nbut--nbut.js) | 通过 · 未登录或未进入课表 · 请登录后打开个人课表，再次采集 | 有适配脚本·待实测 |
| `sg/HUAYU_01` | 山东华宇工学院正方教务 | [sg-huayu--huayu.js](../../apps/guga_schedule/assets/adapters/sg-huayu--huayu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/TSU_01` | 泰山学院青果教务 | [sg-tsu--tsu_01.js](../../apps/guga_schedule/assets/adapters/sg-tsu--tsu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDIPU_01` | 广东轻工职业技术大学教务 | [sg-gdipu--gdipu.js](../../apps/guga_schedule/assets/adapters/sg-gdipu--gdipu.js) | 通过 · 提示交互 input | 有适配脚本·待实测 |
| `sg/SCUEC` | 中南民族大学教务系统 | [sg-scuec--scuec.js](../../apps/guga_schedule/assets/adapters/sg-scuec--scuec.js) | 通过 · 未登录或未进入课表 · 请先在教务系统打开课程表页面！ | 有适配脚本·待实测 |
| `sg/UZZ_01` | 枣庄学院正方教务 | [sg-uzz--uzz_01.js](../../apps/guga_schedule/assets/adapters/sg-uzz--uzz_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CMC_01` | 成都医学院教务 | [sg-cmc--cmc_01.js](../../apps/guga_schedule/assets/adapters/sg-cmc--cmc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SDIPCT` | 山东石油化工学院教务 | [sg-sdipct--sdipct.js](../../apps/guga_schedule/assets/adapters/sg-sdipct--sdipct.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDUST` | 广东科技学院正方教务 | [sg-gdust--gdust.js](../../apps/guga_schedule/assets/adapters/sg-gdust--gdust.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/UPC` | 中国石油大学(华东)教务适配 | [sg-upc--upc.js](../../apps/guga_schedule/assets/adapters/sg-upc--upc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/UPC_GRAD` | 中国石油大学(华东)研究生综合管理系统 | [sg-upc--upc_graduate.js](../../apps/guga_schedule/assets/adapters/sg-upc--upc_graduate.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/TJAU` | 天津农学院树维教务 | [sg-tjau--tjau.js](../../apps/guga_schedule/assets/adapters/sg-tjau--tjau.js) | 通过 · 未登录或未进入课表 · 网络请求失败: 401 | 有适配脚本·待实测 |
| `sg/CCIT` | 长春工程学院强智教务 | [sg-ccit--ccit.js](../../apps/guga_schedule/assets/adapters/sg-ccit--ccit.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/IMNC_01` | 通过 WebVPN 登录 | [sg-imnc--imnc_01.js](../../apps/guga_schedule/assets/adapters/sg-imnc--imnc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/IMNC_02` | 已连接校园网？ | [sg-imnc--imnc_01.js](../../apps/guga_schedule/assets/adapters/sg-imnc--imnc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NCUT_01` | 北方工业大学-教务系统 | [sg-ncut--ncut_01.js](../../apps/guga_schedule/assets/adapters/sg-ncut--ncut_01.js) | 通过 · 未登录或未进入课表 · 请登录后打开个人课表，再次采集 | 有适配脚本·待实测 |
| `sg/JXNU` | 江西师大教务系统 | [sg-jxnu--jxnu.js](../../apps/guga_schedule/assets/adapters/sg-jxnu--jxnu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/STCNCHU` | 南昌航空大学科技学院强智教务 | [sg-stcnchu--stcnchu.js](../../apps/guga_schedule/assets/adapters/sg-stcnchu--stcnchu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CFEC_01` | 重庆财经学院正方教务 | [sg-cfec--cfec.js](../../apps/guga_schedule/assets/adapters/sg-cfec--cfec.js) | 通过 · 未登录或未进入课表 · 导入失败: 课表页请求失败: 401 | 有适配脚本·待实测 |
| `sg/AHZYYGZ_01` | 安徽中医药高等专科学校 | [sg-ahzyygz--ahzyygz.js](../../apps/guga_schedule/assets/adapters/sg-ahzyygz--ahzyygz.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XATU_01` | 西安工业大学 | [sg-xatu--myschool.js](../../apps/guga_schedule/assets/adapters/sg-xatu--myschool.js) | 通过 · 未登录或未进入课表 · 教务请求失败：HTTP 401 | 有适配脚本·待实测 |
| `sg/NWPU_01` | 西北工业大学 | [sg-nwpu--nwpu_01.js](../../apps/guga_schedule/assets/adapters/sg-nwpu--nwpu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NJTECH` | 南京工业大学正方教务 | [sg-njtech--njtech.js](../../apps/guga_schedule/assets/adapters/sg-njtech--njtech.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NUIST_01` | 南京信息工程大学教务课表 | [sg-nuist--nuist.js](../../apps/guga_schedule/assets/adapters/sg-nuist--nuist.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CAUC` | 中国民航大学正方教务 | [sg-cauc--cauc.js](../../apps/guga_schedule/assets/adapters/sg-cauc--cauc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/DLUTCI_01` | 大连工程学院教务系统 | [sg-dlutci--dlutci.js](../../apps/guga_schedule/assets/adapters/sg-dlutci--dlutci.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/DZU_01` | 德州学院正方教务 | [sg-dzu--dzu_deep.js](../../apps/guga_schedule/assets/adapters/sg-dzu--dzu_deep.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ECJTU_01` | 华东交通大学教务系统 | [sg-ecjtu--ecjtu_01.js](../../apps/guga_schedule/assets/adapters/sg-ecjtu--ecjtu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/WENHUA_01` | 文华学院正方教务 | [wenhua_01.js](../../apps/guga_schedule/assets/adapters/wenhua_01.js) | 通过 · 未登录或未进入课表 · 导入失败: 课表页请求失败: 401 | 已合成验证 |
| `sg/XYAFU_01` | 信阳农林学院青果教务 | [sg-xyafu--xyafu_01.js](../../apps/guga_schedule/assets/adapters/sg-xyafu--xyafu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XJZFU_01` | 新疆政法学院新教务系统 | [sg-xjzfu--xjzfu.js](../../apps/guga_schedule/assets/adapters/sg-xjzfu--xjzfu.js) | 通过 · 未登录或未进入课表 · 导入失败: 获取学期列表失败 | 有适配脚本·待实测 |
| `sg/ZJUT_01` | 浙江工业大学正方教务 | [sg-zjut--zjut_01.js](../../apps/guga_schedule/assets/adapters/sg-zjut--zjut_01.js) | 通过 · 未登录或未进入课表 · 导入失败: 课表页请求失败: 401 | 有适配脚本·待实测 |
| `sg/HFNU_01` | 合肥师范学院树维教务 | [sg-hfnu--hfnu.js](../../apps/guga_schedule/assets/adapters/sg-hfnu--hfnu.js) | 通过 · 未登录或未进入课表 · 网络请求失败: 401 | 有适配脚本·待实测 |
| `sg/ZUA_01` | 郑州航空工业管理学院教务系统 | [sg-zua--zua.js](../../apps/guga_schedule/assets/adapters/sg-zua--zua.js) | 通过 · 未登录或未进入课表 · 网络请求失败: 401 | 有适配脚本·待实测 |
| `sg/JHZYEDU_01` | 正方教务-江西航空职业技术学院 | [sg-jhzyedu--zhengfang.js](../../apps/guga_schedule/assets/adapters/sg-jhzyedu--zhengfang.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/QQHRIT` | 齐齐哈尔工程学院正方教务 | [sg-qqhrit--qqhrit.js](../../apps/guga_schedule/assets/adapters/sg-qqhrit--qqhrit.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/IMU_01` | 内蒙古大学URP教务 | [imu_01.js](../../apps/guga_schedule/assets/adapters/imu_01.js) | 通过 · 提示交互 alert | 已合成验证 |
| `sg/QQHRU` | 齐齐哈尔大学URP教务 | [sg-qqhru--qqhru.js](../../apps/guga_schedule/assets/adapters/sg-qqhru--qqhru.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SICNU_01` | 四川师范大学教务系统 | [sg-sicnu--school.js](../../apps/guga_schedule/assets/adapters/sg-sicnu--school.js) | 通过 · 未登录或未进入课表 · 采集失败: 无法获取学期信息，请确认已在课表页面 | 有适配脚本·待实测 |
| `sg/GZTRC` | 铜仁学院联奕教务（新版教务） | [sg-gztrc--gztrc.js](../../apps/guga_schedule/assets/adapters/sg-gztrc--gztrc.js) | 通过 · 未登录或未进入课表 · 导入失败: 请先在教务系统中登录，再点击导入按钮。 | 有适配脚本·待实测 |
| `sg/GZTRC_OLD` | 铜仁学院移动教务（旧版教务） | [sg-gztrc--gztrc_old.js](../../apps/guga_schedule/assets/adapters/sg-gztrc--gztrc_old.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GZU` | 贵州大学正方教务 | [sg-gzu--gzu.js](../../apps/guga_schedule/assets/adapters/sg-gzu--gzu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ZCMU` | 浙江中医药大学正方教务 | [sg-zcmu--zcmu.js](../../apps/guga_schedule/assets/adapters/sg-zcmu--zcmu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/QAU_01` | 青岛农业大学综合教务管理系统（强智科技） | [sg-qau--qau_01.js](../../apps/guga_schedule/assets/adapters/sg-qau--qau_01.js) | 通过 · 提示交互 select | 有适配脚本·待实测 |
| `sg/HUNNU` | 湖南师范大学教务 | [sg-hunnu--hunnu.js](../../apps/guga_schedule/assets/adapters/sg-hunnu--hunnu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/WHUT_01` | 武汉理工大学金智教务 | [sg-whut--whut_01.js](../../apps/guga_schedule/assets/adapters/sg-whut--whut_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CJLU` | 中国计量大学（正方教务） | [sg-cjlu--cjlu.js](../../apps/guga_schedule/assets/adapters/sg-cjlu--cjlu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CZIMT_01` | 常州机电职业技术学院-正方教务 | [sg-czimt--czimt.js](../../apps/guga_schedule/assets/adapters/sg-czimt--czimt.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GSCMXY_01` | 甘肃财贸职业学院-金智教务 | [sg-gscmxy--gscmxy.js](../../apps/guga_schedule/assets/adapters/sg-gscmxy--gscmxy.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/QUT` | 青岛理工大学教务 | [sg-qut--qut.js](../../apps/guga_schedule/assets/adapters/sg-qut--qut.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CSUFT_QZ_01` | 中南林业科技大学（强智教务） | [sg-csuft--csuft.js](../../apps/guga_schedule/assets/adapters/sg-csuft--csuft.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CSU_01` | 中南大学（强智教务） | [sg-csu--csu.js](../../apps/guga_schedule/assets/adapters/sg-csu--csu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/JLU_01` | 吉林大学（新）教务管理系统 | [sg-jlu--jlu_01.js](../../apps/guga_schedule/assets/adapters/sg-jlu--jlu_01.js) | 通过 · 未登录或未进入课表 · 未在课表页运行，无法定位教务站点基址 | 有适配脚本·待实测 |
| `sg/JLU_02` | 吉林大学（新）教务管理系统 (WebVPN) | [sg-jlu--jlu_01.js](../../apps/guga_schedule/assets/adapters/sg-jlu--jlu_01.js) | 通过 · 未登录或未进入课表 · 未在课表页运行，无法定位教务站点基址 | 有适配脚本·待实测 |
| `sg/USTC` | 中国科学技术大学本科教务 | [sg-ustc--ustc.js](../../apps/guga_schedule/assets/adapters/sg-ustc--ustc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/USTC_01` | 中国科学技术大学研究生教务 | [sg-ustc--ustc_01.js](../../apps/guga_schedule/assets/adapters/sg-ustc--ustc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/UESTC_01` | 电子科技大学 EAMS 教务系统 | [sg-uestc--uestc.js](../../apps/guga_schedule/assets/adapters/sg-uestc--uestc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SDJTU` | 山东交通学院教务 | [sg-sdjtu--sdjtu.js](../../apps/guga_schedule/assets/adapters/sg-sdjtu--sdjtu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDOU_01` | 广东海洋大学教务 | [sg-gdou--gdou.js](../../apps/guga_schedule/assets/adapters/sg-gdou--gdou.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDOU_02` | 广东海洋大学教务（校外通道） | [sg-gdou--gdou2.js](../../apps/guga_schedule/assets/adapters/sg-gdou--gdou2.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDOUYJ_01` | 广东海洋大学阳江校区教务 | [sg-gdou--gdouyj.js](../../apps/guga_schedule/assets/adapters/sg-gdou--gdouyj.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDOUYJ_02` | 广东海洋大学阳江校区教务（备用通道） | [sg-gdou--gdouyj2.js](../../apps/guga_schedule/assets/adapters/sg-gdou--gdouyj2.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDIT_01` | 广东科学技术职业学院教务 | [sg-gdit--gdit.js](../../apps/guga_schedule/assets/adapters/sg-gdit--gdit.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GUC` | 吉利学院 | [sg-guc--guc.js](../../apps/guga_schedule/assets/adapters/sg-guc--guc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NIIT` | 南京工业职业技术大学教务 | [sg-niit--niit.js](../../apps/guga_schedule/assets/adapters/sg-niit--niit.js) | 通过 · 未登录或未进入课表 · 请登录后打开个人课表，再次采集 | 有适配脚本·待实测 |
| `sg/HHTC_01` | 怀化学院强智教务 | [sg-hhtc--hhtc.js](../../apps/guga_schedule/assets/adapters/sg-hhtc--hhtc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HHVTC` | 怀化职业技术学院教务系统 | [sg-hhvtc--hhvt.js](../../apps/guga_schedule/assets/adapters/sg-hhvtc--hhvt.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CWXU_01` | 无锡学院教务系统 | [sg-cwxu--cwxu_01.js](../../apps/guga_schedule/assets/adapters/sg-cwxu--cwxu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HLJU` | 黑龙江大学研究生教育综合管理系统 | [sg-hlju--hlju.js](../../apps/guga_schedule/assets/adapters/sg-hlju--hlju.js) | 通过 · 未登录或未进入课表 · 导入失败:没有找到课表请求，请先打开黑龙江大学课表并查询。 | 有适配脚本·待实测 |
| `sg/HLJU_BACHELOR` | 黑龙江大学本科教务系统 | [sg-hlju--hlju_bachelor.js](../../apps/guga_schedule/assets/adapters/sg-hlju--hlju_bachelor.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SHUFEZJ` | 上海财经大学浙江学院正方教务 | [sg-shufezj--shufezj.js](../../apps/guga_schedule/assets/adapters/sg-shufezj--shufezj.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/YZU_01` | 扬州大学URP教务 | [sg-yzu--yzu.js](../../apps/guga_schedule/assets/adapters/sg-yzu--yzu.js) | 通过 · 未登录或未进入课表 · 无法定位 WebVPN 基址 | 有适配脚本·待实测 |
| `sg/XUST_01` | 西安科技大学正方教务 | [sg-xust--xust_01.js](../../apps/guga_schedule/assets/adapters/sg-xust--xust_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/JSTC_01` | 江苏旅游职业学院教务 | [sg-jstc--jstc_01.js](../../apps/guga_schedule/assets/adapters/sg-jstc--jstc_01.js) | 通过 · 未登录或未进入课表 · 获取学期列表失败，请检查登录状态或网络 | 有适配脚本·待实测 |
| `sg/GPNU_01` | 广师大教务管理系统 | [sg-gpnu--gpnu_01.js](../../apps/guga_schedule/assets/adapters/sg-gpnu--gpnu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SYIST_01` | 沈阳科技学院金智教务 | [sg-syist--syist_01.js](../../apps/guga_schedule/assets/adapters/sg-syist--syist_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/QDHHC` | 青岛黄海学院正方教务 | [sg-qdhhc--qdhhc.js](../../apps/guga_schedule/assets/adapters/sg-qdhhc--qdhhc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NTU` | 南通大学正方教务 | [sg-ntu--ntu.js](../../apps/guga_schedule/assets/adapters/sg-ntu--ntu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/USTL` | 辽宁科技大学综合教务管理系统 | [sg-ustl--ustl.js](../../apps/guga_schedule/assets/adapters/sg-ustl--ustl.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/LUT` | 兰州理工大学教务系统 | [sg-lut--lut.js](../../apps/guga_schedule/assets/adapters/sg-lut--lut.js) | 通过 · 未登录或未进入课表 · 课表导入失败: 请求失败: 401 /jwapp/sys/wdkb/modules/jshkcb/dqxnxq.do | 有适配脚本·待实测 |
| `sg/LZU_01` | 兰州大学本科生教务 | [sg-lzu--lzu.js](../../apps/guga_schedule/assets/adapters/sg-lzu--lzu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SYSU` | 中山大学 | [sg-sysu--sysu.js](../../apps/guga_schedule/assets/adapters/sg-sysu--sysu.js) | 通过 · 提示交互 input | 有适配脚本·待实测 |
| `sg/SYSU_01` | 中山大学研究生教务课表导入 | [sg-sysu--sysu_01.js](../../apps/guga_schedule/assets/adapters/sg-sysu--sysu_01.js) | 通过 · 提示交互 select | 有适配脚本·待实测 |
| `sg/SXDZKJ` | 山西电子科技学院青果教务 | [sg-sxdzkj--sxdzkj.js](../../apps/guga_schedule/assets/adapters/sg-sxdzkj--sxdzkj.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/zzvcae_01` | 郑州汽车工程职业学院 | [sg-zzvcae--zzvcae.js](../../apps/guga_schedule/assets/adapters/sg-zzvcae--zzvcae.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/LNU_01` | 辽宁大学URP教务 | [sg-lnu--lnu_01.js](../../apps/guga_schedule/assets/adapters/sg-lnu--lnu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/hnie_01` | 湖南工程学院 | [sg-hnie--hnie_01.js](../../apps/guga_schedule/assets/adapters/sg-hnie--hnie_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CQIE_01` | 重庆工程学院教务 | [sg-cqie--cqie_01.js](../../apps/guga_schedule/assets/adapters/sg-cqie--cqie_01.js) | 通过 · 未登录或未进入课表 · 请先登录并进入重庆工程学院新教务系统页面，再执行导入！ | 有适配脚本·待实测 |
| `sg/AUFE_01` | 安徽财经大学校内入口 | [sg-aufe--aufe_01.js](../../apps/guga_schedule/assets/adapters/sg-aufe--aufe_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/AUFE_02` | 安徽财经大学Webvpn入口 | [sg-aufe--aufe_01.js](../../apps/guga_schedule/assets/adapters/sg-aufe--aufe_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GZMTU_01` | 广州航海学院本科教务 | [sg-gzmtu--gzmtu.js](../../apps/guga_schedule/assets/adapters/sg-gzmtu--gzmtu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SWU_01` | 西南大学教务 | [sg-swu--swu.js](../../apps/guga_schedule/assets/adapters/sg-swu--swu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ZZU_01` | 郑州大学 | [sg-zzu--zzu.js](../../apps/guga_schedule/assets/adapters/sg-zzu--zzu.js) | 通过 · 未登录或未进入课表 · 获取学期列表失败，请确认已进入教务课表页面 | 有适配脚本·待实测 |
| `sg/CCZU` | 常州大学教务管理信息系统 | [sg-cczu--cczu.js](../../apps/guga_schedule/assets/adapters/sg-cczu--cczu.js) | 通过 · 未登录或未进入课表 · 找不到课表表格，请确保已进入课表页面 | 有适配脚本·待实测 |
| `sg/FIT` | 福州理工学院正方教务 | [sg-fit--fit.js](../../apps/guga_schedule/assets/adapters/sg-fit--fit.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GXCME` | 广西机电职业技术学院正方教务 | [sg-gxcme--gxcme.js](../../apps/guga_schedule/assets/adapters/sg-gxcme--gxcme.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HAUST` | 河南科技大学树维教务 | [sg-haust--haust.js](../../apps/guga_schedule/assets/adapters/sg-haust--haust.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HRBEU` | 哈尔滨工程大学教务系统 | [sg-hrbeu--hrbeu.js](../../apps/guga_schedule/assets/adapters/sg-hrbeu--hrbeu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HRBEU_YJS` | 哈尔滨工程大学研究生系统 | [sg-hrbeu--hrbeu_yjs.js](../../apps/guga_schedule/assets/adapters/sg-hrbeu--hrbeu_yjs.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HIT` | 哈尔滨工业大学研究生系统 | [sg-hit--hit.js](../../apps/guga_schedule/assets/adapters/sg-hit--hit.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HUEB` | 河北经贸大学正方教务 | [sg-hueb--hueb.js](../../apps/guga_schedule/assets/adapters/sg-hueb--hueb.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/LCUDCC` | 聊城大学东昌学院正方教务 | [sg-lcudcc--lcudcc.js](../../apps/guga_schedule/assets/adapters/sg-lcudcc--lcudcc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/LYU` | 临沂大学正方教务 | [sg-lyu--lyu.js](../../apps/guga_schedule/assets/adapters/sg-lyu--lyu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SHXY` | 绥化学院乘方教务 | [sg-shxy--shxy.js](../../apps/guga_schedule/assets/adapters/sg-shxy--shxy.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SMXY` | 三明学院正方教务 | [sg-smxy--smxy.js](../../apps/guga_schedule/assets/adapters/sg-smxy--smxy.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/THDM_01` | 南昌科技职业大学教务系统 | [sg-thdm--thdm_01.js](../../apps/guga_schedule/assets/adapters/sg-thdm--thdm_01.js) | 通过 · 未登录或未进入课表 · 未获取到周次信息 | 有适配脚本·待实测 |
| `sg/XJTU_01` | 西安交通大学-本科教务 | [sg-xjtu--xjtu.js](../../apps/guga_schedule/assets/adapters/sg-xjtu--xjtu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/QHNU_01` | 青海师范大学研究生课表导入 | [sg-qhnu--qhnu_01.js](../../apps/guga_schedule/assets/adapters/sg-qhnu--qhnu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/WUST_01` | 武汉科技大学教务系统 | [sg-wust--wust.js](../../apps/guga_schedule/assets/adapters/sg-wust--wust.js) | 通过 · 提示交互 select | 有适配脚本·待实测 |
| `sg/NYNU_01` | 南阳师范学院教务系统 | [sg-nynu--nynu.js](../../apps/guga_schedule/assets/adapters/sg-nynu--nynu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NYIST_01` | 南阳理工学院教务系统 | [sg-nyist--nyist.js](../../apps/guga_schedule/assets/adapters/sg-nyist--nyist.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NCHU_01` | 南昌航空大学教务系统 | [sg-nchu--nchu.js](../../apps/guga_schedule/assets/adapters/sg-nchu--nchu.js) | 通过 · 未登录或未进入课表 · 未找到课程数据 | 有适配脚本·待实测 |
| `sg/HPU_01` | 河南理工大学教务系统 | [sg-hpu--hpu.js](../../apps/guga_schedule/assets/adapters/sg-hpu--hpu.js) | 通过 · 未登录或未进入课表 · 导入失败：网络请求失败(401): https://zhjw.hpu.edu.cn/eams/courseTableForStd.action?sf_request_type=ajax | 有适配脚本·待实测 |
| `sg/CQEPC_01` | 重庆航天职业技术学院教务 | [sg-cqepc--cqepc.js](../../apps/guga_schedule/assets/adapters/sg-cqepc--cqepc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/BTBU` | 北京工商大学本科教务 | [sg-btbu--btbu.js](../../apps/guga_schedule/assets/adapters/sg-btbu--btbu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SCNU_01` | 华南师范大学本科教务系统 | [sg-scnu--scnu.js](../../apps/guga_schedule/assets/adapters/sg-scnu--scnu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/LIT_01` | 洛阳理工学院乘方教务 | [sg-lit--lit_01.js](../../apps/guga_schedule/assets/adapters/sg-lit--lit_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/AEPU_01` | 安徽电气工程职业技术学院教务系统 | [sg-aepu--aepu.js](../../apps/guga_schedule/assets/adapters/sg-aepu--aepu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SUSTECH` | 南方科技大学教学管理与服务平台 | [sg-sustech--sustech.js](../../apps/guga_schedule/assets/adapters/sg-sustech--sustech.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CUG_01` | 中国地质大学（武汉）正方教务 | [sg-cug--cug.js](../../apps/guga_schedule/assets/adapters/sg-cug--cug.js) | 通过 · 未登录或未进入课表 · 未完成学年学期选择，导入流程已取消。 | 有适配脚本·待实测 |
| `sg/CUG_02` | 中国地质大学（武汉）研究生教务 | [sg-cug--cug_postgraduate.js](../../apps/guga_schedule/assets/adapters/sg-cug--cug_postgraduate.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HUALIXY_01` | 广州华立学院正方教务 | [sg-hualixy--hualixy.js](../../apps/guga_schedule/assets/adapters/sg-hualixy--hualixy.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XAUAT_01` | 西安建筑科技大学 | [sg-xauat--xauat.js](../../apps/guga_schedule/assets/adapters/sg-xauat--xauat.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XZHMU_01` | 徐州医科大学研究生教务 | [sg-xzhmu--xzhmu_01.js](../../apps/guga_schedule/assets/adapters/sg-xzhmu--xzhmu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/WZZY_01` | 梧州职业学院青果教务 | [sg-wzzy--wzzy_01.js](../../apps/guga_schedule/assets/adapters/sg-wzzy--wzzy_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ZJSRU_01` | 浙江树人学院正方教务 | [sg-zjsru--zjsru_01.js](../../apps/guga_schedule/assets/adapters/sg-zjsru--zjsru_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/JSEI_01` | 江苏电子信息职业学院（webvpn） | [sg-jsei--jsei_01.js](../../apps/guga_schedule/assets/adapters/sg-jsei--jsei_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/JSEI_02` | 江苏电子信息职业学院（校园网） | [sg-jsei--jsei_01.js](../../apps/guga_schedule/assets/adapters/sg-jsei--jsei_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/JUST` | 江苏科技大学正方教务 | [sg-just--just.js](../../apps/guga_schedule/assets/adapters/sg-just--just.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HUUC_01` | 河南城建学院 | [sg-huuc--huuc_01.js](../../apps/guga_schedule/assets/adapters/sg-huuc--huuc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NANKAI` | 南开大学研究生教育综合管理系统 | [sg-nankai--nankai.js](../../apps/guga_schedule/assets/adapters/sg-nankai--nankai.js) | 通过 · 未登录或未进入课表 · 导入失败：未获取到课表数据，请重新登录后重试。 | 有适配脚本·待实测 |
| `sg/DLUT_01` | 大连理工大学本科教务系统 | [sg-dlut--dlut_01.js](../../apps/guga_schedule/assets/adapters/sg-dlut--dlut_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/QFNU_01` | 曲阜师范大学强智教务 | [sg-qfnu--qfnu_01.js](../../apps/guga_schedule/assets/adapters/sg-qfnu--qfnu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/QJNU_01` | 曲靖师范学院教务系统 | [sg-qjnu--qjnu.js](../../apps/guga_schedule/assets/adapters/sg-qjnu--qjnu.js) | 通过 · 未登录或未进入课表 · 请登录曲靖师范学院网页教务，打开「我的课表」后再导入。 | 有适配脚本·待实测 |
| `sg/WYNU_01` | 滇西科技师范学院教务系统 | [sg-wynu--wynu.js](../../apps/guga_schedule/assets/adapters/sg-wynu--wynu.js) | 通过 · 未登录或未进入课表 · 请登录滇西科技师范学院教务系统，打开「学生课表」或「我的课表」后再导入。 | 有适配脚本·待实测 |
| `sg/SCEMI_01` | 四川机电职业技术学院教务 | [sg-scemi--scemi_01.js](../../apps/guga_schedule/assets/adapters/sg-scemi--scemi_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/FJNU_01` | 福建师范大学研究生教务系统 | [sg-fjnu--fjnu_01.js](../../apps/guga_schedule/assets/adapters/sg-fjnu--fjnu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HAUE_01` | 河南工程学院 | [sg-haue--haue_01.js](../../apps/guga_schedule/assets/adapters/sg-haue--haue_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XCU_01` | 许昌学院 | [sg-xcu--xcu_01.js](../../apps/guga_schedule/assets/adapters/sg-xcu--xcu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDKM` | 广东科贸职业学院强智教务 | [sg-gdkm--gdkm.js](../../apps/guga_schedule/assets/adapters/sg-gdkm--gdkm.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SHIEP_01` | 上海电力大学本科教务系统 | [sg-shiep--shiep.js](../../apps/guga_schedule/assets/adapters/sg-shiep--shiep.js) | 通过 · 未登录或未进入课表 · 网络请求失败: 401 | 有适配脚本·待实测 |
| `sg/SHNU_01` | 上海师范大学树维教务 | [shnu.js](../../apps/guga_schedule/assets/adapters/shnu.js) | 通过 · 未登录或未进入课表 · 网络请求失败: 401 | 已合成验证 |
| `sg/NEFU_01` | 东北林业大学本部本科生院 | [sg-nefu--nefu.js](../../apps/guga_schedule/assets/adapters/sg-nefu--nefu.js) | 通过 · 未登录或未进入课表 · 导入失败：教务响应 HTTP 401 | 有适配脚本·待实测 |
| `sg/SCETOP_01` | 四川托普信息技术职业学院-正方教务 | [sg-scetop--scetop_zf_legacy.js](../../apps/guga_schedule/assets/adapters/sg-scetop--scetop_zf_legacy.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HUNAU_01` | 湖南农业大学（强智教务） | [sg-hunau--hunau_01.js](../../apps/guga_schedule/assets/adapters/sg-hunau--hunau_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/YSSDUFE_01` | 山东财经大学燕山学院强智教务 | [sg-yssdufe--yssdufe_01.js](../../apps/guga_schedule/assets/adapters/sg-yssdufe--yssdufe_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NJCIT` | 南京信息职业技术学院 | [sg-njcit--njcit.js](../../apps/guga_schedule/assets/adapters/sg-njcit--njcit.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/QVTU` | 泉州职业技术大学强智教务 | [sg-qvtu--qvtu.js](../../apps/guga_schedule/assets/adapters/sg-qvtu--qvtu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ZJBTI_01` | 浙江工商职业技术学院教务管理 | [sg-zjbti--zjbti.js](../../apps/guga_schedule/assets/adapters/sg-zjbti--zjbti.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XHSYSU_01` | 广州新华学院教务 | [sg-xhsysu--xhsysu.js](../../apps/guga_schedule/assets/adapters/sg-xhsysu--xhsysu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/QDU_01` | 青岛大学强智教务 | [sg-qdu--qdu_01.js](../../apps/guga_schedule/assets/adapters/sg-qdu--qdu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ZQU_01` | 肇庆学院 | [sg-zqu--zqu_01.js](../../apps/guga_schedule/assets/adapters/sg-zqu--zqu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HZU` | 菏泽学院强智教务 | [sg-hzu--hzu.js](../../apps/guga_schedule/assets/adapters/sg-hzu--hzu.js) | 通过 · 提示交互 alert | 已合成验证 |
| `sg/YSU_YJS` | 燕山大学研究生管理系统 | [sg-ysu--ysu_yjs.js](../../apps/guga_schedule/assets/adapters/sg-ysu--ysu_yjs.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XHKJZYXY_01` | 宣化科技职业学院正方适配 | [sg-xhkjzyxy--xhkjzyxy_01.js](../../apps/guga_schedule/assets/adapters/sg-xhkjzyxy--xhkjzyxy_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HEBAU` | 河北农业大学教务系统 | [sg-hebau--hebau.js](../../apps/guga_schedule/assets/adapters/sg-hebau--hebau.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/BNUZH_01` | 北京师范大学珠海校区金智教务 | [sg-bnuzh--school.js](../../apps/guga_schedule/assets/adapters/sg-bnuzh--school.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SCTBC_01` | 四川工商职业技术学院教务系统 | [sg-sctbc--sctbc.js](../../apps/guga_schedule/assets/adapters/sg-sctbc--sctbc.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HNU_01` | 湖南大学强智教务 | [sg-hnu--hnu_01.js](../../apps/guga_schedule/assets/adapters/sg-hnu--hnu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SDUFE_01` | 山东财经大学强智教务 | [sg-sdufe--sdufe_01.js](../../apps/guga_schedule/assets/adapters/sg-sdufe--sdufe_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CCSUT_01` | 长沙工业学院超星教务 | [sg-ccsut--ccsut_01.js](../../apps/guga_schedule/assets/adapters/sg-ccsut--ccsut_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/JDZVUA` | 景德镇艺术职业大学教务系统 | [sg-jdzvua--jdzvua.js](../../apps/guga_schedule/assets/adapters/sg-jdzvua--jdzvua.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ZWU_01` | 浙江万里学院正方教务 | [sg-zwu--zwu_01.js](../../apps/guga_schedule/assets/adapters/sg-zwu--zwu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HEBEU_01` | 河北工程大学教务系统 | [sg-hebeu--hebeu.js](../../apps/guga_schedule/assets/adapters/sg-hebeu--hebeu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/LIDAPOLY` | 上海立达学院教务系统 | [sg-lidapoly--lidapoly.js](../../apps/guga_schedule/assets/adapters/sg-lidapoly--lidapoly.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SWFU` | 西南林业大学教务系统 | [sg-swfu--swfu.js](../../apps/guga_schedule/assets/adapters/sg-swfu--swfu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/BJTU` | 北京交通大学教学支撑平台 | [sg-bjtu--bjtu.js](../../apps/guga_schedule/assets/adapters/sg-bjtu--bjtu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/NWAFU_01` | 西北农林科技大学 | [sg-nwafu--nwafu.js](../../apps/guga_schedule/assets/adapters/sg-nwafu--nwafu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDCP_01` | 广东交通职业技术学院强智教务 | [sg-gdcp--gdcp_01.js](../../apps/guga_schedule/assets/adapters/sg-gdcp--gdcp_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GDCP_02` | 广东交通职业技术学院强智教务 | [sg-gdcp--gdcp_02.js](../../apps/guga_schedule/assets/adapters/sg-gdcp--gdcp_02.js) | 通过 · 未登录或未进入课表 · 导入失败：课表请求失败（HTTP 401）。 | 有适配脚本·待实测 |
| `sg/GDCP_03` | 广东交通职业技术学院强智教务 | [sg-gdcp--gdcp_03.js](../../apps/guga_schedule/assets/adapters/sg-gdcp--gdcp_03.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/OUC_01` | 中国海洋大学本科教务系统 | [sg-ouc--ouc_01.js](../../apps/guga_schedule/assets/adapters/sg-ouc--ouc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SDWCVC_01` | 山东水利职业学院树维教务 | [sg-sdwcvc--sdwcvc_01.js](../../apps/guga_schedule/assets/adapters/sg-sdwcvc--sdwcvc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HBDFXY_01` | 强智教务 | [sg-hbdfxy--hbdfxy_01.js](../../apps/guga_schedule/assets/adapters/sg-hbdfxy--hbdfxy_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ZUST_01` | 浙江科技大学（正方教务） | [sg-zust--zust_01.js](../../apps/guga_schedule/assets/adapters/sg-zust--zust_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GZTCME` | 贵州机电职业技术学院 | [sg-gztcme--gztcme.js](../../apps/guga_schedule/assets/adapters/sg-gztcme--gztcme.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/GZHMU_01` | 广州医科大学强智教务 | [sg-gzhmu--gzhmu_01.js](../../apps/guga_schedule/assets/adapters/sg-gzhmu--gzhmu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/XSYU_01` | 西安石油大学超星教务 | [sg-xsyu--xsyu_01.js](../../apps/guga_schedule/assets/adapters/sg-xsyu--xsyu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/SMU` | 南方医科大学乘方教务 | [sg-smu--smu_01.js](../../apps/guga_schedule/assets/adapters/sg-smu--smu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/JNGCXY_01` | 济南工程职业技术学院正方教务 | [sg-jngcxy--jngcxy.js](../../apps/guga_schedule/assets/adapters/sg-jngcxy--jngcxy.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/ZSC_01` | 电子科技大学中山学院强智教务系统 | [sg-zsc--zsc_01.js](../../apps/guga_schedule/assets/adapters/sg-zsc--zsc_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/WIT_01` | 武汉工程大学强智教务 | [sg-wit--wit_01.js](../../apps/guga_schedule/assets/adapters/sg-wit--wit_01.js) | 通过 · 未登录或未进入课表 · 导入停止：教务请求失败：401 | 有适配脚本·待实测 |
| `sg/GXSTNU_01` | 广西科技师范学院强智教务 | [sg-gxstnu--gxstnu_01.js](../../apps/guga_schedule/assets/adapters/sg-gxstnu--gxstnu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/HUWAI` | 湖南外国语职业学院教务系统 | [sg-huwai--huwai.js](../../apps/guga_schedule/assets/adapters/sg-huwai--huwai.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/FSPT_01` | 佛山职业技术学院综合教务（强智） | [sg-fspt--fspt_01.js](../../apps/guga_schedule/assets/adapters/sg-fspt--fspt_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/JLUCT_01` | 吉林化工大学乘方教务 | [sg-jluct--jluct_01.js](../../apps/guga_schedule/assets/adapters/sg-jluct--jluct_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/TJUT_01` | 天津理工大学金智教务 | [sg-tjut--tjut_01.js](../../apps/guga_schedule/assets/adapters/sg-tjut--tjut_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/CWNU` | 西华师范大学教务系统 | [sg-cwnu--cwnu.js](../../apps/guga_schedule/assets/adapters/sg-cwnu--cwnu.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `sg/YLNU_01` | 伊犁师范大学强智教务 | [sg-ylnu--ylnu_01.js](../../apps/guga_schedule/assets/adapters/sg-ylnu--ylnu_01.js) | 通过 · 提示交互 alert | 有适配脚本·待实测 |
| `nju/0` | 南京大学本科生教务系统 | [njubksjw2.js](../../apps/guga_schedule/assets/adapters/njubksjw2.js) | 通过 · 未登录或未进入课表 · 请先登录并打开本人课表 | 已合成验证 |
| `nju/1` | 南京大学本科生选课系统 | [nju-njubksxk.js](../../apps/guga_schedule/assets/adapters/nju-njubksxk.js) | 通过 · 未登录或未进入课表 · 请登录后打开已选课程列表 | 有适配脚本·待实测 |
| `nju/2` | 南京大学研究生教务系统 | [nju-njuyjsjw.js](../../apps/guga_schedule/assets/adapters/nju-njuyjsjw.js) | 通过 · 离线教务请求失败 | 有适配脚本·待实测 |
| `nju/3` | 南京大学研究生选课系统 | [nju-njuyjsxk.js](../../apps/guga_schedule/assets/adapters/nju-njuyjsxk.js) | 通过 · 未登录或未进入课表 · 请先进入已选课程结果页 | 已合成验证 |
| `nju/4` | 北京航空航天大学本科生教务系统 | [nju-buaabksjw.js](../../apps/guga_schedule/assets/adapters/nju-buaabksjw.js) | 通过 · 未登录或未进入课表 · 北航课表请求失败，请检查校园网或学校 WebVPN 连接 | 有适配脚本·待实测 |
| `nju/5` | 东南大学本研课表 | [nju-seubksjw.js](../../apps/guga_schedule/assets/adapters/nju-seubksjw.js) | 通过 · 未登录或未进入课表 · 无法获取学期信息，请登录后重试 | 有适配脚本·待实测 |
| `nju/6` | 上海交通大学研究生选课系统 | [nju-sjtuyjsxk.js](../../apps/guga_schedule/assets/adapters/nju-sjtuyjsxk.js) | 通过 · 未登录或未进入课表 · 请先进入已选课程结果页 | 已合成验证 |
| `nju/7` | 西北农林科技大学本科生教务系统 | [nju-nwafubksjw.js](../../apps/guga_schedule/assets/adapters/nju-nwafubksjw.js) | 通过 · 未登录或未进入课表 · 请先登录并打开本人课表 | 有适配脚本·待实测 |
| `nju/8` | 中国人民大学研究生教育信息系统 | [nju-rucyjsjw.js](../../apps/guga_schedule/assets/adapters/nju-rucyjsjw.js) | 通过 · 离线教务请求失败 | 有适配脚本·待实测 |
| `nju/9` | 清华大学研究生信息门户 | [nju-thuyjsjw.js](../../apps/guga_schedule/assets/adapters/nju-thuyjsjw.js) | 通过 · 未登录或未进入课表 · 请先登录清华研究生教学日历 | 有适配脚本·待实测 |
| `nju/10` | 中国科学院大学研究生课表 | [nju-ucasyjsxk.js](../../apps/guga_schedule/assets/adapters/nju-ucasyjsxk.js) | 通过 · 离线教务请求失败 | 有适配脚本·待实测 |
| `nju/11` | 南京师范大学本科生教务系统 | [nju-nnubksjw.js](../../apps/guga_schedule/assets/adapters/nju-nnubksjw.js) | 通过 · 未登录或未进入课表 · 无法识别学期，请等待课表加载完成 | 有适配脚本·待实测 |
| `nju/12` | 复旦大学研究生选课系统 | [nju-fduyjsxk.js](../../apps/guga_schedule/assets/adapters/nju-fduyjsxk.js) | 通过 · 未登录或未进入课表 · 无法导入复旦研究生已选课程 | 有适配脚本·待实测 |

本人学校验收时按入口 ID、平台、网络条件、登录和验证码、学期与课表核对结果补证。记录脱敏步骤，账号、Cookie 与真实课表不进入矩阵。

## 沈阳理工大学研究生

目录暂未收录。现有沈理客户端协议需要确认 WebView 完成本人登录后的会话路径和实际响应。协议支持普通 JSON 及 AES 加密响应，研究生课表按学校行序与节次标签显示。[客户端研究生协议](../../client/lib/features/academic/data/graduate/graduate_protocol_client.dart)
