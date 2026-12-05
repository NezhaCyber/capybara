#!/bin/sh
# guest/boot.sh -- first boot inside the distro rootfs.
#
# This script is the userspace half of the guest image: it re-roots into a
# tmpfs, brings up NAT, loads the kernel modules the host image ships, provisions
# the engine disk on first start, installs dockerd/containerd when missing, and
# reports readiness through $HOME/.capybara/engine-ready (visible here as
# /mnt/host/engine-ready because the host directory is shared as capyfs).
#
# Nothing here needs a person: a fresh ~/.capybara with only a kernel and this
# initramfs provisions itself.

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Docker's chrootarchive changes mount propagation on "/". An initramfs rootfs
# is the one mount that cannot do that, so copy the rootfs into a tmpfs and
# re-exec there before anything touches runc.
if [ -z "$CAPY_REROOTED" ]; then
    echo "capybara: re-rooting into tmpfs"
    mkdir -p /newroot
    mem_mb=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo)
    size_mb=$(( mem_mb * 8 / 10 ))
    mount -t tmpfs -o size=${size_mb}M tmpfs /newroot 2>/dev/null || echo "capybara: tmpfs mount failed"
    echo "capybara: tmpfs root ${size_mb}M of ${mem_mb}M"
    for d in bin etc lib root sbin usr var home opt media srv run tmp mods; do
        [ -e "/$d" ] && cp -a "/$d" /newroot/ 2>/dev/null
    done
    # the relay is PID 1 in the old root and looks for the engine at
    # /var/run/docker.sock; make the new root's /run visible there
    mkdir -p /newroot/run /run
    mount -o bind /newroot/run /run 2>/dev/null
    export CAPY_REROOTED=1
    exec chroot /newroot /bin/sh /etc/capybara-boot.sh
fi

rm -f /mnt/host/engine-ready 2>/dev/null

mkdir -p /proc /sys /dev /mnt/host /sys/fs/cgroup
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys 2>/dev/null
mount -t devtmpfs dev /dev 2>/dev/null
mount -t virtiofs capyfs /mnt/host 2>/dev/null
mount -t cgroup2 none /sys/fs/cgroup 2>/dev/null || echo "capybara: cgroup2 mount failed"

# The host home is shared a second time and mounted at its own absolute path, so
# a bind mount such as "./database:/app/database" resolves to the real files
# instead of an empty directory Docker would create.
home=$(tr ' ' '\n' < /proc/cmdline 2>/dev/null | sed -n 's/^capyhome=//p' | head -1)
if [ -n "$home" ]; then
    mkdir -p "$home"
    if mount -t virtiofs home "$home" 2>/dev/null; then
        echo "capybara: host home mounted at $home"
    else
        echo "capybara: host home mount failed"
    fi
fi

echo "capybara: alpine userspace up"
ip link set eth0 up 2>/dev/null
udhcpc -i eth0 -q -n -t 8 >/dev/null 2>&1
echo "capybara: guest network $(ip -4 addr show eth0 2>/dev/null | awk '/inet /{print $2}')"

# Modules the host image carries. virtio_blk exposes the engine disk, the bridge
# stack gives dockerd its default network, and the netfilter set gives containers
# egress; without it apk inside a build fails on DNS.
[ -f /mods/virtio_blk.ko ] && insmod /mods/virtio_blk.ko 2>/dev/null && echo "capybara: loaded virtio_blk"
[ -f /mods/overlay.ko ] && insmod /mods/overlay.ko 2>/dev/null && echo "capybara: loaded overlay"
for m in llc stp bridge br_netfilter veth; do
    [ -f "/mods/$m.ko" ] && insmod "/mods/$m.ko" 2>/dev/null && echo "capybara: loaded $m"
done
for pass in 1 2 3; do
    for f in /mods/nf/*.ko; do
        [ -e "$f" ] && insmod "$f" 2>/dev/null
    done
done
echo "capybara: netfilter modules loaded ($(ls /mods/nf 2>/dev/null | wc -l) files)"

if [ ! -x /usr/bin/dockerd ] || [ ! -x /usr/bin/containerd ]; then
    echo "capybara: installing docker and containerd"
    apk add --no-cache docker containerd >/dev/null 2>&1 && echo "capybara: docker installed" || echo "capybara: apk add failed"
fi
# iptables is the shell-out dockerd uses for NAT rules; the engine itself is a
# static build baked into the image so it matches the host CLI's API version
apk add --no-cache iptables >/dev/null 2>&1 || true

# Engine disk. A blank image is formatted here on first start; after that the
# same file is mounted, so images and build cache survive restarts and never
# compete with guest RAM.
for i in $(seq 1 10); do [ -b /dev/vda ] && break; sleep 1; done
[ -b /dev/vda ] || echo "capybara: /dev/vda missing"
mkdir -p /var/lib/docker
if [ -b /dev/vda ]; then
    # ext4 is a module in this kernel, with jbd2, mbcache and crc16 under it;
    # without them mount returns EINVAL on a perfectly good filesystem.
    for m in jbd2 mbcache crc16 ext4; do
        [ -f "/mods/$m.ko" ] && insmod "/mods/$m.ko" 2>/dev/null
    done
    if mount -t ext4 /dev/vda /var/lib/docker 2>/tmp/mount.log; then
        echo "capybara: engine disk mounted"
    else
        echo "capybara: provisioning engine disk (first start)"
        echo "capybara: first mount said: $(tail -1 /tmp/mount.log)"
        apk add --no-cache e2fsprogs >/dev/null 2>&1 || echo "capybara: e2fsprogs install failed"
        if mkfs.ext4 -F /dev/vda >/tmp/mkfs.log 2>&1; then
            if mount -t ext4 /dev/vda /var/lib/docker 2>/tmp/mount2.log; then
                echo "capybara: engine disk formatted"
            else
                echo "capybara: mount after format failed: $(tail -1 /tmp/mount2.log)"
            fi
        else
            echo "capybara: formatting failed: $(tail -1 /tmp/mkfs.log)"
        fi
    fi
    echo "capybara: engine disk $(df -h /var/lib/docker 2>/dev/null | tail -1 | awk '{print $2}')"
else
    echo "capybara: no engine disk device, using tmpfs for docker data"
fi

export DOCKER_RAMDISK=true
# Docker 29 refuses to create the default bridge when br_netfilter's sysctl is
# absent; the module is loaded above, and this is the documented switch for the
# remaining cases (single-tenant guest, no cross-container isolation needed).
export DOCKER_IGNORE_BR_NETFILTER_ERROR=1
dockerd --host=unix:///var/run/docker.sock --userland-proxy=false \
    >/var/log/dockerd.log 2>&1 &
for i in $(seq 1 20); do
    sleep 5
    cp /var/log/dockerd.log /mnt/host/dockerd.log 2>/dev/null
    if [ -S /var/run/docker.sock ]; then
        out=$(docker version --format '{{.Server.Version}}' 2>&1 | tail -1)
        echo "capybara: engine check $i: $out"
        case "$out" in
            *"Cannot connect"*) ;;
            "") ;;
            *) echo "capybara: engine ready"; touch /mnt/host/engine-ready 2>/dev/null; break ;;
        esac
    else
        echo "capybara: engine check $i: no socket yet"
    fi
done
cp /var/log/dockerd.log /mnt/host/dockerd.log 2>/dev/null
echo "capybara: resolv: $(cat /etc/resolv.conf 2>/dev/null | tr '\n' ' ')"
(while :; do cp /var/log/dockerd.log /mnt/host/dockerd.log 2>/dev/null; sleep 5; done) &
echo "capybara: dockerd last: $(tail -2 /var/log/dockerd.log 2>/dev/null | tr '\n' ' | ')"
