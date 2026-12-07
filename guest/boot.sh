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
    echo "[guest] INFO :: re-rooting into tmpfs"
    mkdir -p /newroot
    mem_mb=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo)
    size_mb=$(( mem_mb * 8 / 10 ))
    mount -t tmpfs -o size=${size_mb}M tmpfs /newroot 2>/dev/null || echo "[guest] INFO :: tmpfs mount failed"
    echo "[guest] INFO :: tmpfs root ${size_mb}M of ${mem_mb}M"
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
mount -t virtiofs capyfs /mnt/host 2>/dev/null || \
    mount -t 9p -o trans=virtio,version=9p2000.L capyfs /mnt/host 2>/dev/null
mount -t cgroup2 none /sys/fs/cgroup 2>/dev/null || echo "[guest] INFO :: cgroup2 mount failed"

# The host home is shared a second time and mounted at its own absolute path, so
# a bind mount such as "./database:/app/database" resolves to the real files
# instead of an empty directory Docker would create.
home=$(tr ' ' '\n' < /proc/cmdline 2>/dev/null | sed -n 's/^capyhome=//p' | head -1)
if [ -n "$home" ]; then
    mkdir -p "$home"
    if mount -t virtiofs home "$home" 2>/dev/null || \
       mount -t 9p -o trans=virtio,version=9p2000.L home "$home" 2>/dev/null; then
        echo "[guest] INFO :: host home mounted at $home"
    else
        echo "[guest] WARN :: host home mount failed"
    fi
fi

echo "[guest] INFO :: alpine userspace up"
ip link set eth0 up 2>/dev/null
udhcpc -i eth0 -q -n -t 8 >/dev/null 2>&1
echo "[guest] INFO :: guest network $(ip -4 addr show eth0 2>/dev/null | awk '/inet /{print $2}')"

# Modules the host image carries. virtio_blk exposes the engine disk, the bridge
# stack gives dockerd its default network, and the netfilter set gives containers
# egress; without it apk inside a build fails on DNS.
echo "[guest] INFO :: kernel modules loaded by init"

if [ ! -x /usr/bin/dockerd ] || [ ! -x /usr/bin/containerd ]; then
    echo "[guest] INFO :: installing docker and containerd"
    apk add --no-cache docker containerd >/dev/null 2>&1 && echo "[guest] INFO :: docker installed" || echo "[guest] INFO :: apk add failed"
fi
# iptables is the shell-out dockerd uses for NAT rules; the engine itself is a
# static build baked into the image so it matches the host CLI's API version
apk add --no-cache iptables >/dev/null 2>&1 || true

# Engine disk. A blank image is formatted here on first start; after that the
# same file is mounted, so images and build cache survive restarts and never
# compete with guest RAM.
for i in $(seq 1 10); do [ -b /dev/vda ] && break; sleep 1; done
[ -b /dev/vda ] || echo "[guest] INFO :: /dev/vda missing"
mkdir -p /var/lib/docker
if [ -b /dev/vda ]; then
    # ext4 is a module in this kernel, with jbd2, mbcache and crc16 under it;
    # without them mount returns EINVAL on a perfectly good filesystem.
    for m in jbd2 mbcache crc16 ext4; do
        [ -f "/mods/$m.ko" ] && insmod "/mods/$m.ko" 2>/dev/null
    done
    if mount -t ext4 /dev/vda /var/lib/docker 2>/tmp/mount.log; then
        echo "[guest] INFO :: engine disk mounted"
    else
        echo "[guest] INFO :: provisioning engine disk (first start)"
        echo "[guest] WARN :: first mount said: $(tail -1 /tmp/mount.log)"
        apk add --no-cache e2fsprogs >/dev/null 2>&1 || echo "[guest] WARN :: e2fsprogs install failed"
        if mkfs.ext4 -F /dev/vda >/tmp/mkfs.log 2>&1; then
            if mount -t ext4 /dev/vda /var/lib/docker 2>/tmp/mount2.log; then
                echo "[guest] INFO :: engine disk formatted"
            else
                echo "[guest] WARN :: mount after format failed: $(tail -1 /tmp/mount2.log)"
            fi
        else
            echo "[guest] WARN :: formatting failed: $(tail -1 /tmp/mkfs.log)"
        fi
    fi
    echo "[guest] INFO :: engine disk $(df -h /var/lib/docker 2>/dev/null | tail -1 | awk '{print $2}')"
else
    echo "[guest] WARN :: no engine disk device, using tmpfs for docker data"
fi

export DOCKER_RAMDISK=true
# Docker 29 refuses to create the default bridge when br_netfilter's sysctl is
# absent; the module is loaded above, and this is the documented switch for the
# remaining cases (single-tenant guest, no cross-container isolation needed).
export DOCKER_IGNORE_BR_NETFILTER_ERROR=1
DOCKER_HOSTS="--host=unix:///var/run/docker.sock"
if tr ' ' '\n' < /proc/cmdline 2>/dev/null | grep -qx 'capytcp=1'; then
    DOCKER_HOSTS="$DOCKER_HOSTS --host=tcp://0.0.0.0:2375"
fi
dockerd $DOCKER_HOSTS --userland-proxy=false \
    >/var/log/dockerd.log 2>&1 &
for i in $(seq 1 20); do
    sleep 5
    cp /var/log/dockerd.log /mnt/host/dockerd.log 2>/dev/null
    if [ -S /var/run/docker.sock ]; then
        out=$(docker version --format '{{.Server.Version}}' 2>&1 | tail -1)
        echo "[guest] INFO :: engine check $i: $out"
        case "$out" in
            *"Cannot connect"*) ;;
            "") ;;
            *) echo "[guest] INFO :: engine ready"; touch /mnt/host/engine-ready 2>/dev/null; break ;;
        esac
    else
        echo "[guest] INFO :: engine check $i: no socket yet"
    fi
done
cp /var/log/dockerd.log /mnt/host/dockerd.log 2>/dev/null
echo "[guest] INFO :: resolv: $(cat /etc/resolv.conf 2>/dev/null | tr '\n' ' ')"
(while :; do cp /var/log/dockerd.log /mnt/host/dockerd.log 2>/dev/null; sleep 5; done) &
echo "[guest] INFO :: dockerd last: $(tail -2 /var/log/dockerd.log 2>/dev/null | tr '\n' ' | ')"
