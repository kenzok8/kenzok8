#!/bin/sh
# One-key manager for the kenzok8 OpenWrt plugins and package feed.
# Works on OpenWrt 24.10 (opkg) and 25.12 (apk) with busybox ash.
# Run without arguments for a menu, or see usage() for the commands.

set -u

FEED="https://down.dllkids.xyz/openwrt-feed"
GH_PROXY="${GH_PROXY-https://gh-proxy.com/}"
REPO_CDN="https://cdn.jsdelivr.net/gh/kenzok8"
BTF_URL="https://github.com/kenzok8/vmlinux-btf/releases/download/latest"
USQUE_URL="https://github.com/kenzok8/openwrt-usque/releases/latest/download"

# Pinned feed keys: a downloaded key must match before it is trusted
APK_KEY_SHA="ea9dd08b41e6b0fc7ffda166a89b2b4904ad5607bf77d82c9f7f2a54e63a8948"
OPKG_KEY_SHA="216565b4d2c50f90da39ee1b19f1c6d2de0392c0043ca9bea311ac831a44779e"
OPKG_KEY_ID="f2a0779946829e7a"

PLUGINS="clashoo daede honk honkloom tower usque adguardhome"
CRONTAB=/etc/crontabs/root
PM=""; SDK=""; ARCH=""; KERNEL=""; TMP=""; FEED_STATE=""; PURGE=0; NO_BTF=0

# ---- plugin table ----
desc() {
  case "$1" in
    clashoo) echo "科学上网：mihomo / sing-box 双内核，支持订阅，新手推荐" ;;
    daede) echo "科学上网：dae / daed，eBPF 内核级转发，性能高" ;;
    honk) echo "科学上网：honk，eBPF 内核级转发，要求内核较新" ;;
    honkloom) echo "honk / dae 的网页控制面板，要先装 honk 或 daede，端口 2027" ;;
    tower) echo "订阅管理：合并多个机场订阅，转换成各种客户端格式" ;;
    usque) echo "免费的 Cloudflare WARP 网络出口" ;;
    adguardhome) echo "全屋去广告：AdGuard Home 的管理界面，核心在页面里下载" ;;
  esac
}
# The first package marks the plugin as installed
packages() {
  case "$1" in
    clashoo) echo "clashoo luci-app-clashoo luci-i18n-clashoo-zh-cn" ;;
    daede) echo "luci-app-daede daed dae" ;;
    honk) echo "honk luci-app-honk" ;;
    tower) echo "tower luci-app-tower" ;;
    usque) echo "usque luci-app-usque" ;;
    adguardhome) echo "luci-app-adguardhome" ;;
    *) echo "$1" ;;
  esac
}
services() {
  case "$1" in
    daede) echo "dae daed" ;;
    adguardhome) echo AdGuardHome ;;
    clashoo|honk|honkloom|tower|usque) echo "$1" ;;
  esac
}
config_paths() {
  case "$1" in
    clashoo) echo "/etc/config/clashoo /etc/clashoo /usr/share/clashoo /usr/share/clashbackup" ;;
    daede) echo "/etc/config/daede /etc/config/dae /etc/config/daed /etc/dae /etc/daed" ;;
    honk) echo "/etc/config/honk /etc/honk /etc/.honk-preupgrade /etc/honk-pre-reset" ;;
    honkloom) echo "/etc/honkloom" ;;
    tower) echo "/etc/config/tower /etc/tower" ;;
    usque) echo "/etc/config/usque /etc/usque" ;;
    adguardhome) echo "/etc/config/AdGuardHome /etc/AdGuardHome.yaml /etc/AdGuardHome" ;;
  esac
}
temp_paths() {
  case "$1" in
    clashoo) echo "/tmp/clashoo /tmp/clashoo-install /tmp/clashoo_*" ;;
    daede) echo "/tmp/daede-* /tmp/luci-app-daede.* /tmp/dae-validate.dae /var/log/dae /var/log/daed /usr/share/luci-app-daede" ;;
    honk) echo "/tmp/honk-* /tmp/.honk-upd-* /tmp/luci-app-honk.* /usr/share/luci-app-honk" ;;
    honkloom) echo "/usr/share/honkloom" ;;
    adguardhome) echo "/tmp/AdGuardHome.log /usr/share/AdGuardHome" ;;
  esac
}
cron_key() {
  case "$1" in
    clashoo) echo /usr/share/clashoo/ ;;
    daede|honk) echo "luci-app-$1" ;;
    adguardhome) echo AdGuardHome ;;
  esac
}

# ---- output and input ----
say() { printf '%s\n' "$*"; }
good() { printf '✔ %s\n' "$*"; }
warn() { printf '! %s\n' "$*" >&2; }
fail() { printf '✘ %s\n' "$*" >&2; }
die() { fail "$*"; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# With "wget | ash" stdin is the script itself, so answers must come from the terminal
has_tty() { (: </dev/tty) 2>/dev/null; }
ask() {
  printf '%s' "$2"
  if has_tty; then IFS= read -r "$1" </dev/tty; else IFS= read -r "$1"; fi
}
confirm() {
  has_tty || return 1
  answer=""; ask answer "$1 [y/N] " || return 1
  case "$answer" in y|Y|yes|YES) return 0 ;; esac
  return 1
}

# ---- download ----
fetch() {
  if have curl; then
    curl -fsSL --connect-timeout 10 --speed-limit 10000 --speed-time 30 "$1" -o "$2" 2>/dev/null && return 0
  else
    wget -T 30 -qO "$2" "$1" 2>/dev/null && return 0
  fi
  rm -f "$2"
  return 1
}
fetch_mirror() { { [ -n "$GH_PROXY" ] && fetch "$GH_PROXY$1" "$2"; } || fetch "$1" "$2"; }
# Checksums come from GitHub first: a mirror must not vouch for its own files
fetch_sums() { fetch "$1" "$2" || { [ -n "$GH_PROXY" ] && fetch "$GH_PROXY$1" "$2"; }; }
sha_ok() { [ "$(sha256sum "$1" 2>/dev/null | cut -d' ' -f1)" = "$2" ]; }

# ---- system ----
detect() {
  [ "$(id -u)" = 0 ] || die "请用 root 运行"
  if have apk; then PM=apk; SDK=25.12
  elif have opkg; then PM=opkg; SDK=24.10
  else die "没找到 apk 或 opkg，这个脚本只支持 OpenWrt"; fi
  ARCH="$(sed -n "s/^DISTRIB_ARCH=['\"]\([^'\"]*\)['\"].*/\1/p" /etc/openwrt_release 2>/dev/null | head -n1)"
  if [ -z "$ARCH" ] && [ $PM = opkg ]; then
    ARCH="$(opkg print-architecture | awk '$2!="all" && $2!="noarch" && $3+0>b {b=$3+0; a=$2} END {print a}')"
  fi
  [ -n "$ARCH" ] || die "认不出设备架构（/etc/openwrt_release 里没有 DISTRIB_ARCH）"
  KERNEL="$(uname -r)"; KERNEL="${KERNEL%%-*}"
}
kernel_at_least() {
  echo "$KERNEL" | awk -F. -v a="$1" -v b="$2" -v c="$3" \
    '{exit !($1*1000000+$2*1000+$3 >= a*1000000+b*1000+c)}'
}
btf_ready() { [ -r /sys/kernel/btf/vmlinux ] || [ -s /usr/lib/debug/boot/vmlinux ]; }

# ---- package manager ----
version() {
  if [ $PM = apk ]; then apk list -I "$1" 2>/dev/null | awk -v p="$1-" 'index($1,p)==1 && substr($1,length(p)+1) ~ /^[0-9]/ {print substr($1,length(p)+1); exit}'
  else opkg list-installed "$1" | awk -v p="$1" '$1==p {print $3; exit}'; fi
}
installed() { [ -n "$(version "$1")" ]; }
# OpenWrt ships another luci-app-adguardhome versioned like 26.353.78055; that one is not ours
FOREIGN='[0-9]{2}\.[0-9]{3}\.'
foreign() { [ "$1" = luci-app-adguardhome ] && version "$1" | grep -qE "^$FOREIGN"; }
installed_of() { for q in $(packages "$1"); do installed "$q" && ! foreign "$q" && printf '%s ' "$q"; done; }
# daede counts as installed when only a core is left, so it can still be removed
plugin_installed() { [ -n "$(installed_of "$1")" ]; }
upgradable() {
  if [ "$1" = luci-app-adguardhome ]; then
    v="$(feed_version "$1")"; [ -z "$v" ] || [ "$v" = "$(version "$1")" ] || echo "$v"
    return
  fi
  if [ $PM = apk ]; then apk list -u "$1" 2>/dev/null | awk -v p="$1-" 'index($1,p)==1 && substr($1,length(p)+1) ~ /^[0-9]/ {print substr($1,length(p)+1); exit}'
  else opkg list-upgradable 2>/dev/null | awk -v p="$1" '$1==p {print $5; exit}'; fi
}
available() {
  if [ $PM = apk ]; then apk list "$1" 2>/dev/null | grep -q "^$1-[0-9]"
  else opkg list "$1" 2>/dev/null | grep -q "^$1 - "; fi
}
# Install missing packages and upgrade the rest. Success is judged by the result:
# apk also returns an error for unrelated packages that were already broken.
pm_install() {
  : >"$TMP/log"
  if [ $PM = apk ]; then
    apk add -u "$@" >>"$TMP/log" 2>&1
  else
    new=""; old=""
    for q in "$@"; do if installed "$q"; then old="$old $q"; else new="$new $q"; fi; done
    # shellcheck disable=SC2086
    [ -z "$new" ] || opkg install $new >>"$TMP/log" 2>&1
    # shellcheck disable=SC2086
    [ -z "$old" ] || opkg upgrade $old >>"$TMP/log" 2>&1
  fi
  bad=""
  for q in "$@"; do { installed "$q" && [ -z "$(upgradable "$q")" ]; } || bad="$bad $q"; done
  [ -z "$bad" ] && return 0
  fail "没装好：${bad# }"
  tail -n 15 "$TMP/log" >&2
  if grep -q 'kmod-' "$TMP/log"; then warn "缺内核模块（kmod）时，要换和当前内核 $KERNEL 匹配的固件或软件源"; fi
  return 1
}
pm_install_file() {
  if [ $PM = apk ]; then apk add --allow-untrusted "$@" >"$TMP/log" 2>&1; else opkg install "$@" >"$TMP/log" 2>&1; fi
}
pm_remove() {
  if [ $PM = apk ]; then apk del "$@" >"$TMP/log" 2>&1; return; fi
  # opkg refuses a package others still depend on, so go round until the order works out
  for _ in "$@"; do
    : >"$TMP/log"
    for q in "$@"; do ! installed "$q" || opkg remove "$q" >>"$TMP/log" 2>&1; done
  done
}

# ---- feed ----
feed_file() { if [ $PM = apk ]; then echo /etc/apk/repositories.d/customfeeds.list; else echo /etc/opkg/customfeeds.conf; fi; }
feed_files() {
  if [ $PM = apk ]; then ls /etc/apk/repositories /etc/apk/repositories.d/*.list 2>/dev/null
  else ls /etc/opkg/customfeeds.conf 2>/dev/null; fi
}
feed_line() { if [ $PM = apk ]; then echo "$FEED/$SDK/$ARCH/packages.adb"; else echo "src/gz dllkids_feed $FEED/$SDK/$ARCH"; fi; }
feed_configured() { grep -qxF "$(feed_line)" "$(feed_file)" 2>/dev/null; }
feed_drop_lines() {
  for f in $(feed_files); do
    grep -qF "$FEED" "$f" || continue
    grep -vF "$FEED" "$f" >"$TMP/feeds"
    cat "$TMP/feeds" >"$f"
  done
}
feed_key() {
  if [ $PM = apk ]; then key=/etc/apk/keys/dllkids-feed.pub.pem; name=dllkids-feed.pub.pem; sum=$APK_KEY_SHA
  else key=/etc/opkg/keys/$OPKG_KEY_ID; name=dllkids-feed.pub; sum=$OPKG_KEY_SHA; fi
  sha_ok "$key" "$sum" && return 0
  fetch "$FEED/keys/$name" "$TMP/key" || { fail "源的公钥下载失败"; return 1; }
  sha_ok "$TMP/key" "$sum" || { fail "源的公钥和内置指纹不一致，已停止"; return 1; }
  mkdir -p "${key%/*}" && cp "$TMP/key" "$key" && chmod 644 "$key"
}
feed_refresh() {
  if [ $PM = apk ]; then
    apk update >"$TMP/log" 2>&1
    ! grep -E 'ERROR|WARNING' "$TMP/log" | grep -qF "$FEED"
  else
    rm -f /var/opkg-lists/dllkids_feed
    opkg update >"$TMP/log" 2>&1
    [ -s /var/opkg-lists/dllkids_feed ]
  fi
}
# Version of a package in our own feed, ignoring every other feed
feed_version() {
  feed_configured || return 0
  if [ $PM = apk ]; then
    feed_line >"$TMP/only"
    apk list --repositories-file "$TMP/only" "$1" 2>/dev/null | grep -vE -- "-$FOREIGN" | sed -n "s/^$1-\([0-9][^ ]*\) .*/\1/p" | head -n1
  else feed_field "$1" Version; fi
}
feed_field() {
  # opkg may keep the list compressed
  { zcat /var/opkg-lists/dllkids_feed 2>/dev/null || cat /var/opkg-lists/dllkids_feed; } |
    awk -v p="$1" -v k="$2:" '$1=="Package:" {on=($2==p)} on && $1==k {print $2; exit}'
}
# Add the feed once per run and refresh the index
feed_add() {
  [ "$FEED_STATE" = ok ] && return 0
  [ "$FEED_STATE" = bad ] && return 1
  FEED_STATE=bad
  if ! feed_configured; then
    if [ $PM = apk ]; then index=packages.adb; else index=Packages.gz; fi
    fetch "$FEED/$SDK/$ARCH/$index" "$TMP/index" || { fail "更新源连不上，或没有 $SDK / $ARCH 的包"; return 1; }
    feed_key || return 1
    feed_drop_lines
    mkdir -p "$(dirname "$(feed_file)")"
    feed_line >>"$(feed_file)"
  else
    feed_key || return 1
  fi
  say "正在刷新软件包列表…"
  feed_refresh || { fail "更新源刷新失败"; tail -n 5 "$TMP/log" >&2; return 1; }
  FEED_STATE=ok
  good "更新源可用：$FEED/$SDK/$ARCH"
}
feed_remove() {
  feed_drop_lines
  if [ $PM = apk ]; then rm -f /etc/apk/keys/dllkids-feed.pub.pem
  else rm -f "/etc/opkg/keys/$OPKG_KEY_ID" /var/opkg-lists/dllkids_*; fi
  FEED_STATE=""
  good "更新源已移除，已装的插件不受影响"
}
feed_status() { if feed_configured; then good "更新源已添加：$FEED/$SDK/$ARCH"; else say "更新源未添加"; fi; }

# ---- install helpers ----
# dae and honk need kernel BTF. The feed and GitHub each keep only some kernel series,
# so use whichever matches: the exact version first, then the same series.
ensure_btf() {
  [ "${SKIP_BTF:-0}" = 1 ] && return 0
  btf_ready && return 0
  series="$(echo "$KERNEL" | cut -d. -f1,2)"
  say "内核没有自带 BTF，正在找匹配 $KERNEL 的包…"
  if [ $PM = apk ]; then v="$(apk list vmlinux-btf 2>/dev/null | sed -n 's/^vmlinux-btf-\([0-9.]*\)-r.*/\1/p' | head -n1)"; suffix="-r[0-9]*-$ARCH\\.apk"; prefix=vmlinux-btf-
  else v="$(opkg list vmlinux-btf | sed -n 's/^vmlinux-btf - \([0-9.]*\)-r.*/\1/p' | head -n1)"; suffix="-r[0-9]*_$ARCH\\.ipk"; prefix=vmlinux-btf_; fi
  file=""
  if [ "$v" != "$KERNEL" ] && fetch_sums "$BTF_URL/SHA256SUMS" "$TMP/btf"; then
    awk '{sub(/^(\*|\.\/)/, "", $2); print $1, $2}' "$TMP/btf" >"$TMP/btf.list"
    file="$(grep -E " $prefix$KERNEL$suffix\$" "$TMP/btf.list" | head -n1)"
    [ -n "$file" ] || [ "${v%.*}" = "$series" ] || file="$(grep -E " $prefix$series\\.[0-9]+$suffix\$" "$TMP/btf.list" | tail -n1)"
  fi
  if [ -n "$file" ]; then
    fetch_mirror "$BTF_URL/${file#* }" "$TMP/${file#* }" && sha_ok "$TMP/${file#* }" "${file%% *}" && pm_install_file "$TMP/${file#* }"
  elif [ "${v%.*}" = "$series" ]; then
    pm_install vmlinux-btf
  fi
  if btf_ready; then good "BTF 已就绪"; else NO_BTF=1; fi
}
# The repo's own installer can also download from GitHub, so use it when the feed is down
repo_install() {
  case "$1" in
    clashoo|daede|honk) repo="openwrt-$1" ;;
    honkloom) repo=HonkLoom ;;
    *) return 1 ;;
  esac
  warn "更新源不可用，改用 $repo 自己的安装脚本"
  fetch "$REPO_CDN/$repo@main/scripts/install.sh" "$TMP/repo.sh" && sh "$TMP/repo.sh" </dev/null && installed "$(packages "$1" | cut -d' ' -f1)"
}
# usque is not in the feed
install_usque() {
  fetch_sums "$USQUE_URL/SHA256SUMS-$SDK" "$TMP/usque" || { fail "usque 的校验清单下载失败"; return 1; }
  if [ $PM = apk ]; then match="-$ARCH\\.apk"; sep=-; else match="_($ARCH|all)\\.ipk"; sep=_; fi
  files=""; newest=1
  for q in usque luci-app-usque; do
    line="$(awk '{sub(/^(\*|\.\/)/, "", $2); print $1, $2}' "$TMP/usque" | grep -E " $q$sep[0-9].*$match\$" | head -n1)"
    [ -n "$line" ] || { fail "usque 没有 $ARCH 的包"; return 1; }
    file="${line#* }"; v="$(version "$q")"
    case "$file" in "$q$sep$v"[_-]*) [ -n "$v" ] || newest=0 ;; *) newest=0 ;; esac
    files="$files $file"
    echo "$line" >>"$TMP/usque.sums"
  done
  [ $newest = 0 ] || return 0
  set --
  for file in $files; do
    fetch_mirror "$USQUE_URL/$file" "$TMP/$file" || { fail "$file 下载失败"; return 1; }
    sha_ok "$TMP/$file" "$(awk -v f="$file" '$2==f {print $1; exit}' "$TMP/usque.sums")" || { fail "$file 校验失败"; return 1; }
    set -- "$@" "$TMP/$file"
  done
  pm_install_file "$@"
  installed usque && installed luci-app-usque && return 0
  fail "usque 没装好"; tail -n 15 "$TMP/log" >&2
  return 1
}
# Pin our build, or the same-named OpenWrt package with a higher version would win
install_adguardhome() {
  q=luci-app-adguardhome; want="$(feed_version $q)"
  [ -n "$want" ] || { fail "更新源没有 $ARCH 的 $q"; return 1; }
  [ "$(version $q)" != "$want" ] || return 0
  ! foreign $q || warn "将替换 OpenWrt 官方的同名插件"
  if [ $PM = apk ]; then apk add "$q=$want" >"$TMP/log" 2>&1
  else
    file="$(feed_field $q Filename)"
    fetch "$FEED/$SDK/$ARCH/$file" "$TMP/$file" && sha_ok "$TMP/$file" "$(feed_field $q SHA256sum)" || { fail "$file 下载或校验失败"; return 1; }
    opkg install --force-downgrade "$TMP/$file" >"$TMP/log" 2>&1
  fi
  [ "$(version $q)" = "$want" ] || { fail "没装好：$q"; tail -n 15 "$TMP/log" >&2; return 1; }
}
running() { for s in $(services "$1"); do [ -x "/etc/init.d/$s" ] && "/etc/init.d/$s" running >/dev/null 2>&1 && printf '%s ' "$s"; done; }
refresh_luci() {
  rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache
  [ ! -x /etc/init.d/rpcd ] || /etc/init.d/rpcd reload >/dev/null 2>&1
}

# ---- actions ----
do_install() {
  case "$1" in
    honk)
      if [ $PM = apk ]; then kernel_at_least 6 12 0 || { fail "honk 需要内核 6.12 以上，当前是 $KERNEL"; return 1; }
      else kernel_at_least 6 6 40 || { fail "honk 需要内核 6.6.40 以上，当前是 $KERNEL"; return 1; }; fi ;;
    usque) install_usque && refresh_luci; return $? ;;
  esac
  feed_add || { repo_install "$1"; return $?; }
  if [ "$1" = adguardhome ]; then install_adguardhome && refresh_luci; return $?; fi
  want="$(packages "$1")"
  # An update must not bring back a core the user removed
  [ "$2" != update ] || want="$(installed_of "$1")"
  for q in $want; do available "$q" || { fail "更新源没有 $ARCH 的 $q"; return 1; }; done
  case "$1" in daede|honk) ensure_btf ;; esac
  was="$(running "$1")"
  # shellcheck disable=SC2086
  pm_install $want || return 1
  for s in $was; do "/etc/init.d/$s" running >/dev/null 2>&1 || "/etc/init.d/$s" start >/dev/null 2>&1; done
  refresh_luci
}
do_uninstall() {
  for s in $(services "$1"); do
    [ -x "/etc/init.d/$s" ] || continue
    "/etc/init.d/$s" stop >/dev/null 2>&1
    "/etc/init.d/$s" disable >/dev/null 2>&1
  done
  # shellcheck disable=SC2046
  pm_remove $(installed_of "$1")
  left="$(installed_of "$1")"
  # Deleting files of an installed package corrupts the package database
  if [ -n "$left" ]; then
    fail "还有包没卸掉：$left（可能被其他插件依赖）"
    tail -n 8 "$TMP/log" >&2
    return 1
  fi
  k="$(cron_key "$1")"
  if [ -n "$k" ] && grep -qF "$k" "$CRONTAB" 2>/dev/null; then
    grep -vF "$k" "$CRONTAB" >"$TMP/cron"; cat "$TMP/cron" >"$CRONTAB"
    /etc/init.d/cron restart >/dev/null 2>&1
  fi
  # shellcheck disable=SC2046
  rm -rf $(temp_paths "$1")
  [ $PURGE = 0 ] || purge "$1"
  refresh_luci
}
purge() {
  if [ "$1" = usque ] && [ -e /etc/usque/config.json ] && [ "${ONEKEY_PURGE_USQUE_ACCOUNT:-0}" != 1 ]; then
    confirm "同时删除 usque 账号吗？删除后要重新注册" || { warn "已保留 usque 账号和配置"; return 0; }
  fi
  for path in $(config_paths "$1"); do rm -rf "$path" "$path-opkg" "$path.apk-new"; done
  # The core downloaded from the page is not owned by any package
  [ "$1" != adguardhome ] || installed adguardhome || rm -f /usr/bin/AdGuardHome
}
# run <install|update|uninstall> <plugins...>: one failure does not stop the rest
run() {
  action="$1"; shift
  done_list=""; bad_list=""
  for p in "$@"; do
    case "$action" in
      install) say ""; say "== 安装 $p（$(desc "$p")）" ;;
      *) plugin_installed "$p" || { say "$p 没有安装，跳过"; continue; }
         say ""; if [ "$action" = update ]; then say "== 更新 $p"; else say "== 卸载 $p"; fi ;;
    esac
    before="$(plugin_version "$p")"
    if [ "$action" = uninstall ]; then do_uninstall "$p"; else do_install "$p" "$action"; fi
    if [ $? = 0 ]; then
      done_list="$done_list $p"
      now="$(plugin_version "$p")"
      if [ "$action" = uninstall ]; then
        if [ $PURGE = 1 ]; then good "$p 已卸载，配置已删除"; else good "$p 已卸载，配置保留"; fi
      elif [ "$before" = "$now" ]; then good "$p 已是最新：$now"
      else good "$p：${before:-未安装} → $now"; fi
    else bad_list="$bad_list $p"; fi
  done
  say ""
  [ -z "$done_list" ] || good "完成：${done_list# }"
  [ $NO_BTF = 0 ] || warn "没找到匹配内核 $KERNEL 的 BTF，dae / honk 起不来。请到 github.com/kenzok8/vmlinux-btf 反馈"
  if [ "$action" = install ]; then
    n=0; for p in clashoo daede honk; do plugin_installed "$p" && n=$((n+1)); done
    [ $n -lt 2 ] || warn "clashoo、daede、honk 都是透明代理，同时只能启用一个"
  fi
  [ -z "$bad_list" ] || { fail "失败：${bad_list# }"; return 1; }
}

# ---- status, search, backup ----
plugin_version() {
  if [ "$1" = daede ]; then
    out=""
    for q in $(installed_of daede); do out="$out${out:+ / }${q#luci-app-} $(version "$q")"; done
    say "$out"
  else version "$(packages "$1" | cut -d' ' -f1)"; fi
}
status() {
  i=0
  for p in $PLUGINS; do
    i=$((i+1)); v="$(plugin_version "$p")"
    printf '  %s. %-12s %s\n' $i "$p" "$(desc "$p")"
    [ -n "$v" ] || continue
    state=已停止; [ -z "$(running "$p")" ] || state=运行中
    more=""; for q in $(installed_of "$p"); do n="$(upgradable "$q")"; [ -z "$n" ] || more="$more  可更新 $q $n"; done
    printf '     %-12s └ 已安装 %s，%s%s\n' "" "$v" "$state" "$more"
  done
}
doctor() {
  say "系统    OpenWrt $SDK（$PM） $ARCH"
  if btf_ready; then say "内核    $KERNEL，有 BTF"; else say "内核    $KERNEL，没有 BTF（dae / honk 需要，安装时会自动补）"; fi
  say "空间    / 剩余 $(df -k / 2>/dev/null | awk 'END {printf "%d MB", $(NF-2)/1024}')，/tmp 剩余 $(df -k /tmp 2>/dev/null | awk 'END {printf "%d MB", $(NF-2)/1024}')"
  if fetch "$FEED/keys/dllkids-feed.pub" "$TMP/t"; then state=能连上; else state=连不上; fi
  if feed_configured; then say "更新源  $state，已添加"; else say "更新源  $state，未添加"; fi
  if fetch https://raw.githubusercontent.com/kenzok8/kenzok8/main/.gitignore "$TMP/t"; then say "GitHub  能直连"
  elif fetch "${GH_PROXY}https://raw.githubusercontent.com/kenzok8/kenzok8/main/.gitignore" "$TMP/t"; then say "GitHub  不能直连，加速站可用"
  else say "GitHub  连不上"; fi
  on=""
  for s in clashoo dae daed honk openclash nikki passwall passwall2 shadowsocksr homeproxy; do
    [ -x "/etc/init.d/$s" ] && "/etc/init.d/$s" running >/dev/null 2>&1 && on="$on $s"
  done
  on="${on# }"; say "代理    ${on:-没有在运行}"
  # shellcheck disable=SC2086
  set -- $on; [ $# -lt 2 ] || warn "同时运行了多个代理，会互相影响，请只留一个"
  return 0
}
search() {
  [ -n "$1" ] || { fail "请输入关键词"; return 1; }
  feed_add || return 1
  if [ $PM = apk ]; then apk list "*$1*" 2>/dev/null | awk '{print $1}' | sort -u
  else opkg list "*$1*" | awk -F' - ' '{print $1, $2}' | sort -u; fi >"$TMP/found"
  [ -s "$TMP/found" ] || { say "没找到包含 $1 的包"; return 1; }
  head -n 40 "$TMP/found"
  n="$(grep -c '' "$TMP/found")"; [ "$n" -le 40 ] || say "…共 $n 个，请换更具体的关键词"
}
install_other() {
  feed_add || return 1
  for q in "$@"; do available "$q" || { fail "找不到 $q，可以用 search 搜索"; return 1; }; done
  pm_install "$@" && refresh_luci && good "已安装：$*"
}
backup() {
  out="/root/kenzok8-backup-$(date +%Y%m%d-%H%M%S).tar.gz"
  : >"$TMP/files"
  for p in $PLUGINS; do
    plugin_installed "$p" || continue
    for path in $(config_paths "$p"); do
      # Only user data of clashoo; the rest of this directory belongs to the package
      [ "$path" != /usr/share/clashoo ] || path=/usr/share/clashoo/config
      # Geo data, caches and panels can be downloaded again
      [ ! -e "$path" ] || find "$path" -type f ! -path '*/dashboard*' ! -name '*.dat' ! -name '*.mmdb' ! -name '*.metadb' ! -name 'cache.db*' ! -name '*.log' >>"$TMP/files"
    done
  done
  [ -s "$TMP/files" ] || { fail "没有可备份的插件配置"; return 1; }
  sed -i 's#^/##' "$TMP/files"
  (umask 077; tar -czf "$out" -C / -T "$TMP/files") || { rm -f "$out"; fail "备份失败"; return 1; }
  good "已备份 $(grep -c '' "$TMP/files") 个文件到 $out"
  warn "里面有订阅和账号，不要发给别人"
}
restore() {
  [ -f "$1" ] || { fail "找不到备份文件：$1"; return 1; }
  tar -tzf "$1" >"$TMP/files" 2>/dev/null && [ -s "$TMP/files" ] || { fail "备份文件打不开"; return 1; }
  allowed=""
  for p in $PLUGINS; do for path in $(config_paths "$p"); do allowed="$allowed ${path#/}"; done; done
  # Refuse anything outside the plugins' own config paths
  awk -v list="$allowed" 'BEGIN {n=split(list, a, " ")}
    {ok=0; for (i=1; i<=n; i++) if ($0==a[i] || index($0, a[i] "/")==1) ok=1; if (!ok || $0 ~ /(^|\/)\.\.(\/|$)/) bad=1}
    END {exit bad}' "$TMP/files" || { fail "备份里有不属于插件配置的文件，没有恢复"; return 1; }
  if tar -tvzf "$1" | grep -qv '^-'; then fail "备份里有链接或特殊文件，没有恢复"; return 1; fi
  if has_tty; then confirm "会覆盖现有的插件配置，继续吗？" || return 0; fi
  tar -xzf "$1" -C / || { fail "恢复失败"; return 1; }
  for p in $PLUGINS; do for s in $(running "$p"); do "/etc/init.d/$s" restart >/dev/null 2>&1; done; done
  good "已恢复 $(grep -c '' "$TMP/files") 个文件，运行中的插件已重启"
}

# ---- selection and menu ----
# pick <words>: numbers, names or "all" -> PICKED (plugins) and OTHER (package names)
pick() {
  PICKED=""; OTHER=""; chosen=""
  for w in $(echo "$*" | tr ',，' '  '); do
    case "$w" in
      a|all) chosen="$PLUGINS" ;;
      [1-9]) w="$(echo "$PLUGINS" | cut -d' ' -f"$w")"; [ -n "$w" ] || { fail "没有这个编号"; return 1; }; chosen="$chosen $w" ;;
      *) case " $PLUGINS " in *" $w "*) chosen="$chosen $w" ;; *) OTHER="$OTHER $w" ;; esac ;;
    esac
  done
  for p in $PLUGINS; do case " $chosen " in *" $p "*) PICKED="$PICKED $p" ;; esac; done
  [ -n "$PICKED$OTHER" ]
}
choose() {
  say ""; status
  line=""; ask line "$1（可多选，如 1 3，a=全部，回车返回）：" || return 1
  [ -n "$line" ] || return 1
  pick "$line" || return 1
  [ -z "$OTHER" ] || { fail "不认识：${OTHER# }"; return 1; }
}
menu() {
  while :; do
    cat <<MENU

===== kenzok8 插件管理 =====
  1. 安装插件
  2. 更新插件
  3. 卸载插件
  4. 查看状态
  5. 添加更新源
  6. 移除更新源
  7. 搜索并安装其他包
  8. 备份配置
  9. 恢复配置
 10. 环境检查
  0. 退出
MENU
    c=""; ask c "请选择：" || { say ""; return 0; }
    PURGE=0
    # shellcheck disable=SC2086
    case "$c" in
      1) choose "安装哪些" && run install $PICKED ;;
      2) feed_add; choose "更新哪些" && run update $PICKED ;;
      3) if choose "卸载哪些"; then
           ! confirm "同时删除配置吗？不删的话重装后还能用" || PURGE=1
           run uninstall $PICKED
         fi ;;
      4) status ;;
      5) feed_add ;;
      6) feed_remove ;;
      7) w=""; ask w "关键词：" && search "$w" && { w=""; ask w "要安装的包名（回车返回）：" && [ -n "$w" ] && install_other $w; } ;;
      8) backup ;;
      9) ls /root/kenzok8-backup-*.tar.gz 2>/dev/null; w=""; ask w "备份文件路径（回车返回）：" && [ -n "$w" ] && restore "$w" ;;
      10) doctor ;;
      0|q) return 0 ;;
      *) warn "没有这个选项" ;;
    esac
  done
}
usage() {
  cat <<'USAGE'
用法：install.sh [命令] [插件…]      不带参数打开菜单

  install   插件…|all            安装（已安装的会更新），也可以写源里的其他包名
  update    [插件…|all]          更新，不写插件就更新全部已安装的
  uninstall 插件…|all [--purge]  卸载，--purge 同时删除配置
  feed      add|remove|status    添加 / 移除 / 查看更新源
  list                           查看安装状态
  search    关键词               搜索软件包
  backup                         备份插件配置到 /root
  restore   备份文件             恢复配置
  doctor                         环境检查

插件：
USAGE
  for p in $PLUGINS; do printf '  %-12s %s\n' "$p" "$(desc "$p")"; done
}

main() {
  cmd="${1:-menu}"; [ $# = 0 ] || shift
  case "$cmd" in -h|--help|help) usage; exit 0 ;; esac
  detect
  TMP="$(mktemp -d /tmp/kenzok8.XXXXXX)" || die "无法创建临时目录"
  trap 'rm -rf "$TMP"' EXIT
  trap 'exit 130' INT TERM
  words=""
  for w in "$@"; do if [ "$w" = --purge ]; then PURGE=1; else words="$words $w"; fi; done
  [ $PURGE = 0 ] || [ "$cmd" = uninstall ] || die "--purge 只能用于 uninstall"
  # shellcheck disable=SC2086
  case "$cmd" in
    menu) menu ;;
    install)
      pick $words || { usage; exit 1; }
      rc=0
      [ -z "$PICKED" ] || run install $PICKED || rc=1
      [ -z "$OTHER" ] || install_other $OTHER || rc=1
      exit $rc ;;
    update|uninstall)
      [ -n "$words" ] || [ "$cmd" = uninstall ] || words=all
      case " $words " in *" all "*)
        words=""; for p in $PLUGINS; do ! plugin_installed "$p" || words="$words $p"; done
        [ -n "$words" ] || { say "没有已安装的插件"; exit 0; } ;;
      esac
      pick $words || { usage; exit 1; }
      [ -z "$OTHER" ] || die "不认识的插件：${OTHER# }"
      run "$cmd" $PICKED ;;
    feed)
      case "${words# }" in
        add) feed_add ;; remove) feed_remove ;; status|"") feed_status ;;
        *) usage; exit 1 ;;
      esac ;;
    list|status) status ;;
    search) search "${words# }" ;;
    backup) backup ;;
    restore) restore "${words# }" ;;
    doctor) doctor ;;
    *) fail "没有这个命令：$cmd"; usage; exit 1 ;;
  esac
}

main "$@"
