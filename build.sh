#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

root=$PWD
build=$root/build
rootfs=$build/rootfs
alpinever=3.25
mirror=https://dl-cdn.alpinelinux.org/alpine
miniroot=$build/alpine-minirootfs.tar.gz
miniurl=$mirror/v$alpinever/releases/x86_64/alpine-minirootfs-3.25.0-x86_64.tar.gz
isofile=OtsOS-0.1-x86_64.iso

packages="alpine-base linux-lts mkinitfs grub grub-bios grub-efi efibootmgr \
util-linux e2fsprogs dosfstools parted doas dhcpcd iwd tzdata \
ca-certificates xorg-server xinit xf86-input-libinput xf86-video-vesa \
xf86-video-fbdev jwm xterm xsetroot font-misc-misc font-terminus squashfs-tools eudev udev-init-scripts-openrc"

cpath="export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin;"

msg() { printf '\033[38;2;0;214;190m==>\033[0m %s\n' "$*"; }
die() { printf '\033[38;2;240;90;90merror:\033[0m %s\n' "$*" >&2; exit 1; }

copysources() {
    local dest=$1 f
    rm -rf "$dest"
    mkdir -p "$dest"
    for f in build.sh README.md LICENSE THIRD_PARTY.md FILES.md .gitignore \
             overlay initramfs iso src; do
        [ -e "$root/$f" ] && cp -a "$root/$f" "$dest/"
    done
}

fetch() {
    if [ ! -d "$rootfs/bin" ]; then
        msg "fetching alpine $alpinever"
        mkdir -p "$build" "$rootfs"
        [ -f "$miniroot" ] || curl -fL --retry 3 -o "$miniroot" "$miniurl"
        tar -xzf "$miniroot" -C "$rootfs"
    fi
    printf '%s\n' "$mirror/v$alpinever/main" "$mirror/v$alpinever/community" > "$rootfs/etc/apk/repositories"
    cp /etc/resolv.conf "$rootfs/etc/resolv.conf"
}

program() {
    msg "building activate"
    chroot "$rootfs" /bin/sh -c "$cpath \
        { apk add --no-progress --scripts=no --virtual .builddeps gcc musl-dev libx11-dev libxext-dev || true; }; \
        gcc -O2 -o /usr/local/bin/activate /usr/share/otsos/source/src/activate.c -lXext -lX11 && \
        { apk del --scripts=no .builddeps || true; }" || die "activate build failed"
}

inner() {
    [ "$(id -u)" = 0 ] || die "run with unshare -r"
    mount -t proc proc "$rootfs/proc" 2>/dev/null || true
    trap 'umount "$rootfs/proc" 2>/dev/null || true' EXIT

    local sum
    sum=$(printf '%s' "$packages" | md5sum | cut -d' ' -f1)
    if [ ! -f "$build/.pkgs-$sum" ]; then
        msg "installing packages"
        chroot "$rootfs" /bin/sh -c "$cpath apk update && apk add --no-progress $packages" || true
        chroot "$rootfs" /bin/sh -c "$cpath for p in linux-lts squashfs-tools xorg-server jwm grub eudev xf86-input-libinput; do apk info -e \$p >/dev/null || { echo \"missing: \$p\"; exit 1; }; done" \
            || die "package install failed"
        touch "$build/.pkgs-$sum"
    else
        msg "packages cached"
    fi

    msg "installing overlay"
    cp -a "$root/overlay/." "$rootfs/"
    chmod +x "$rootfs/usr/local/bin/ots" \
             "$rootfs/usr/local/bin/ots-graphical" \
             "$rootfs/usr/local/bin/activatelinux" \
             "$rootfs/usr/local/sbin/ots-installer" \
             "$rootfs/etc/skel/.xinitrc" \
             "$rootfs/root/.xinitrc"

    { cat "$rootfs/etc/ots/logo.txt"; echo; cat "$rootfs/etc/ots/motd.txt"; } > "$rootfs/etc/motd"

    msg "embedding source"
    copysources "$rootfs/usr/share/otsos/source"

    msg "preparing live system"
    chroot "$rootfs" /bin/sh <<'EOF'
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
deluser ots >/dev/null 2>&1 || true
rm -rf /home/ots
sed -i '/^ots:/d' /etc/passwd /etc/shadow /etc/group 2>/dev/null || true
printf 'root:ots\n' | chpasswd
printf 'otsos\n' > /etc/hostname
printf 'hostname="otsos"\n' > /etc/conf.d/hostname
for s in local dhcpcd; do rc-update add "$s" default >/dev/null 2>&1 || true; done
for s in hostname bootmisc sysctl urandom; do rc-update add "$s" boot >/dev/null 2>&1 || true; done
for s in udev udev-trigger udev-settle hwdrivers devfs dmesg; do rc-update add "$s" sysinit >/dev/null 2>&1 || true; done
rc-update del mdev sysinit >/dev/null 2>&1 || true
rm -rf /var/lib/ots
EOF

    program

    msg "trimming rootfs"
    # add linux-firmware later if real hardware needs it
    rm -rf "$rootfs"/lib/firmware/*
    rm -rf "$rootfs/usr/share/doc" "$rootfs/usr/share/man" "$rootfs/usr/share/info"
    rm -rf "$rootfs/var/cache/apk/"*
    rm -f "$rootfs/boot/initramfs-lts"

    msg "creating squashfs"
    chroot "$rootfs" /bin/sh -c "$cpath mksquashfs / /tmp/rootfs.squashfs -noappend \
        -comp zstd -Xcompression-level 15 \
        -e /tmp -e /proc -e /sys -e /dev -e /run" >/dev/null
    mv -f "$rootfs/tmp/rootfs.squashfs" "$build/rootfs.squashfs"
    du -h "$build/rootfs.squashfs" | cut -f1 > "$build/.squashfs-size"
}

initramfs() {
    msg "building initramfs"
    local iroot=$build/initramfsroot
    local kver moddir want order m src dst rel
    kver=$(ls "$rootfs/lib/modules" | head -1)
    [ -n "$kver" ] || die "no kernel modules"
    moddir=$rootfs/lib/modules/$kver

    rm -rf "$iroot"
    mkdir -p "$iroot"/{bin,lib,proc,sys,dev,run,newroot,media,lower,upper} \
             "$iroot/lib/modules/$kver"
    cp "$rootfs/bin/busybox" "$iroot/bin/busybox"
    ln -sf busybox "$iroot/bin/sh"
    for a in $("$rootfs/lib/ld-musl-x86_64.so.1" --library-path "$rootfs/lib" \
               "$rootfs/bin/busybox" --list 2>/dev/null); do
        ln -sf busybox "$iroot/bin/$a"
    done
    cp "$rootfs/lib/ld-musl-x86_64.so.1" "$iroot/lib/"
    cp "$root/initramfs/init" "$iroot/init"
    chmod +x "$iroot/init"

    want="squashfs overlay isofs sr_mod cdrom ata_piix ata_generic libata ahci \
ext4 jbd2 mbcache usb-storage uas xhci_hcd ehci_pci \
ohci_pci uhci_hcd sd_mod scsi_mod loop nvme"
    order=$(awk -v want="$want" '
        BEGIN { n = split(want, w, " ") }
        {
            path = $0; sub(/:.*/, "", path)
            base = path; sub(/.*\//, "", base); sub(/\.ko.*/, "", base)
            deps = $0; sub(/^[^:]*:/, "", deps)
            dep[base] = deps
            file[base] = path
        }
        function visit(m,   d, a, k, db) {
            if (m in seen) return
            seen[m] = 1
            k = split(dep[m], a, " ")
            for (i = 1; i <= k; i++) {
                db = a[i]; sub(/.*\//, "", db); sub(/\.ko.*/, "", db)
                visit(db)
            }
            if (m in file) print file[m]
        }
        END { for (i = 1; i <= n; i++) visit(w[i]) }
    ' "$moddir/modules.dep")

    : > "$iroot/modules.list"
    for m in $order; do
        src=$moddir/$m
        [ -f "$src" ] || continue
        rel=${m%.gz}
        dst="$iroot/lib/modules/$kver/$rel"
        mkdir -p "$(dirname "$dst")"
        case "$src" in
            *.gz) gzip -dc "$src" > "$dst" ;;
            *)    cp "$src" "$dst" ;;
        esac
        echo "$rel" >> "$iroot/modules.list"
    done
    msg "initramfs modules: $(wc -l < "$iroot/modules.list")"

    ( cd "$iroot" && find . | cpio -o -H newc 2>/dev/null | gzip -9 ) > "$build/initramfs-lts"
    msg "initramfs: $(du -h "$build/initramfs-lts" | cut -f1) ($kver)"
}

iso() {
    msg "building iso"
    local isodir=$build/iso
    rm -rf "$isodir"
    mkdir -p "$isodir/boot/grub" "$isodir/ots"
    cp "$rootfs/boot/vmlinuz-lts" "$isodir/boot/"
    cp "$build/initramfs-lts" "$isodir/boot/"
    cp "$build/rootfs.squashfs" "$isodir/ots/"
    cp "$root/iso/boot/grub/grub.cfg" "$isodir/boot/grub/"
    printf 'OtsOS 0.1\n' > "$isodir/ots/version"
    copysources "$isodir/source"

    grub-mkrescue -o "$root/$isofile" "$isodir" \
        -- -volid OtsOS >/dev/null
    msg "iso: $isofile ($(du -h "$root/$isofile" | cut -f1))"
}

case "${1:-all}" in
    --inner)   inner ;;
    fetch)     fetch ;;
    rootfs)    fetch; unshare -r -m -u "$0" --inner ;;
    initramfs) initramfs ;;
    iso)       iso ;;
    all)       fetch; unshare -r -m -u "$0" --inner; initramfs; iso ;;
    clean)     msg "clean"; rm -rf "$build" "$root/$isofile" ;;
    *)         die "unknown target: $1" ;;
esac
