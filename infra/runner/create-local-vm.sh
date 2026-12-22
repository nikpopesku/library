#!/usr/bin/env bash
set -euo pipefail

[[ $(uname -m) == x86_64 && -r /dev/kvm && -w /dev/kvm ]] || { echo 'KVM access is required.' >&2; exit 1; }
: "${LIBRARY_VM_DIR:?Set LIBRARY_VM_DIR to a private directory outside the Git checkout}"
[[ $LIBRARY_VM_DIR == /* && $LIBRARY_VM_DIR != *' '* ]] || { echo 'Use an absolute path without spaces.' >&2; exit 1; }
for tool in curl qemu-img qemu-system-x86_64 ssh-keygen xorriso python3; do
    command -v "$tool" >/dev/null
done
umask 077
mkdir -p "$LIBRARY_VM_DIR"
chmod 700 "$LIBRARY_VM_DIR"
cd "$LIBRARY_VM_DIR"
[[ ! -e disk.qcow2 ]] || { echo 'VM already exists; refusing to replace its disk.' >&2; exit 1; }

image=ubuntu-24.04-minimal-cloudimg-amd64.img
image_base=https://cloud-images.ubuntu.com/minimal/releases/noble/release
if command -v aria2c >/dev/null; then
    aria2c --continue=true --max-connection-per-server=8 --split=8 --min-split-size=8M \
        --summary-interval=30 --console-log-level=warn --download-result=hide \
        --auto-file-renaming=false --out="$image" "$image_base/$image"
else
    curl --fail --location --retry 3 "$image_base/$image" -o "$image"
fi
curl --fail --location --retry 3 "$image_base/SHA256SUMS" -o SHA256SUMS
python3 - "$image" <<'PY'
import hashlib
import pathlib
import sys

image = pathlib.Path(sys.argv[1])
checksums = dict(line.split(maxsplit=1)[::-1] for line in pathlib.Path('SHA256SUMS').read_text().splitlines())
expected = checksums.get(image.name) or checksums.get('*' + image.name)
with image.open('rb') as stream:
    actual = hashlib.file_digest(stream, 'sha256').hexdigest()
if not expected or actual != expected:
    raise SystemExit('Ubuntu image checksum mismatch')
PY
qemu-img convert -O qcow2 "$image" disk.qcow2
qemu-img resize disk.qcow2 80G
ssh-keygen -q -t ed25519 -N '' -C library-runner-admin -f admin-key
python3 <<'PY'
import json
import pathlib

key = pathlib.Path('admin-key.pub').read_text().strip()
pathlib.Path('user-data').write_text('''#cloud-config
hostname: library-runner
manage_etc_hosts: true
disable_root: true
ssh_pwauth: false
users:
  - name: runneradmin
    groups: [adm, sudo]
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    lock_passwd: true
    ssh_authorized_keys:
      - ''' + json.dumps(key) + '''
''')
pathlib.Path('meta-data').write_text('instance-id: library-runner-v1\nlocal-hostname: library-runner\n')
PY
xorriso -as mkisofs -quiet -output seed.iso -volid cidata -joliet -rock user-data meta-data
cat > run-vm.sh <<'RUN'
#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
exec qemu-system-x86_64 -name library-runner -enable-kvm -cpu host -smp 4 -m 8192 \
    -drive file=disk.qcow2,if=virtio,format=qcow2,discard=unmap \
    -drive file=seed.iso,media=cdrom,readonly=on \
    -netdev user,id=net0,hostfwd=tcp:127.0.0.1:2229-:22 \
    -device virtio-net-pci,netdev=net0 \
    -device virtio-rng-pci -display none -monitor none -serial file:console.log \
    -qmp unix:qmp.sock,server=on,wait=off
RUN
chmod 700 run-vm.sh
cat > stop-vm.py <<'STOP'
import json
import socket

with socket.socket(socket.AF_UNIX) as connection:
    connection.settimeout(90)
    connection.connect('qmp.sock')
    stream = connection.makefile('rwb', buffering=0)
    stream.readline()
    for command in ('qmp_capabilities', 'system_powerdown'):
        stream.write(json.dumps({'execute': command}).encode() + b'\n')
        while True:
            message = json.loads(stream.readline())
            if 'error' in message:
                raise SystemExit(message['error'])
            if 'return' in message:
                break
    while stream.readline():
        pass
STOP
cat > library-runner-vm.service <<UNIT
[Unit]
Description=Library GitHub Actions runner VM
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$LIBRARY_VM_DIR/run-vm.sh
ExecStop=/usr/bin/python3 $LIBRARY_VM_DIR/stop-vm.py
WorkingDirectory=$LIBRARY_VM_DIR
Restart=on-failure
RestartSec=10
TimeoutStopSec=120
KillSignal=SIGTERM
MemoryMax=10G
TasksMax=4096
UMask=0077

[Install]
WantedBy=default.target
UNIT
echo "VM created in $LIBRARY_VM_DIR. Install and start the generated user systemd unit."
