#!/usr/bin/env bash
# Runs inside the host's WSL tools distro. Only the public SSH key goes on the DVD.
set -euo pipefail
[[ ! -t 0 ]] || { echo "Run through build-vm.ps1 with piped credentials" >&2; exit 1; }
iso=$(wslpath -u "$1")
out=$(wslpath -u "$2")
folder=$3
vendor=$4
here=$(cd "$(dirname "$0")" && pwd)
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
rig=$stage/rig
mkdir -p "$rig"
driver="/usr/lib/wsl/drivers/$folder"
required=libnvwgf2umx.so
if [[ $vendor == AMD ]]; then required=amdxc64.so; fi
[[ -r "$driver/$required" ]] || { echo "Missing $driver/$required in host driver package" >&2; exit 1; }
mkdir -p "$stage/wsl/drivers/$folder" "$stage/wsl/lib"
find "$driver" -maxdepth 1 -type f \( -name '*.so*' -o -name 'nvidia-smi' -o -name 'nvcubins.bin' \) -exec cp -L -t "$stage/wsl/drivers/$folder" -- {} +
for lib in libdxcore.so libd3d12.so libd3d12core.so; do
    cp -L "/usr/lib/wsl/lib/$lib" "$stage/wsl/lib/"
done
ln -s libd3d12core.so "$stage/wsl/lib/libD3D12Core.so"
tar -C "$stage" -czf "$rig/driver.tar.gz" wsl
cp "$here"/{configure.sh,install-steam.sh,install-dxg.sh,install-vulkan.sh,verify.sh,run-proton.sh,start-steam.sh} "$here/../rig.sh" "$here/../launch_option.py" "$rig/"
cp "$here/firstboot.service" "$rig/"
mkdir -p "$rig/steam-tools"
cp "$here/steam-zenity.sh" "$rig/steam-tools/zenity"
cp "$here/user_settings.py" "$rig/"
[[ ! -e "$out/tester_key" && ! -e "$out/tester_key.pub" ]] || { echo "SSH key already exists" >&2; exit 1; }
ssh-keygen -q -t ed25519 -N '' -C rats-linux-rig -f "$out/tester_key" </dev/null
read -r password
password=${password%$'\r'}
hash=$(printf '%s\n' "$password" | openssl passwd -6 -stdin)
unset password
sed -e "s|@@HASH@@|$hash|" -e "s|@@KEY@@|$(cat "$out/tester_key.pub")|" \
    -e "s|@@ADDRESS@@|$5|" -e "s|@@GATEWAY@@|$6|" -e "s|@@DNS@@|$7|" \
    "$here/autoinstall.yaml" > "$stage/autoinstall.yaml"
xorriso -osirrox on -indev "$iso" -extract /boot/grub/grub.cfg "$stage/grub.cfg" -extract /md5sum.txt "$stage/md5sum.txt"
chmod u+w "$stage/grub.cfg" "$stage/md5sum.txt"
sed -i -E 's/^set timeout=.*/set timeout=1/; s@(/casper/vmlinuz +)@\1autoinstall noprompt @' "$stage/grub.cfg"
grep -q 'vmlinuz .*autoinstall' "$stage/grub.cfg"
hash=$(md5sum "$stage/grub.cfg" | cut -d' ' -f1)
sed -i -E "s|^[a-f0-9]{32}( +\\./boot/grub/grub.cfg)|$hash\\1|" "$stage/md5sum.txt"
xorriso -indev "$iso" -outdev "$out/installer.iso" -overwrite on \
    -map "$stage/grub.cfg" /boot/grub/grub.cfg -map "$stage/md5sum.txt" /md5sum.txt \
    -map "$stage/autoinstall.yaml" /autoinstall.yaml -map "$rig" /rig \
    -boot_image any replay -commit -end
