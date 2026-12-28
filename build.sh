#!/bin/bash
# Builds manifest-board.img.xz for the Raspberry Pi Zero 2 W.
# Needs root on Debian/Ubuntu with: mmdebstrap qemu-user-static mtools
# kmod dosfstools e2fsprogs fdisk xz-utils debian-archive-keyring curl
set -euo pipefail
cd "$(dirname "$0")"; HERE=$PWD
WORK=${WORK:-$HERE/work}; OUT=${OUT:-$HERE/out}; ROOT=$WORK/root
mkdir -p "$WORK/debs" "$OUT"
RPI=https://archive.raspberrypi.com/debian

if [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] && [ "$(uname -m)" != aarch64 ]; then
	mountpoint -q /proc/sys/fs/binfmt_misc || mount -t binfmt_misc none /proc/sys/fs/binfmt_misc
	cat /usr/lib/binfmt.d/qemu-aarch64.conf > /proc/sys/fs/binfmt_misc/register
fi

base() { # Debian, written straight to a directory
	rm -rf "$WORK/base"
	mmdebstrap --mode=root --arch=arm64 --variant=minbase --format=directory \
		--aptopt='APT::Install-Recommends "false"' --aptopt='Acquire::Languages "none"' \
		--dpkgopt='path-exclude=/usr/share/man/*' --dpkgopt='path-exclude=/usr/share/locale/*' \
		--dpkgopt='path-exclude=/usr/share/doc/*' --dpkgopt='path-include=/usr/share/doc/*/copyright' \
		--keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
		--include=systemd-sysv,systemd-resolved,systemd-timesyncd,udev,dbus,kmod,iproute2,wpasupplicant,iw,wireless-regdb,ca-certificates,curl,tzdata,kbd,cog,cage,seatd,wlr-randr,libgl1-mesa-dri,libegl-mesa0,libgles2,fonts-liberation,fonts-noto-color-emoji \
		trixie "$WORK/base" \
		"deb https://deb.debian.org/debian trixie main" \
		"deb https://deb.debian.org/debian trixie-updates main" \
		"deb https://deb.debian.org/debian-security trixie-security main"
}

fetch() { # Raspberry Pi kernel, boot firmware, Wi-Fi firmware: checked against the signed index
	cd "$WORK/debs"
	curl -fsS "$RPI/pool/main/r/raspberrypi-archive-keyring/raspberrypi-archive-keyring_2025.1+rpt1_all.deb" -o keyring.deb
	rm -rf k; dpkg-deb -x keyring.deb k
	curl -fsS "$RPI/dists/trixie/InRelease" -o InRelease
	gpgv --keyring "$(find "$PWD/k" -name '*.pgp' -o -name '*.gpg' | head -1)" -o Release InRelease
	curl -fsS "$RPI/dists/trixie/main/binary-arm64/Packages.gz" -o Packages.gz
	grep -qF "$(sha256sum Packages.gz | cut -d' ' -f1)" Release
	gzip -dc Packages.gz > rpi.idx
	curl -fsS https://deb.debian.org/debian/dists/trixie/InRelease -o deb.InRelease
	# Debian signs with several keys; one that we trust is enough (same rule as apt)
	{ gpgv --keyring /usr/share/keyrings/debian-archive-keyring.gpg -o deb.Release deb.InRelease 2>&1 || true; } | grep 'Good signature'
	curl -fsS https://deb.debian.org/debian/dists/trixie/main/binary-arm64/Packages.xz -o deb.xz
	grep -qF "$(sha256sum deb.xz | cut -d' ' -f1)" deb.Release
	xz -dc deb.xz > deb.idx
	field() { awk -v p="$2" -v f="$3: " 'BEGIN{RS="";FS="\n"} $1=="Package: " p {for(i=1;i<=NF;i++) if(index($i,f)==1) print substr($i,length(f)+1)}' "$1" | tail -1; }
	getdeb() { # index base-url package saved-as
		curl -fsS "$2/$(field "$1" "$3" Filename)" -o "$4"
		echo "$(field "$1" "$3" SHA256)  $4" | sha256sum -c -
	}
	kernel=$(field rpi.idx linux-image-rpi-v8 Depends | grep -o 'linux-image-[^ ,]*')
	getdeb rpi.idx $RPI "$kernel" kernel.deb & a=$!
	getdeb rpi.idx $RPI raspi-firmware boot.deb & b=$!
	getdeb rpi.idx $RPI firmware-brcm80211 wifi.deb & c=$!
	getdeb deb.idx https://deb.debian.org/debian console-setup-linux font.deb & d=$!
	wait $a; wait $b; wait $c; wait $d
	cd "$HERE"
}

customise() {
	rm -rf "$WORK"/{kernel,boot,wifi,font,fat} "$ROOT"
	cp -a "$WORK/base" "$ROOT"            # so this step can be rerun without "base"
	for d in kernel boot wifi font; do dpkg-deb -x "$WORK/debs/$d.deb" "$WORK/$d"; done
	KV=$(ls "$WORK/kernel/usr/lib/modules")

	# kernel modules, minus hardware these boards will never have
	rm -rf "$ROOT/usr/lib/modules"; mkdir -p "$ROOT/usr/lib/modules"
	cp -a "$WORK/kernel/usr/lib/modules/$KV" "$ROOT/usr/lib/modules/"
	depmod -b "$ROOT" "$KV"
	needs() { for m in vc4 brcmfmac brcmfmac-wcc brcmfmac-cyw zram; do modprobe -d "$ROOT" -S "$KV" --show-depends $m; done | awk '$1=="insmod" {print $2}' | sort -u; }
	needed=$(needs); [ -n "$needed" ]
	M=$ROOT/usr/lib/modules/$KV; rm -rf "$M"/{dtb,compiled-files.xz} "$M"/kernel/drivers/{staging/{media,vc04_services},infiniband,scsi,md}
	# HDMI (vc4) needs media/cec, so keep that one
	find "$M/kernel/drivers/media" -mindepth 1 -maxdepth 1 ! -name cec -exec rm -rf {} +
	for f in $needed; do [ -e "$f" ] || { echo "Trimmed a module the board needs: $f"; exit 1; }; done
	depmod -b "$ROOT" "$KV"

	mkdir -p "$ROOT"/usr/lib/firmware/{brcm,cypress} "$ROOT/usr/lib/modprobe.d"
	cp -a "$WORK"/wifi/usr/lib/firmware/brcm/brcmfmac4343* "$ROOT/usr/lib/firmware/brcm/"
	cp -a "$WORK"/wifi/usr/lib/firmware/cypress/cyfmac4343* "$ROOT/usr/lib/firmware/cypress/"
	cp -a "$WORK"/wifi/usr/lib/modprobe.d/* "$ROOT/usr/lib/modprobe.d/"

	cp -a overlay/. "$ROOT/"; chown -R 0:0 "$ROOT"/usr/lib/manifest "$ROOT"/etc/systemd "$ROOT"/etc/fonts/local.conf "$ROOT"/etc/modprobe.d "$ROOT"/etc/udev/rules.d
	cp "$WORK/font/usr/share/consolefonts/Lat15-TerminusBold32x16.psf.gz" "$ROOT/usr/lib/manifest/font.psf.gz"

	grep -q ^kiosk: "$ROOT/etc/passwd" || chroot "$ROOT" useradd --system --user-group --home-dir /run/kiosk --shell /usr/sbin/nologin --groups video,render,input kiosk
	chroot "$ROOT" passwd -l root >/dev/null
	chroot "$ROOT" systemctl enable seatd manifest-setup manifest-wifi manifest-board manifest-log manifest-heartbeat systemd-networkd systemd-resolved systemd-timesyncd
	chroot "$ROOT" systemctl mask getty@tty1.service console-getty.service systemd-logind.service wpa_supplicant.service \
		systemd-networkd-wait-online.service systemd-networkd-persistent-storage.service apt-daily.timer apt-daily-upgrade.timer \
		dpkg-db-backup.timer fstrim.timer e2scrub_all.timer e2scrub_reap.service systemd-hibernate-clear.service 2>/dev/null
	chroot "$ROOT" systemctl set-default multi-user.target
	ln -sf ../run/systemd/resolve/stub-resolv.conf "$ROOT/etc/resolv.conf"
	# The Pi kernel only trusts the upstream-signed Wi-Fi rules, not the Debian-signed copy
	chroot "$ROOT" update-alternatives --set regulatory.db /lib/firmware/regulatory.db-upstream
	: > "$ROOT/etc/machine-id"
	echo manifest-board > "$ROOT/etc/hostname"
	printf '127.0.0.1 localhost\n::1 localhost\n' > "$ROOT/etc/hosts"
	# The card is never written to while running, so pulling the plug is safe.
	mkdir -p "$ROOT/boot/firmware"
	cat > "$ROOT/etc/fstab" <<-F
	/dev/root / ext4 ro,noatime 0 0
	LABEL=MANIFEST /boot/firmware vfat ro,umask=077 0 0
	tmpfs /var tmpfs size=48M,mode=755 0 0
	tmpfs /tmp tmpfs size=64M,mode=1777 0 0
	F
	touch "$ROOT/usr/lib/clock-epoch"     # clock starts at build date, not 1970

	chroot "$ROOT" dpkg-query -W > "$OUT/packages.txt"
	rm -rf "$ROOT"/var/lib/{apt,dpkg} "$ROOT"/var/cache/* "$ROOT"/var/log/* "$ROOT"/etc/apt/sources.list*

	F=$WORK/fat; mkdir -p "$F/overlays"
	cp "$WORK"/boot/usr/lib/raspi-firmware/{bootcode.bin,start.elf,fixup.dat,LICENCE.broadcom} "$F/"
	cp "$WORK/kernel/boot/vmlinuz-$KV" "$F/kernel8.img"
	cp "$WORK/kernel/usr/lib/modules/$KV/dtb/broadcom/bcm2710-rpi-zero-2"*.dtb "$F/"
	cp "$WORK/kernel/usr/lib/modules/$KV/dtb/overlays/"{vc4-kms-v3d.dtbo,overlay_map.dtb} "$F/overlays/"
	cp boot/config.txt "$F/"
	sed 's/$/\r/' boot/manifest.txt > "$F/manifest.txt"   # Notepad-friendly
}

image() {
	IMG=$OUT/manifest-board.img; ID=$(od -An -N4 -tx4 /dev/urandom | tr -d ' ')
	# MR = reduced blanking: plain M needs a faster signal than the Zero 2 W accepts,
	# and it then falls back to 1024x768 when no TV answers at power-on
	echo "console=tty1 root=PARTUUID=$ID-02 rootfstype=ext4 ro rootwait quiet loglevel=3 logo.nologo vt.global_cursor_default=0 consoleblank=0 video=HDMI-A-1:1920x1080MR@60D systemd.show_status=false" > "$WORK/fat/cmdline.txt"
	rm -f "$WORK"/{fat,ext}.img "$IMG"
	truncate -s 128M "$WORK/fat.img"; mkfs.vfat -F 32 -n MANIFEST "$WORK/fat.img" >/dev/null
	mcopy -s -i "$WORK/fat.img" "$WORK"/fat/* ::
	mb=$(($(du -sm --apparent-size "$ROOT" | cut -f1) * 115 / 100 + 40))
	truncate -s ${mb}M "$WORK/ext.img"
	mkfs.ext4 -q -F -O ^has_journal -m 0 -L root -d "$ROOT" "$WORK/ext.img"
	truncate -s $((mb + 130))M "$IMG"
	sfdisk -q "$IMG" <<-P
	label: dos
	label-id: 0x$ID
	start=2048, size=262144, type=c, bootable
	start=264192, size=$((mb * 2048)), type=83
	P
	dd if="$WORK/fat.img" of="$IMG" bs=1M seek=1 conv=notrunc,sparse status=none
	dd if="$WORK/ext.img" of="$IMG" bs=1M seek=129 conv=notrunc,sparse status=none
	xz -T0 -6 -kf "$IMG"
	(cd "$OUT" && sha256sum manifest-board.img.xz > manifest-board.img.xz.sha256)
	ls -lh "$OUT"
}

for step in ${@:-base fetch customise image}; do echo "== $step"; $step; done
