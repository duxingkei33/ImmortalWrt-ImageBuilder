#!/bin/bash
source shell/apk-custom-packages.sh
# 第三方插件（workflow 输入 third_party_packages）→ 并入 CUSTOM_PACKAGES，走 apk 仓库同步
if [ -n "$THIRDPARTY_PACKAGES" ]; then
  echo "✅ 追加第三方插件: $THIRDPARTY_PACKAGES"
  CUSTOM_PACKAGES="$CUSTOM_PACKAGES $THIRDPARTY_PACKAGES"
fi
#echo "✅ 你选择了第三方软件包：$CUSTOM_PACKAGES"
if [ -z "$CUSTOM_PACKAGES" ]; then
  echo "⚪️ 未选择 任何第三方软件包"
else
  # ============= 同步第三方插件库==============
  # 同步第三方软件仓库run/apk
  echo "🔄 正在同步第三方软件仓库 Cloning apk file repo..."
  git clone --depth=1 https://github.com/wukongdaily/apk.git /tmp/store-apk-repo

  # 拷贝 run/arm64 下所有 run 文件和apk文件 到 extra-packages 目录
  mkdir -p /home/build/immortalwrt/extra-packages
  cp -r /tmp/store-apk-repo/run/arm64-a53/* /home/build/immortalwrt/extra-packages/

  echo "✅ Run files copied to extra-packages:"
  # 解压并拷贝apk到packages目录
  sh shell/apk-prepare-packages.sh
  ls -lah /home/build/immortalwrt/packages/
fi



# yml 传入的路由器型号 PROFILE
echo "Building for profile: $PROFILE"

echo "Include Docker: $INCLUDE_DOCKER"
echo "Create pppoe-settings"
mkdir -p  /home/build/immortalwrt/files/etc/config

# 创建pppoe配置文件 yml传入pppoe变量————>pppoe-settings文件
cat << EOF > /home/build/immortalwrt/files/etc/config/pppoe-settings
enable_pppoe=${ENABLE_PPPOE}
pppoe_account=${PPPOE_ACCOUNT}
pppoe_password=${PPPOE_PASSWORD}
EOF

echo "cat pppoe-settings"
cat /home/build/immortalwrt/files/etc/config/pppoe-settings

# 输出调试信息
echo "$(date '+%Y-%m-%d %H:%M:%S') - Starting build process..."


# 定义所需安装的包列表 下列插件你都可以自行删减
PACKAGES=""
PACKAGES="$PACKAGES curl luci luci-i18n-base-zh-cn"
PACKAGES="$PACKAGES luci-i18n-firewall-zh-cn"
PACKAGES="$PACKAGES luci-theme-argon"
PACKAGES="$PACKAGES luci-app-argon-config"
PACKAGES="$PACKAGES luci-i18n-argon-config-zh-cn"
PACKAGES="$PACKAGES luci-i18n-diskman-zh-cn"
PACKAGES="$PACKAGES luci-i18n-package-manager-zh-cn"
PACKAGES="$PACKAGES luci-i18n-ttyd-zh-cn"
PACKAGES="$PACKAGES openssh-sftp-server"
# 文件管理器
PACKAGES="$PACKAGES luci-i18n-filemanager-zh-cn"


# 第三方软件包 合并
# ======== shell/apk-custom-packages.sh ========
PACKAGES="$PACKAGES $CUSTOM_PACKAGES"

# 官方 feed 追加包（workflow 输入 extra_packages）: kmod-xxx / luci-app-xxx / luci-i18n-xxx-zh-cn ...
if [ -n "$EXTRA_PACKAGES" ]; then
  echo "✅ 追加官方 feed 包: $EXTRA_PACKAGES"
  PACKAGES="$PACKAGES $EXTRA_PACKAGES"
fi


# 判断是否需要编译 Docker 插件
if [ "$INCLUDE_DOCKER" = "yes" ]; then
    PACKAGES="$PACKAGES luci-i18n-dockerman-zh-cn"
    echo "Adding package: luci-i18n-dockerman-zh-cn"
fi

# 若构建openclash 则添加内核
if echo "$PACKAGES" | grep -q "luci-app-openclash"; then
    echo "✅ 已选择 luci-app-openclash，添加 openclash core"
    mkdir -p files/etc/openclash/core
    # Download clash_meta
    META_URL="https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz"
    wget -qO- $META_URL | tar xOvz > files/etc/openclash/core/clash_meta
    chmod +x files/etc/openclash/core/clash_meta
    # Download GeoIP and GeoSite
    wget -q https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat -O files/etc/openclash/GeoIP.dat
    wget -q https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat -O files/etc/openclash/GeoSite.dat
    # Download latest openclash Client
    URL=$(curl -s https://api.github.com/repos/vernesong/OpenClash/releases/latest \
      | grep "browser_download_url.*apk" \
      | head -n1 \
      | cut -d '"' -f 4)
    echo "OpenClash latest apk: $URL"
    wget "$URL" -P /home/build/immortalwrt/packages/
else
    echo "⚪️ 未选择 luci-app-openclash"
fi


# ============ MaoFan 主题（猫点饭） ============
# 上游只发布 .ipk（opkg），而 25.12 是 apk 系统。按上游 install.sh 在 apk 环境下的官方做法：
# 把三个 ipk 里的 data.tar.gz 直接解开进 rootfs overlay，主题注册交给 /etc/uci-defaults。
MAOFAN_VERSION="${MAOFAN_VERSION:-1.3.4}"
if [ "$ENABLE_MAOFAN" = "1" ]; then
    echo "✅ 安装 MaoFan 主题 v${MAOFAN_VERSION}（overlay 方式）"
    MF_BASE="https://github.com/huladabang/luci-theme-maofan/releases/download/v${MAOFAN_VERSION}"
    MF_FILES="/home/build/immortalwrt/files"
    rm -rf /tmp/maofan && mkdir -p /tmp/maofan
    for p in luci-theme-maofan luci-app-maofan maofan-data; do
        ipk="${p}_${MAOFAN_VERSION}-r1_all.ipk"
        if ! wget -q -O "/tmp/maofan/$ipk" "$MF_BASE/$ipk"; then
            echo "❌ MaoFan 下载失败: $ipk"; exit 1
        fi
        rm -rf "/tmp/maofan/un_$p" && mkdir -p "/tmp/maofan/un_$p"
        if ! tar -xzf "/tmp/maofan/$ipk" -C "/tmp/maofan/un_$p"; then
            echo "❌ MaoFan ipk 解包失败: $ipk"; exit 1
        fi
        if ! tar -xzf "/tmp/maofan/un_$p/data.tar.gz" -C "$MF_FILES"; then
            echo "❌ MaoFan data.tar.gz 释放失败: $ipk"; exit 1
        fi
        echo "   + $ipk"
    done

    # 内置零依赖 STUN 探针（按目标平台架构取二进制，找不到就跳过）
    case "$TARGET_PLATFORM" in
        mediatek/filogic|mediatek/mt7622|qualcommax/*|ipq807x/*) STUN_ARCH=arm64 ;;
        ramips/mt7621)                                            STUN_ARCH=mipsel ;;
        bcm53xx/generic|ipq40xx/generic)                          STUN_ARCH=armv7 ;;
        *)                                                        STUN_ARCH="" ;;
    esac
    if [ -n "$STUN_ARCH" ]; then
        if wget -q -O "$MF_FILES/usr/libexec/maofan-stun" "$MF_BASE/maofan-stun-linux-$STUN_ARCH"; then
            chmod 0755 "$MF_FILES/usr/libexec/maofan-stun"
            echo "   + maofan-stun-linux-$STUN_ARCH → /usr/libexec/maofan-stun"
        else
            echo "   ⚠ maofan-stun-linux-$STUN_ARCH 下载失败，跳过二进制探针"
        fi
    else
        echo "   ⚠ 平台 ${TARGET_PLATFORM:-unknown} 没有对应 maofan-stun，跳过二进制探针"
    fi

    # 等价于 postinst 里的 /etc/init.d/maofan-collector enable（init 脚本 START=95）
    mkdir -p "$MF_FILES/etc/rc.d"
    ln -sf ../init.d/maofan-collector "$MF_FILES/etc/rc.d/S95maofan-collector"

    # 落盘自检：关键文件缺一个就中止，避免刷进固件才发现
    for f in www/luci-static/maofan/theme.js \
             usr/share/ucode/luci/template/themes/maofan/header.ut \
             etc/uci-defaults/30-luci-theme-maofan \
             etc/config/maofan \
             etc/init.d/maofan-collector \
             usr/share/maofan/collector.uc \
             usr/libexec/rpcd/maofan; do
        if [ ! -e "$MF_FILES/$f" ]; then
            echo "❌ MaoFan overlay 缺少 $f"; exit 1
        fi
    done
    echo "✅ MaoFan overlay 就绪（files 目录合计 $(du -sh $MF_FILES | cut -f1)）"
else
    echo "⚪️ 未选择 MaoFan 主题"
fi


# 构建镜像
echo "$(date '+%Y-%m-%d %H:%M:%S') - Building image with the following packages:"
echo "$PACKAGES"

make image PROFILE=$PROFILE PACKAGES="$PACKAGES" FILES="/home/build/immortalwrt/files"

if [ $? -ne 0 ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') - Error: Build failed!"
    exit 1
fi

echo "$(date '+%Y-%m-%d %H:%M:%S') - Build completed successfully."

# 构建后自检：确认 MaoFan 文件真的进了 rootfs（ImageBuilder 组装目录）
if [ "$ENABLE_MAOFAN" = "1" ]; then
    ROOT_HIT=$(find build_dir -maxdepth 6 -type f -path '*www/luci-static/maofan/theme.js' 2>/dev/null | head -1)
    if [ -n "$ROOT_HIT" ]; then
        ROOT_FS=$(echo "$ROOT_HIT" | sed 's:/www/luci-static/maofan/theme.js::')
        echo "✅ rootfs 已包含 MaoFan 主题: $ROOT_HIT"
        ls -la "$(dirname "$ROOT_HIT")" | head -12
        for f in etc/uci-defaults/30-luci-theme-maofan etc/config/maofan usr/share/maofan/collector.uc usr/libexec/rpcd/maofan; do
            echo "   rootfs $f: $([ -e "$ROOT_FS/$f" ] && echo OK || echo MISSING)"
        done
        echo "   rootfs rc.d 链接: $(ls -l "$ROOT_FS/etc/rc.d/" 2>/dev/null | grep maofan | awk '{print $9, $10, $11}')"
        [ -e "$ROOT_FS/etc/uci-defaults/30-luci-theme-maofan" ] || { echo "❌ rootfs 缺少 uci-defaults，主题不会被注册"; exit 1; }
        [ -L "$ROOT_FS/etc/rc.d/S95maofan-collector" ] || { echo "❌ rootfs 缺少 rc.d 启动链接"; exit 1; }
    else
        echo "❌ rootfs 中找不到 /www/luci-static/maofan/theme.js，overlay 没生效"
        exit 1
    fi
fi
