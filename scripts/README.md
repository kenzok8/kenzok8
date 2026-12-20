# kenzok8 插件一键脚本

在 OpenWrt 24.10（opkg）或 25.12（apk）上安装、更新、卸载 kenzok8 的插件，也可以只添加更新源。需要 root。

## 打开菜单

```sh
wget -O /tmp/k8.sh https://cdn.jsdelivr.net/gh/kenzok8/kenzok8@main/scripts/install.sh && ash /tmp/k8.sh
```

没有 `wget` 就用 `curl -fsSL 网址 -o /tmp/k8.sh`。

## 插件

| 编号 | 名称 | 用途 |
|---|---|---|
| 1 | `clashoo` | 科学上网：mihomo / sing-box 双内核，支持订阅，新手推荐 |
| 2 | `daede` | 科学上网：dae / daed，eBPF 内核级转发，性能高 |
| 3 | `honk` | 科学上网：honk，eBPF 内核级转发。25.12 要求内核 6.12 以上，24.10 要求 6.6.40 以上 |
| 4 | `honkloom` | honk / dae 的网页控制面板，要先装 honk 或 daede，端口 2027 |
| 5 | `tower` | 订阅管理：合并多个机场订阅，转换成各种客户端格式 |
| 6 | `usque` | 免费的 Cloudflare WARP 网络出口 |
| 7 | `adguardhome` | 全屋去广告：AdGuard Home 的管理界面，核心在页面里下载 |

clashoo、daede、honk 都是透明代理，可以都装，但同时只能启用一个。

## 直接用命令

```sh
ash /tmp/k8.sh install clashoo            # 安装一个，已安装的会更新
ash /tmp/k8.sh install daede tower        # 安装多个，也可以写编号：install 2 5
ash /tmp/k8.sh install luci-theme-argon   # 安装源里的其他包
ash /tmp/k8.sh update                     # 更新全部已安装的插件
ash /tmp/k8.sh uninstall honk             # 卸载，保留配置
ash /tmp/k8.sh uninstall honk --purge     # 卸载并删除配置
ash /tmp/k8.sh feed add                   # 只添加更新源（移除用 feed remove）
ash /tmp/k8.sh list                       # 查看已安装的版本和可用更新
ash /tmp/k8.sh search argon               # 搜索软件包
ash /tmp/k8.sh backup                     # 备份插件配置到 /root
ash /tmp/k8.sh restore 备份文件           # 恢复配置
ash /tmp/k8.sh doctor                     # 检查内核、BTF、空间、网络和代理冲突
```

不想先下载，也可以一行装好：

```sh
wget -qO- https://cdn.jsdelivr.net/gh/kenzok8/kenzok8@main/scripts/install.sh | ash -s install clashoo
```

## 说明

- 包来自 `down.dllkids.xyz/openwrt-feed`，脚本会核对源的公钥指纹。usque 不在源里，从 GitHub 下载并校验 SHA-256。
- 源连不上时，clashoo、daede、honk、honkloom 会改用各自仓库的安装脚本。
- 内核没有 BTF 时，装 daede / honk 会自动补装匹配的 `vmlinux-btf`。
- 备份里有订阅和账号，不要发给别人。Geo 数据和面板文件可以重新下载，不在备份里。
- 删除 usque 配置会丢失账号，所以会再问一次。

| 环境变量 | 作用 |
|---|---|
| `GH_PROXY` | GitHub 加速前缀，默认 `https://gh-proxy.com/`，设为空则只直连 |
| `SKIP_BTF=1` | 不补装 BTF |
| `ONEKEY_PURGE_USQUE_ACCOUNT=1` | 用 `--purge` 卸载 usque 时直接删除账号，不再询问 |
