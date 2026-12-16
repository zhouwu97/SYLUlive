package staticassets

import "embed"

// 随服务端二进制交付，容器和单文件部署使用同一版资源。
//
//go:embed app-assets/v1/*
var AppAssets embed.FS
