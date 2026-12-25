#!/usr/bin/env bash
set -euo pipefail

# PonWrt-ZN504 Custom Package & Architecture Integration Script
# Integrates:
# - QWRT Recommended: Airoha PPE / EIP-93, CPUFreq, RAMFree, Diskman, TTYD, FileTransfer
# - QWRT Optional: Samba4, GecoosAC, WOL Ultra
# - Kahen Essence: Temperature RPC (/sbin/tempinfo), Footstrap Theme, Clean Feeds
# - LeoooChen Essence: Line-rate PPPoE / XG-PON offload & High Throughput Buffers
# - Momo: sing-box proxy only; Nikki/honk removed; Tailscale not used

echo "=== [PonWrt-ZN504] Preparing build dependencies and custom packages ==="

# 1. 用 Enceka 版 luci-app-airoha-npu 替换树内版本（原 rchen14b 1.0.1）
# Enceka 版 1.4.0：CPU 变频/温控持久化、PPE 按 MAC 下钻、WiFi 上行归属、零 fork 轮询；
# 仓库无 tag，钉在已验证的提交 6bfd387；构建时现拉，树内版本不再使用。
rm -rf ./package/luci-app-airoha-npu
echo "--> Cloning Enceka luci-app-airoha-npu (1.4.0 @ 6bfd387)..."
git clone https://github.com/Enceka/luci-app-airoha-npu.git ./package/luci-app-airoha-npu
(cd ./package/luci-app-airoha-npu && git checkout 6bfd3877bae156ce6376cedf307259eccd1693b2)
rm -rf ./package/luci-app-airoha-npu/.github ./package/luci-app-airoha-npu/screenshots
rm -f ./tmp/.packageinfo ./tmp/.config-package.in 2>/dev/null || true

# 1.5 用 Enceka 版 NPU 固件包替换树内版本（Moto-Pig-2 实验：修 5G 断连）
# Enceka 版：98KB rv32.bin + 三项 TDMA 保护（长度护栏/双核交接定序/入队硬件锁，默认全开），
# 钉在已验证的提交 4ca939ad；树内版本是 258KB rv32.bin，Makefile 没接保护脚本（patch_tdma_lock.py 是死文件）。
# 驱动补丁不动，只换固件包；包名不变，进镜像靠 an7581.mk 的设备默认包列表。
rm -rf ./package/firmware/airoha-en7581-mt7916-npu-firmware
echo "--> Cloning Enceka NPU firmware package (4ca939ad)..."
tmp_npu_fw="$(mktemp -d)"
git clone --branch wifi/offload-fixes --filter=blob:none --sparse https://github.com/Enceka/ponwrt.git "$tmp_npu_fw/ponwrt"
(cd "$tmp_npu_fw/ponwrt" && git sparse-checkout set package/firmware/airoha-en7581-mt7916-npu-firmware && git checkout 4ca939ad)
cp -a "$tmp_npu_fw/ponwrt/package/firmware/airoha-en7581-mt7916-npu-firmware" ./package/firmware/
rm -rf "$tmp_npu_fw"
# 校验：三个保护脚本齐全，且 rv32.bin 是 Enceka 的 98KB 版
for _f in tdma_length_guard pipeline_order tdma_enqueue_lock; do
    [ -f "./package/firmware/airoha-en7581-mt7916-npu-firmware/tools/${_f}.py" ] || { echo "Error: missing tools/${_f}.py" >&2; exit 1; }
done
_rv32_sha="$(sha256sum ./package/firmware/airoha-en7581-mt7916-npu-firmware/files/en7581_MT7916_npu_rv32.bin | cut -d' ' -f1)"
[ "$_rv32_sha" = "d74aa2f81214fda24725529a6000bb05c22c2da6f40dfd63f0c20ef067db08af" ] || { echo "Error: unexpected rv32.bin SHA256: $_rv32_sha" >&2; exit 1; }
echo "[OK] Enceka NPU firmware package in place (rv32.bin 98KB, TDMA guards present)"
rm -f ./tmp/.packageinfo ./tmp/.config-package.in 2>/dev/null || true

# 2. 清理历史遗留 Momo 组件
rm -rf ./package/luci-app-momo 2>/dev/null || true
echo "[OK] Momo package removed"

# 3.1 集成 MaoFan（猫点饭）主题与仪表盘 (maofan-data + luci-theme-maofan + luci-app-maofan)
# 上游 f4652bd8 已升 v1.3.0 并带 maofan-stun；定制保持只导入三件套（maofan-stun
# 在 release.config 里显式关掉），其余吸收上游的 stamp 校验与 maofan-upgrade.sh 权限。
MAOFAN_COMMIT="b462e42bf99ee4f79a8592eab0c0f06af734decb"  # huladabang/luci-theme-maofan v1.3.2
MAOFAN_STAMP="./package/maofan-data/.maofan-commit"
if [ ! -d "./package/maofan-data" ] || [ ! -d "./package/luci-theme-maofan" ] || [ ! -d "./package/luci-app-maofan" ] || [ "$(cat "$MAOFAN_STAMP" 2>/dev/null || true)" != "$MAOFAN_COMMIT" ]; then
    echo "--> Importing huladabang/luci-theme-maofan@${MAOFAN_COMMIT} (v1.3.2) packages..."
    tmp_maofan="$(mktemp -d)"
    git clone --depth 1 https://github.com/huladabang/luci-theme-maofan.git "$tmp_maofan/maofan"
    if ! git -C "$tmp_maofan/maofan" cat-file -e "${MAOFAN_COMMIT}^{commit}" 2>/dev/null; then
        git -C "$tmp_maofan/maofan" fetch --depth 1 origin "$MAOFAN_COMMIT"
    fi
    git -C "$tmp_maofan/maofan" checkout --detach "$MAOFAN_COMMIT"
    for pkg in maofan-data luci-theme-maofan luci-app-maofan; do
        if [ ! -f "$tmp_maofan/maofan/packages/$pkg/Makefile" ]; then
            echo "Error: missing packages/$pkg in luci-theme-maofan" >&2
            rm -rf "$tmp_maofan"
            exit 1
        fi
        rm -rf "./package/$pkg"
        cp -a "$tmp_maofan/maofan/packages/$pkg" "./package/$pkg"
    done
    printf '%s\n' "$MAOFAN_COMMIT" > "$MAOFAN_STAMP"
    chmod 0755 ./package/maofan-data/root/etc/init.d/maofan-collector \
        ./package/maofan-data/root/usr/libexec/maofan-run \
        ./package/maofan-data/root/usr/libexec/maofan-upgrade.sh \
        ./package/maofan-data/root/usr/libexec/rpcd/maofan 2>/dev/null || true
    chmod 0755 ./package/luci-theme-maofan/root/etc/uci-defaults/* 2>/dev/null || true
    rm -rf "$tmp_maofan"
    rm -f ./tmp/.packageinfo ./tmp/.config-package.in 2>/dev/null || true
fi
if [ -d "./package/maofan-data/root" ] && [ -f "./patches/06-maofan-collector-fast-conntrack-accounting.patch" ]; then
    if ! grep -q "fast_canon_ct_ip" "./package/maofan-data/root/usr/share/maofan/collector.uc" 2>/dev/null; then
        if patch -d ./package/maofan-data/root -p1 -N --fuzz=0 --dry-run < "./patches/06-maofan-collector-fast-conntrack-accounting.patch" >/dev/null 2>&1; then
            echo "--> Applying fast conntrack accounting patch to maofan-data..."
            patch -d ./package/maofan-data/root -p1 -N --fuzz=0 < "./patches/06-maofan-collector-fast-conntrack-accounting.patch"
        else
            echo "--> maofan collector already has canon cache, skipping patch 06"
        fi
    fi
fi

# 3. 集成 Kahen 精华：自动连接 autocore 温度检测至 LuCI 状态界面
if [ -f "./scripts/integrate-temperature.py" ]; then
    echo "--> Running temperature integration..."
    python3 ./scripts/integrate-temperature.py . || true
fi

# 4.1 确保 /sbin/tempinfo 与 /sbin/cpuusage 可执行权限，并将 LuCI getCPUUsage 指向分核采集脚本
chmod 0755 ./files/sbin/tempinfo ./files/sbin/cpuusage 2>/dev/null || true
if [ -f "./scripts/patch-luci-cpuusage.sh" ]; then
    echo "--> Patching LuCI getCPUUsage to per-core /sbin/cpuusage..."
    bash ./scripts/patch-luci-cpuusage.sh || true
fi

# 5. 集成 NNdroid 关键优化：EN7572 激光冷启动防抖 & LOID 补零方向与原始报文字节展示
TOP_DIR="$(pwd)"
if [ -d "./feeds/pon_drivers" ] && [ -f "$TOP_DIR/patches/01-pon-drivers-epon-laser-recovery.patch" ]; then
    echo "--> Applying EN7572 burst laser latch recovery patch to pon_drivers..."
    (cd feeds/pon_drivers && git apply --check "$TOP_DIR/patches/01-pon-drivers-epon-laser-recovery.patch" 2>/dev/null && git apply "$TOP_DIR/patches/01-pon-drivers-epon-laser-recovery.patch") || true
    ./scripts/feeds install -p pon_drivers -f || true
fi

if [ -d "./feeds/pon_drivers" ] && [ -f "$TOP_DIR/patches/05-pon-drivers-xgpon-rx-mbi-recovery.patch" ]; then
    if ! grep -q "xgpon_rx_overrun_recovery" "./feeds/pon_drivers/airoha-xpon/src/airoha-xpon-xgpon.c" 2>/dev/null; then
        echo "--> Applying XG-PON O5 RX MBI FIFO overrun recovery patch to pon_drivers..."
        (cd feeds/pon_drivers && git apply --check "$TOP_DIR/patches/05-pon-drivers-xgpon-rx-mbi-recovery.patch" && git apply "$TOP_DIR/patches/05-pon-drivers-xgpon-rx-mbi-recovery.patch")
    fi
    ./scripts/feeds install -p pon_drivers -f
fi

if [ -d "./feeds/pon_userspace" ] && [ -f "$TOP_DIR/patches/02-pon-userspace-loid-padding-wire-view.patch" ]; then
    echo "--> Applying LOID padding & wire byte preview patch to pon_userspace..."
    (cd feeds/pon_userspace && git apply --check "$TOP_DIR/patches/02-pon-userspace-loid-padding-wire-view.patch" 2>/dev/null && git apply "$TOP_DIR/patches/02-pon-userspace-loid-padding-wire-view.patch") || true
    ./scripts/feeds install -p pon_userspace -f || true
fi

if [ -d "./feeds/pon_userspace" ] && [ -f "$TOP_DIR/patches/03-pon-userspace-iptv-bridge-mac-fix.patch" ]; then
    echo "--> Applying IPTV bridge MAC flipping root-fix patch to pon_userspace..."
    (cd feeds/pon_userspace && git apply --check "$TOP_DIR/patches/03-pon-userspace-iptv-bridge-mac-fix.patch" 2>/dev/null && git apply "$TOP_DIR/patches/03-pon-userspace-iptv-bridge-mac-fix.patch") || true
    ./scripts/feeds install -p pon_userspace -f || true
fi

if [ -d "./feeds/pon_userspace" ] && [ -f "$TOP_DIR/patches/07-pon-userspace-ctc-preserve-all-vlans.patch" ]; then
    if ! grep -q "MAX_VLAN_OBJECTS" "./feeds/pon_userspace/airoha-pon-daemons/src/src/oam/ctc.rs" 2>/dev/null; then
        echo "--> Applying CTC OAM preserve-all-VLANs patch (upstream pon-userspace PR #14)..."
        (cd feeds/pon_userspace && git apply --check "$TOP_DIR/patches/07-pon-userspace-ctc-preserve-all-vlans.patch" && git apply "$TOP_DIR/patches/07-pon-userspace-ctc-preserve-all-vlans.patch")
    fi
    ./scripts/feeds install -p pon_userspace -f
fi

if [ -d "./feeds/pon_userspace" ] && [ -f "$TOP_DIR/patches/08-pon-userspace-huawei-omci-me.patch" ]; then
    if ! grep -q "CLASS_VENDOR_65346" "./feeds/pon_userspace/airoha-pon-daemons/src/src/omci/schema.rs" 2>/dev/null; then
        echo "--> Applying Huawei OLT OMCI vendor ME & ANI-G patch (upstream pon-userspace PR #17)..."
        (cd feeds/pon_userspace && git apply --check "$TOP_DIR/patches/08-pon-userspace-huawei-omci-me.patch" && git apply "$TOP_DIR/patches/08-pon-userspace-huawei-omci-me.patch")
    fi
    ./scripts/feeds install -p pon_userspace -f
fi

# 6.1 修复 LuCI Web 刷写系统在大配置保留压缩超过 5 秒时过早重连刷新页面问题
if [ -d "./feeds/luci" ] && [ -f "$TOP_DIR/patches/04-luci-flash-wait-offline-before-reconnect.patch" ]; then
    if ! grep -q "waitOfflineThenReconnect" "./feeds/luci/modules/luci-mod-system/htdocs/luci-static/resources/view/system/flash.js" 2>/dev/null; then
        echo "--> Applying LuCI flash wait-offline-before-reconnect patch..."
        (cd feeds/luci && git apply --check "$TOP_DIR/patches/04-luci-flash-wait-offline-before-reconnect.patch" && git apply "$TOP_DIR/patches/04-luci-flash-wait-offline-before-reconnect.patch")
    fi
    ./scripts/feeds install -p luci -f luci-mod-system
fi

# 6.2 修复 rtp2httpd init 脚本在未设置可选布尔字段时触发 BusyBox ash "out of range" 警告
RTP2HTTPD_INIT="./feeds/packages/net/rtp2httpd/files/rtp2httpd.init"
if [ -f "$RTP2HTTPD_INIT" ] && grep -q '\[ "\$val" -eq "1" \]' "$RTP2HTTPD_INIT"; then
    echo "--> Patching rtp2httpd init boolean comparisons..."
    sed -i \
        -e 's/\[ "\$val" -eq "1" \]/[ "${val:-0}" = "1" ]/' \
        -e 's/\[ "\$enabled" -eq "1" \]/[ "${enabled:-0}" = "1" ]/' \
        "$RTP2HTTPD_INIT"
    ./scripts/feeds install -p packages -f rtp2httpd || true
fi

# 6.3 禁用 Rust host 编译期 download-ci-llvm，并针对 aarch64 仅编 AArch64;X86 LLVM 后端（冷编译提速 ~75%）
RUST_MAKEFILE="./feeds/packages/lang/rust/Makefile"
if [ -f "$RUST_MAKEFILE" ]; then
    if grep -q 'llvm\.download-ci-llvm=true' "$RUST_MAKEFILE"; then
        echo "--> Disabling rust download-ci-llvm to avoid upstream CI artifact 404..."
        sed -i 's/llvm\.download-ci-llvm=true/llvm.download-ci-llvm=false/g' "$RUST_MAKEFILE"
    fi
    if ! grep -q 'llvm\.targets=AArch64;X86' "$RUST_MAKEFILE" && grep -q 'llvm\.download-ci-llvm=false' "$RUST_MAKEFILE"; then
        echo "--> Restricting host Rust LLVM targets to AArch64;X86 on aarch64..."
        python3 - "$RUST_MAKEFILE" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
old = "\t--set=llvm.download-ci-llvm=false \\\n"
new = (
    "\t--set=llvm.download-ci-llvm=false \\\n"
    "\t$(if $(CONFIG_aarch64),'--set=llvm.targets=AArch64;X86' '--set=llvm.experimental-targets=') \\\n"
)
if txt.count(old) == 1:
    p.write_text(txt.replace(old, new, 1), encoding="utf-8")
else:
    print(f"Warning: unexpected anchor count ({txt.count(old)}) in {p}", file=sys.stderr)
PY
    fi
fi

# 7. 规避 Airoha 架构下非必要 feed 循环依赖 (如无用的 squeezelite 音频)
if [ -L "./package/feeds/packages/squeezelite" ]; then
    rm -f "./package/feeds/packages/squeezelite"
fi

# =========================================================
# 8. 定制软件（Moto 与 Pig 共用；来自 pg-go/OpenWrt-AN758X HG5585F-Moto）
#    Momo（sing-box 内核，nikkinikki-org/OpenWrt-momo；honk 已去掉）。
#    只拉取 configs/release.config 第 8 节里 =y 的那几个；
#    feeds / 内核树已有的（natmap、upnp、iptv、usb-net、jq 等）不用拉。
# =========================================================
PKG_DIR="package/custom"
mkdir -p "$PKG_DIR"

clone() {  # clone <url> <dir> [branch]
  local url="$1" dir="$2" br="$3"
  [ -d "$dir" ] && { echo "已存在，跳过: $dir"; return 0; }
  echo "--- git clone $url -> $dir ---"
  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$dir" 2>&1 | tail -3
  else
    git clone --depth 1 "$url" "$dir" 2>&1 | tail -3
  fi
  if [ -d "$dir" ]; then
    echo "✅ 克隆成功: $dir"
    return 0
  fi
  echo "::error::克隆失败: $url"
  return 1
}

# --- EasyTier：easytier-noweb（预编译二进制）+ luci-app-easytier ---
# 源：EasyTier/luci-app-easytier（monorepo，拷出子目录；整仓丢进 package/custom
# 会让包名对不上）。本体不用 Rust 源码编译，Makefile 下载预编译二进制。
ET_TMP="$(mktemp -d)/easytier"
if ! clone https://github.com/EasyTier/luci-app-easytier "$ET_TMP" main; then
  echo "::error::EasyTier/luci-app-easytier 拉取失败，easytier-noweb / luci-app-easytier 会被 defconfig 剔除"
  exit 1
fi
for p in easytier-noweb luci-app-easytier; do
  if [ ! -f "$ET_TMP/$p/Makefile" ]; then
    echo "::error::$ET_TMP/$p/Makefile 不存在（上游改结构了？）"
    exit 1
  fi
  rm -rf "$PKG_DIR/$p"
  cp -a "$ET_TMP/$p" "$PKG_DIR/"
  echo "✅ 已拷贝: $p"
done
rm -rf "$ET_TMP"

# --- luci-app-harbor-file-pro（HarborFile Pro 文件管理）---
# 源：whzhni1/luci-app-harbor-file-pro。包在子目录 luci-app-harbor-file-pro/，
# 拷出子目录；纯 ucode 应用无编译，依赖 rpcd/ucode 系列标准包。
# 钉在 v1.1.5（2026-11-26 教训）：上游 main 的 2.0.0（commit 8f83d18）
# 把 Makefile 尾部的 $(eval $(call BuildPackage,...)) 删了，只留
# include luci.mk，结果 make prepare-tmpinfo 扫不到它，构建直接报错退出。
# 1.1.5 是 2026-11-23 成功构建过的版本；2.0.0 上游修好前别放开。
HB_TMP="$(mktemp -d)/harbor"
if ! clone https://github.com/whzhni1/luci-app-harbor-file-pro "$HB_TMP" v1.1.5; then
  echo "::error::whzhni1/luci-app-harbor-file-pro 拉取失败，luci-app-harbor-file-pro 会被 defconfig 剔除"
  exit 1
fi
if [ ! -f "$HB_TMP/luci-app-harbor-file-pro/Makefile" ]; then
  echo "::error::$HB_TMP/luci-app-harbor-file-pro/Makefile 不存在（上游改结构了？）"
  exit 1
fi
rm -rf "$PKG_DIR/luci-app-harbor-file-pro"
cp -a "$HB_TMP/luci-app-harbor-file-pro" "$PKG_DIR/"
echo "✅ 已拷贝: luci-app-harbor-file-pro"
rm -rf "$HB_TMP"

# --- luci-app-dufs（DUFS 文件服务器 LuCI 界面）---
# 源：pg-go/luci-app-dufs（用户自有项目，内嵌 aarch64 dufs 二进制）。
# 仓库根目录就是包体（Makefile 在根目录），整仓拷（去掉 .git）。
DF_TMP="$(mktemp -d)/dufs"
if ! clone https://github.com/pg-go/luci-app-dufs "$DF_TMP" main; then
  echo "::error::pg-go/luci-app-dufs 拉取失败，luci-app-dufs 会被 defconfig 剔除"
  exit 1
fi
if [ ! -f "$DF_TMP/Makefile" ]; then
  echo "::error::$DF_TMP/Makefile 不存在（上游改结构了？）"
  exit 1
fi
rm -rf "$PKG_DIR/luci-app-dufs"
cp -a "$DF_TMP" "$PKG_DIR/luci-app-dufs"
rm -rf "$PKG_DIR/luci-app-dufs/.git"
echo "✅ 已拷贝: luci-app-dufs"
rm -rf "$DF_TMP"

# feed 里已有同名 luci-app-dufs（ImmortalWrt luci feed），且 feeds install 在
# customize.sh 之前跑，所以构建时 custom 版与 feed 版同名并存，构建实际会用
# feed 版（界面无 https、无 ipv6 列表，已实证）。必须删掉 feed 版，只留 custom 版。
# 注意：package/feeds/luci/luci-app-dufs 是 feeds install 建的软链，
# rm -rf 不带尾斜杠只删链本身，不动 feed 源码。
rm -rf "package/feeds/luci/luci-app-dufs"
echo "✅ 已删除 feed 版 luci-app-dufs（只留 custom 版）"

# --- sing-box：编译时自动跟 SagerNet 最新正式版（2026-12-24 用户定）---
# 做法：直接改 feed 里的 Makefile（feeds/packages/net/sing-box/Makefile），
# 只改版本号+源码哈希，不拷包、不删软链。
# 2026-12-07 教训：拷到 package/custom/sing-box 会断掉相对引用
#   include ../../lang/golang/golang-package.mk（feed 里指向
#   feeds/packages/lang/golang/，custom 里变成不存在的 package/lang/golang/），
#   致 GO_ARCH_DEPENDS 为空，生成的 Kconfig 出现空的 depends on，
#   make defconfig 在 tmp/.config-package.in 报 syntax error，构建失败。
# 所以 feed 包一律原地改版，别往 package/custom 里拷。
# 自动更新：查 GitHub API 最新 release tag，下载 codeload tarball 算 sha256。
# 查不到/下载失败时回退到已验证的 1.14.8，不让网络问题挂掉整个构建。
# 注意：新版若与 feed 的 100-use-system-libcronet.patch 冲突，构建会在
# sing-box prepare 阶段失败，届时看日志再处理。
SB_MAKEFILE="feeds/packages/net/sing-box/Makefile"
if [ ! -f "$SB_MAKEFILE" ]; then
  echo "::error::feed 里找不到 sing-box（$SB_MAKEFILE 不存在）"
  exit 1
fi
SB_VERSION="1.14.8"
SB_HASH="253d963ad2a3faca734a0fdb83eaa4fcb56b904617f2da40a52a1b05123a03b2"
_sb_tag="$(curl -fsSL ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} https://api.github.com/repos/SagerNet/sing-box/releases/latest 2>/dev/null | sed -n 's/.*"tag_name": *"v\([0-9][0-9.]*\)".*/\1/p' | head -n 1)"
if [ -n "$_sb_tag" ]; then
  _sb_tmp="$(mktemp)"
  if curl -fsSL "https://codeload.github.com/SagerNet/sing-box/tar.gz/refs/tags/v${_sb_tag}" -o "$_sb_tmp" 2>/dev/null; then
    _sb_hash="$(sha256sum "$_sb_tmp" | cut -d' ' -f1)"
    if [ "${#_sb_hash}" = "64" ]; then
      SB_VERSION="$_sb_tag"
      SB_HASH="$_sb_hash"
      echo "sing-box 最新正式版 v${SB_VERSION}，sha256 ${SB_HASH}"
    fi
  fi
  rm -f "$_sb_tmp"
fi
sed -i -e "s/^PKG_VERSION:=.*/PKG_VERSION:=${SB_VERSION}/" \
       -e "s/^PKG_HASH:=.*/PKG_HASH:=${SB_HASH}/" \
       "$SB_MAKEFILE"
grep -qxF "PKG_VERSION:=${SB_VERSION}" "$SB_MAKEFILE" || { echo "::error::sing-box 版本号没改上"; exit 1; }
grep -qxF "PKG_HASH:=${SB_HASH}" "$SB_MAKEFILE" || { echo "::error::sing-box 哈希没改上"; exit 1; }
echo "✅ sing-box 已升到 ${SB_VERSION}（feed 版原地改版）"

# --- Momo：momo（sing-box 透明代理）+ luci-app-momo ---
# 源：nikkinikki-org/OpenWrt-momo（与 Nikki 同一开发者；内核是 sing-box，
# 不是 mihomo；配置是 sing-box JSON，UCI 在 /etc/config/momo）。
# momo 2026.10.14 + luci-app-momo 1.2.2；momo 依赖 sing-box（>= 1.12，
# 现用 custom 版 1.14.8，见上面 sing-box 块），不依赖 honk 的 v2ray-geodata。
# 注意：sing-box 默认构建标签里没有 with_ebpf，所以默认的 momo 用不了 sing-box 的
# eBPF 入站；要 eBPF 得改 sing-box 的构建标签（不在本次改动范围，先按默认编）。
MO_TMP="$(mktemp -d)/momo"
if ! clone https://github.com/nikkinikki-org/OpenWrt-momo "$MO_TMP" main; then
  echo "::error::nikkinikki-org/OpenWrt-momo 拉取失败，momo / luci-app-momo 会被 defconfig 剔除"
  exit 1
fi
if [ ! -f "$MO_TMP/momo/Makefile" ] || [ ! -f "$MO_TMP/luci-app-momo/Makefile" ]; then
  echo "::error::$MO_TMP/momo/Makefile 或 luci-app-momo/Makefile 不存在（上游改结构了？）"
  exit 1
fi
rm -rf "$PKG_DIR/momo" "$PKG_DIR/luci-app-momo"
cp -a "$MO_TMP/momo" "$PKG_DIR/"
cp -a "$MO_TMP/luci-app-momo" "$PKG_DIR/"
echo "✅ 已拷贝: momo / luci-app-momo"
rm -rf "$MO_TMP"

# --- devicemanager + luci-app-devicemanager（设备管理）---
# 源：pg-go/luci-app-devicemanager（用户自有仓库，2.0.0 起包名改 devicemanager）。
# 仓库根目录下两个子目录 devicemanager（C 守护进程）与
# luci-app-devicemanager（Lua 界面，带 zh-cn 包），拷进 package/custom。
DM_TMP="$(mktemp -d)/devicemanager"
if ! clone https://github.com/pg-go/luci-app-devicemanager "$DM_TMP" main; then
  echo "::error::pg-go/luci-app-devicemanager 拉取失败，devicemanager / luci-app-devicemanager 会被 defconfig 剔除"
  exit 1
fi
for p in devicemanager luci-app-devicemanager; do
  if [ ! -f "$DM_TMP/$p/Makefile" ]; then
    echo "::error::$DM_TMP/$p/Makefile 不存在（仓库改结构了？）"
    exit 1
  fi
  rm -rf "$PKG_DIR/$p"
  cp -a "$DM_TMP/$p" "$PKG_DIR/"
done
echo "✅ 已拷贝: devicemanager / luci-app-devicemanager"
rm -rf "$DM_TMP"

# ---------------------------------------------------------
# 让新包进入索引
#   prepare-tmpinfo 直接扫 package/ 树（scan.mk: find -L package -maxdepth 5），
#   package/custom/<pkg>/Makefile 深度 3，本来就会被扫到，不需要注册 feed。
#   只删 tmp/.packageinfo 是不够的：prepare-tmpinfo 有 scan_unchanged 优化
#   （拿 tmp/info/.scan-*.stamp 比 mtime），stamp 还在且没有更新的 Makefile
#   时它会跳过扫描 —— 结果 .packageinfo 被删了却没人重建，索引反而空了。
#   所以 stamp 也要一起删。
# ---------------------------------------------------------
if [ -n "$(ls -A "$PKG_DIR" 2>/dev/null)" ]; then
  rm -f tmp/.packageinfo tmp/.targetinfo
  rm -f tmp/info/.scan-packageinfo.stamp tmp/info/.scan-targetinfo.stamp
  rm -f tmp/.config-package.in tmp/.config-target.in
  echo ">>> make prepare-tmpinfo（重新扫描 package/ 树）"
  make -s prepare-tmpinfo OPENWRT_BUILD= 2>&1 | tail -5 || true
  echo "=========================================="
  echo "包索引校验（判据：tmp/.packageinfo）"
  echo "=========================================="
  echo "package/custom 内容："
  INDEX_MISS=""
  for d in "$PKG_DIR"/*; do
    [ -d "$d" ] || continue
    n=$(basename "$d")
    if grep -qx "Package: $n" tmp/.packageinfo 2>/dev/null; then
      echo "  ✅ $n"
    else
      echo "  ❌ $n —— tmp/.packageinfo 里查不到"
      INDEX_MISS="$INDEX_MISS $n"
    fi
  done
  echo "------------------------------------------"
  echo "tmp/.packageinfo 包总数: $(grep -c '^Package: ' tmp/.packageinfo 2>/dev/null || echo 0)"
  echo "=========================================="
  # 必装插件（configs/release.config 第 8 节里是 =y 的那几个）必须进索引，
  # 否则 defconfig 会静默剔除。任一项没进索引，直接报错退出。
  REQUIRED="easytier-noweb luci-app-easytier maofan-data luci-theme-maofan luci-app-maofan luci-app-harbor-file-pro luci-app-dufs momo luci-app-momo devicemanager luci-app-devicemanager"
  HARD_MISS=""
  for r in $REQUIRED; do
    grep -qx "Package: $r" tmp/.packageinfo 2>/dev/null || HARD_MISS="$HARD_MISS $r"
  done
  if [ -n "$HARD_MISS" ]; then
    echo "::error::以下必装插件未进入 tmp/.packageinfo，defconfig 会把 .config 里的 =y 静默剔除:$HARD_MISS"
    echo "  已索引缺失清单:$INDEX_MISS"
    exit 1
  fi
  [ -n "$INDEX_MISS" ] && echo "::warning::部分可选包未进入索引（不影响必装插件）:$INDEX_MISS"
else
  echo "未启用任何第三方插件"
fi

echo "=== [PonWrt-ZN504] Build preparation complete ==="
