#!/bin/bash
# Baut das kleine Alpine-Linux für die App. Läuft unter Linux x86_64 ohne Docker.
# Ergebnis: kernel.bin und initrd.gz. Danach macht snapshot.py daraus einen fertig gestarteten Zustand.
set -euo pipefail
cd "$(dirname "$0")"; HERE=$PWD; W=${WORK:-$HERE/work}; mkdir -p "$W"; cd "$W"
M=https://dl-cdn.alpinelinux.org/alpine/latest-stable
if [ ! -x sbin/apk.static ]; then
  F=$(curl -s $M/main/x86_64/ | grep -o 'apk-tools-static-[^"]*apk' | head -1)
  curl -s "$M/main/x86_64/$F" | tar xz sbin/apk.static 2>/dev/null
fi
[ -d root ] || ./sbin/apk.static --arch x86 -X $M/main -X $M/community -U --allow-untrusted --root root --initdb add \
  alpine-baselayout busybox alpine-keys apk-tools bash python3 nano jq curl ca-certificates-bundle linux-virt
rm -rf img; mkdir img; cp -a root/. img/
KV=$(ls img/lib/modules)
cp "img/boot/vmlinuz-virt" "$W/kernel.bin"
# Nur die Module behalten, die gebraucht werden
( cd img/lib/modules/$KV
  grep -hoE '^kernel/(net/9p/9pnet(_virtio)?|fs/9p/9p|drivers/net/virtio_net)\.ko\.gz:.*' modules.dep | tr -d ':' | tr ' ' '\n' | sort -u > /tmp/keep.$$
  find kernel -name '*.ko*' | while read -r f; do grep -qxF "$f" /tmp/keep.$$ || rm "$f"; done; rm -f vmlinuz /tmp/keep.$$ )
chroot img /sbin/depmod "$KV" 2>/dev/null || true
rm -rf img/boot img/var/cache/apk/* img/usr/lib/python3*/{ensurepip,idlelib,turtledemo,test} img/lib/apk/db/triggers
find img -name '*.pyc' -delete
printf 'http://dl-cdn.alpinelinux.org/alpine/latest-stable/main\nhttp://dl-cdn.alpinelinux.org/alpine/latest-stable/community\n' > img/etc/apk/repositories
install -m755 "$HERE/init" img/init; install -Dm755 "$HERE/torque-agent" img/usr/local/bin/torque-agent; cp "$HERE/profile" img/etc/profile
echo "nameserver 192.168.86.1" > img/etc/resolv.conf
command -v cpio >/dev/null || cpio() { chroot "$W/img" /bin/busybox cpio "$@"; }   # Busybox kann es auch
( cd img && find . | cpio -o -H newc 2>/dev/null | gzip -9 ) > initrd.gz
[ "$(stat -c %s initrd.gz)" -gt 5000000 ] || { echo 'initrd ist leer' >&2; exit 1; }
ls -la kernel.bin initrd.gz
