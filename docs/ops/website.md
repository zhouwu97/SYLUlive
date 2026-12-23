# 官网部署

生产域名和机器地址以 [部署总入口的当前生产拓扑](../../DEPLOY.md#当前生产拓扑) 为准。

官网静态文件目录与 Flutter Web 构建产物隔离。生产官网使用 sylulive_site_v5 的完整发布包，通过 update-sylulive-site-v5 发布。

以下官网发布命令在香港执行：

~~~bash
sudo /usr/local/sbin/update-sylulive-site-v5 /tmp/sylulive_site_v5
~~~

发布前确认首页、静态资源、/.well-known/assetlinks.json 和团队深链存在；脚本会检查必要资源、Nginx 路由和 Flutter Web 特征。发布失败时保留上一版并恢复。

官网发布不应重启 Go 服务，也不应把 client/build/web 复制到官网目录。

## 网页网关

香港 `/etc/nginx/conf.d/sylulive.conf` 从 `/opt/sylulive-site-v5` 提供官网，从 `/var/www/sylulive/web` 提供 `/web/`。`/api/`、`/uploads/`、`/stickers/`、`/theme/`、`/cats/` 和公开法律文档路径转发到洛杉矶 Nginx；主题片段位于 `/etc/nginx/snippets/sylulive-theme-store-location.conf`。香港不启动 Go，也不再将这些请求转发本机 8080。

上游连接使用 HTTPS，连接地址取部署总入口中的洛杉矶 IP，TLS SNI 为 `api.sylulive.online`；开启 `proxy_ssl_verify`，使用系统 CA 验证证书。请求 Host 保留原域名，使同源 Cookie 和 Origin 校验保持一致。文件下载由洛杉矶完成授权及内部文件传输，香港只转发响应；两个网关的 internal 文件位置都不允许外部访问。

香港各代理位置把 `CF-Connecting-IP`、`X-Real-IP` 和 `X-Forwarded-For` 覆盖为实际客户端地址。洛杉矶 `/etc/nginx/conf.d/sylulive-real-ip.conf` 只额外信任香港网关的单个 IPv4 地址，沿用 `CF-Connecting-IP` 还原真实来源。不得信任任意来源传入的转发头，也不得把香港网关地址作为全部用户的来源。

修改网关前备份相关配置，先执行 `nginx -t` 再 reload。重载返回后须等待新 worker 接管，再检查目标请求；立即探测仍由旧 worker 接收的请求不能作为新配置已生效的证据。DNS 切换前，用 `curl --resolve` 指向香港验证首页、Web、公开 API、未登录 401、内部文件 404 和 APK Range 下载，并从两个出口核对真实来源及伪造头拒绝行为。

## HTTPS 续期

香港的 `sylulive.online` 证书只包含主域名和 `www`，使用 `/var/www/letsencrypt` 的 webroot 验证。续期配置保存 Nginx 校验及重载 hook，`certbot.timer` 管理自动续期。`paper` 沿用其独立证书。

洛杉矶证书包含 `api`、主域名和 `www`。香港 HTTP/HTTPS 的 `/.well-known/acme-challenge/` 优先读取本机 webroot；本机不存在的验证文件转发到洛杉矶 HTTP 入口，供洛杉矶现有 webroot 续期使用。该路径仅承载公开 ACME 验证文件，不转发到 Go。

切换后分别在两台机器执行：

~~~bash
sudo certbot renew --cert-name sylulive.online --dry-run --no-random-sleep-on-renew
~~~

香港验证重载 hook 时额外添加 `--run-deploy-hooks`。正式续期成功后保留新证书；仅回滚网页 DNS 和 Nginx 不要求恢复旧证书。
