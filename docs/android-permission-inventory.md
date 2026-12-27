# Android 权限台账

| 权限/配置 | 当前用途 | 请求时机 | 拒绝后的降级 | Debug | Release | 结论 |
|---|---|---|---|---|---|---|
| `POST_NOTIFICATIONS` | 远程/本地通知展示 | 对应功能启用时 | 不展示通知，不影响基础功能 | 按需 | 按需 | 保留 |
| `SCHEDULE_EXACT_ALARM` | 课程/考试提醒 | 用户启用精确提醒时 | 使用非精确提醒或提示用户 | 按需 | 按需 | 保留并按需 |
| `RECEIVE_BOOT_COMPLETED` | 恢复本地提醒/保活 | 系统广播 | 不恢复后台任务 | 是 | 是 | 保留，链路分开门控 |
| `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` | 用户主动开启保活 | 设置页 | 保活稳定性下降 | 按需 | 按需 | 保留并按需 |
| `WAKE_LOCK` | 保活/提醒 | 对应任务运行时 | 任务可能延后 | 是 | 是 | 保留 |
| `FOREGROUND_SERVICE*` | 前台保活服务 | 用户主动开启保活 | 不启动保活 | 是 | 是 | 保留并按需 |
| `REQUEST_INSTALL_PACKAGES` | 用户主动安装应用更新 | 点击安装时 | 使用浏览器/手动更新 | 是 | 是 | 保留并按需 |
| `CAMERA`（由 `mobile_scanner` 合并声明） | 课表「扫码同步到网页」和宿舍设备（含吹风机）实时扫码；声明后 `image_picker` 拍照也会先申请相机权限 | 用户打开扫码页或拍照时 | 扫码页提示开启权限，也可从相册识别；拍照不可用时仍可从相册选择 | 按需 | 按需 | 保留并按需；`android.hardware.camera` 为非必需特性 |
| `ACCESS_COARSE_LOCATION` / `ACCESS_FINE_LOCATION` | 校园猫现场拍摄前后各一次前台定位；Android 版应用内胖乖吹风机确认下单前一次前台定位 | 本人点“定位并拍照”，或确认下单时 | 拒绝或精度不足时改用含拍摄地的原图，不能免校验投稿；胖乖下单可不附坐标继续提交，由平台决定是否受理。均不请求后台定位 | 按需 | 按需 | geolocator；浏览地图和单纯扫码不申请 |
| `READ_MEDIA_IMAGES`/Photo Picker | 图片选择 | 用户选择图片时 | 选择器降级 | 是 | 是 | 普通帖子、文章插图与替换、校园助手在点选图时申请，仅在应用内展示获准访问的照片，拒绝后可改用系统选择器。其他入口优先 Photo Picker |
| `READ_MEDIA_VIDEO` | 当前未核验到真实视频功能 | 不应请求 | 无 | 否 | 否 | 待确认后删除 |
| `usesCleartextTraffic` | 本地联调 | Debug | Release 默认禁止明文 | 是 | 否 | 分离配置 |
