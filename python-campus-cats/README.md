# 校园猫档案服务

在沈理校园 App 的「校园 → 校园服务 → 校园猫档案」可以浏览图鉴和公开照片。识猫、投票与目击审核沿用主站账号，Go 验证身份，Python 负责识别和业务写入。档案、目击、投票、审核记录及识别队列存于校园猫专用 PostgreSQL。照片文件保存在团队配置的私有媒体目录。

## 准备识别模型

从 `python-campus-cats` 目录使用 Python 3.12 或以上版本运行：

```bash
python install_models.py
python install_models.py --check
```

安装脚本把 YOLOv8n（找猫）和量化 DINOv2-small（检索参考照）放进源码目录的 `models/`，核对两份文件的字节数和 SHA-256。离线部署可把同一套权重放在离线目录，再运行 `python install_models.py --source-dir /path/to/weights`。模型权重随本地目录和镜像交付，新克隆通过脚本补齐。第三方条款由对应模型的发布方提供，重新分发前核对 YOLOv8n 的 Ultralytics 许可和 DINOv2 发布页。[YOLOv8n 权重来源](https://huggingface.co/salim4n/yolov8n-detect-onnx) · [DINOv2-small 权重来源](https://huggingface.co/Xenova/dinov2-small)

## 准备团队数据

已接入沈理校园的 `campuscats.db` 可直接迁入专用 PostgreSQL。迁移演练、切换和回退步骤见[校园猫 PostgreSQL 迁移与回退](POSTGRES_MIGRATION.md)。原独立 CampusCats 图鉴按下面的筛选流程准备 SQLite 中转库，再执行 PostgreSQL 导入。

在隔离环境中，以团队确认可公开的猫只编号运行一次导入。源目录使用独立 CampusCats 数据备份。目标目录必须是新目录，部署前检查图鉴、详情及缩略图，随后交给容器用户 UID `10001` 读取。

```bash
cd python-campus-cats
python -m pip install -r requirements.txt 'onnxruntime>=1.20,<2' 'opencv-python-headless>=4.10,<6'
python import_atlas.py --source-db /secure/cats/campus.sqlite3 \
  --source-media /secure/cats/media --target-dir /srv/team/campus-cats-v1 \
  --cat-id 1 --cat-id 2
```

示例编号需要替换为实际批准的档案。导入保留档案和人工审核目击的编号，重做公开裁剪照和缩略图。旧账号、原始照片、照片备注和精确坐标留在原备份。先备份源数据库及媒体，导入故障时保留源备份并使用新的目标目录重跑。安装检测器和编码器时，在运行导入命令的环境中使用与部署相同的模型文件，确保查询和参考照片的特征版本一致。

## 使用 Docker Compose 部署

采用团队主站的 `/cats` 路径作为首版图鉴入口。上线时使用现有发布流程和同一 Compose 项目，在原 Compose 参数后追加 `-f docker-compose.campus-cats.yml`。将这些值填入团队服务器的环境配置。

| 设置 | 用途 |
| --- | --- |
| `CAMPUS_CATS_DATA_PATH` | 团队服务器上的图鉴目录，例如 `/srv/team/campus-cats-v1` |
| `CAMPUS_CATS_SERVICE_TOKEN` | Go 与 Python 共享的随机内部令牌 |
| `CAMPUS_CATS_DATABASE_URL` | Python 专用 PostgreSQL 连接地址。使用独立数据库和角色 |
| `AI_ENABLED`、`AI_BASE_URL` 与 `AI_API_KEY` | 沿用沈理校园的 AI 总开关、团队网关地址和服务端密钥。地址含版本前缀，例如团队网关的 `/v1` |
| `AI_VISION_MODEL` | 团队网关上已开通图片输入的模型别名。留空时运行本地初筛 |
| `CAMPUSCATS_DETECTOR` 与 `CAMPUSCATS_ENCODER` | 可选的模型路径覆盖。默认读取源码目录内已安装的两份权重 |

先渲染配置，再通过团队的发布流程启动。下列命令在当前生产发布说明下执行，沿用团队的其他 Compose 参数和环境。

```bash
docker compose -f docker-compose.yml -f docker-compose.campus-cats.yml config --quiet
```

确认渲染成功且模型校验通过后，用同一组 Compose 文件构建并启动 `server`、`python-campus-cats` 和 `nginx`。Python 的健康检查走容器内网。数据目录需要对 UID `10001` 开放读写，版本化 PostgreSQL 表结构在 Python 服务启动时应用。已有 SQLite 数据应在开放写入前导入。

## 使用学长项目的 systemd 部署

Go 由 `deploy/deploy-shenliyuan` 发布时，在同一主机安装 Python 服务。以下命令从团队已审核的发布版本仓库根目录运行，使用 Bash，需要服务器管理权限、Python 3.12 和 venv。将本版本服务代码放在 `/opt/shenliyuan/python-campus-cats`，程序目录须对服务账号可读。

```bash
sudo install -d -m 0755 /opt/shenliyuan/python-campus-cats
sudo cp -R python-campus-cats/. /opt/shenliyuan/python-campus-cats/
sudo python3.12 -m venv /opt/shenliyuan/python-campus-cats/.venv
sudo /opt/shenliyuan/python-campus-cats/.venv/bin/pip install \
  -r /opt/shenliyuan/python-campus-cats/requirements.txt \
  'onnxruntime>=1.20,<2' 'opencv-python-headless>=4.10,<6'
sudo install -m 0644 deploy/campus-cats/shenliyuan-campus-cats.service /etc/systemd/system/
```

将共享令牌、专用数据库连接地址和团队网关配置写入权限为 `0600` 的 `/etc/shenliyuan-campus-cats.env`。网关地址和密钥从团队现有密钥管理渠道取值。运行已部署目录的 `install_models.py --check`，确认模型已随源码复制并可读取。Go 的 `/opt/shenliyuan/.env` 需要相同的 `CAMPUS_CATS_SERVICE_TOKEN` 以及 `CAMPUS_CATS_INTERNAL_URL=http://127.0.0.1:8096`。

首次启动会创建私有状态目录。已有审核数据时，按迁移说明预先导入 PostgreSQL，并把迁移后的媒体目录安装到 `/var/lib/shenliyuan-campus-cats/media`，保留服务账号的读写权限。把仓库的 `nginx/sylulive-site-v5-deep-links.conf` 中的 `/cats/` 规则合入现有 HTTPS 站点，并保留原有的 `/api/` 代理。

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now shenliyuan-campus-cats
curl -fsS http://127.0.0.1:8096/health
sudo nginx -t && sudo systemctl reload nginx
```

按主项目 [正式发布步骤](../DEPLOY.md) 部署同一提交的 Go 服务，再进行下列验收。切换与回退按迁移说明执行，写入开放后保留新库及其媒体。

## 从公网验证手机会访问的路径

正式 Android 发布脚本默认使用主 API 所在域名的 `/cats`，部署在独立团队子域时可显式传入 `CAMPUS_CATS_BASE_URL`。检查首页返回 JSON，选择一个实际公开档案打开详情，再按首页提供的缩略图路径取图。健康检查只证明服务可访问，照片和内容还需要从团队域名核对。

```bash
curl -fsS https://sylulive.online/cats/api/home
curl -sS -o /dev/null -w '%{http_code}\n' https://sylulive.online/api/campus-cats/recognitions/latest
```

第二条在游客状态下预期返回 401。最后用测试账号在正式候选包里选图，确认上传、返回图鉴，再进入识别页查看同一个结果。检查团队云模型调用记录和识别页提示，区分云端已复核、超时和仅本地初筛。

## 接入团队 AI 网关

校园猫档案的统一 AI 出口使用服务端 `POST {AI_BASE_URL}/chat/completions`。请求由服务器按最后配置的模型名发出，`messages[0].content` 按顺序包含文字和 JPEG 数据地址，响应读取 `choices[0].message.content`。整图找猫、品种推测和候选比对共用这个入口。团队网关按自己的令牌记录调用用量，Python 在 PostgreSQL 中校验校园猫账号任务配额。若团队的正式入口使用其他路径、鉴权或按沈理校园账号统一扣费，按团队协议调整这一处适配和用量关联后联调。模型异常时继续给出本地初筛信息，并保持身份待确认。

## 自动归档与 24 小时投票

识别完成后，只要检测到猫且 Go 传入了登录用户，服务会把目击写入图鉴并按相似度做一次自动判定：

- 已有档案的相似度最高且达到 70%：自动归入该档案。
- 新建档案的概率最高且达到 80%：自动新建“校园猫 #N”。
- 其余情况：生成 24 小时投票，选项为该次候选（最多三只）与新建档案。截止时按票数最多结算，票数相同取模型概率较高者。

投票接口要求登录，和识猫共用 App 会话；投票列表、投票和照片读取的 401 只影响本次请求，不结束整个 App 会话。自动判定和投票结果写入审核记录。主站管理员从图鉴右上角进入「目击审核」，查看待审核照片并填写理由，确认归入档案或驳回。审核先完成时，同条目击的投票随事务关闭。

## 识别结果与运维

只检测到一只猫、裁剪图只找到一至两只候选且剩余处理时间充足时，服务可用整张照片补足三个送审名额，沿用同一次云端比对。多猫照片按框分别检索。云端没有选中的补充候选不会显示在页面上。图库参考照来自人工审核过的档案，宜优先补充另一日、另一角度的真实目击照。

本地模型找猫并从已审核照片提取候选，允许用同一只猫的另一拍摄日照片补充比对。云端给出可用的同猫结论时，页面显示“可能是”。本地初筛、无参考照片和模型未返回时，结果保持“暂未确认”。识别任务和待处理照片短期存入 PostgreSQL。各服务实例共用一个有效推理名额、四个等待名额及每账号 30 分钟六次的配额。任务完成或失败即清除任务原图，结果可查询至提交后 30 分钟。Go 重启后可按原账号查询。Python 重启后继续领取排队任务，被中断的运行中任务在 120 秒租约过期后标记失败并提示重新选图。归档媒体另按业务规则保留。

验证时在本目录运行 `python -m unittest -v test_service test_archive`。设置可丢弃的 `CAMPUS_CATS_TEST_DSN` 后，同一命令执行 PostgreSQL 并发用例。Go 检查从服务目录运行 `go test ./cmd -run '^TestCampusCats'`。

识别模块沿用 CampusCats 的 `d740128` 版 Python 检测和候选代码。模型版本与生产图鉴索引一起维护，更换编码器后用对应模型重新导入参考照片。
