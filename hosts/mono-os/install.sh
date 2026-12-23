# Erases ONE disk and installs the prebuilt mono_os system on it.
# Wrapped by ./iso.nix (writeShellApplication: strict mode and shellcheck), which
# provides SYSTEM, USERNAME, KEYMAP, SOURCE and VOLUME.

die() {
  echo "mono-install: $*" >&2
  exit 1
}

# Also reached on Ctrl-C and on any failed command (set -e), so an interrupted
# install says so instead of dropping to a prompt that looks like success. The
# unmount is what lets a second run open the disk again.
erased=no
finish() {
  local status=$?
  umount -qR /mnt || true
  [ "$status" != 0 ] || return 0
  if [ "$erased" = yes ]; then echo "mono-install: $disk was already erased" >&2; fi
  echo "mono-install: NOT installed. Run: sudo mono-install" >&2
}
trap finish EXIT

min_gib=40

[ "$(id -u)" = 0 ] || die "must run as root"
[ -d /sys/firmware/efi ] || die "booted in legacy BIOS mode; boot this medium in UEFI mode"

# The disk this ISO was booted from. By volume label and not by the /iso mount,
# which is a tmpfs when booted with "copy to RAM". Walks up to the physical disk,
# because under Ventoy the volume is a device-mapper node on top of the USB drive.
live=
medium=$(blkid -c /dev/null -L "$VOLUME" || true)
if [ -n "$medium" ]; then
  live=$(lsblk -nrspo NAME,TYPE "$medium" | awk '$2 == "disk" { print $1 }')
fi

disks=()
while read -r name type size ro; do
  if [ "$type" != disk ] || [ "$ro" != 0 ]; then continue; fi
  if [ "$size" -lt $((min_gib * 1024 ** 3)) ]; then continue; fi
  case "$name" in /dev/zram*) continue ;; esac
  if grep -qxF "$name" <<<"$live"; then continue; fi
  disks+=("$name")
done < <(lsblk -dnrbpo NAME,TYPE,SIZE,RO)
[ "${#disks[@]}" -gt 0 ] || die "no disk of at least $min_gib GiB found (the boot medium is never offered)"

echo
echo "=== mono_os installer ==="
echo "Keyboard layout: $KEYMAP (same as the login screen)"
echo
lsblk -dpo NAME,SIZE,TRAN,MODEL "${disks[@]}"
echo

PS3="Disk to install on (number): "
select disk in "${disks[@]}"; do
  [ -n "$disk" ] && break
done
[ -n "${disk:-}" ] || die "no disk chosen"

echo
echo "EVERYTHING on $disk will be erased:"
lsblk -po NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$disk"
echo
read -rp "Type ${disk#/dev/} to confirm: " answer
[ "$answer" = "${disk#/dev/}" ] || die "not confirmed, nothing was changed"

while :; do
  # IFS= keeps leading and trailing spaces, which the login screen will expect.
  IFS= read -rsp "Password for user $USERNAME: " password && echo
  IFS= read -rsp "Repeat it: " repeated && echo
  [ -n "$password" ] && [ "$password" = "$repeated" ] && break
  echo "Empty or different, try again."
done

# nvme0n1 and mmcblk0 separate the partition number with a p; sda does not.
case "$disk" in *[0-9]) part="${disk}p" ;; *) part="$disk" ;; esac

# The installed system finds its filesystems by label, so a second disk with the
# same labels would make the boot ambiguous. Checked before anything is written.
for label in mono_root MONO_BOOT; do
  while read -r other; do
    [ "$(lsblk -ndpo PKNAME "$other")" = "$disk" ] ||
      die "$other is already labelled $label; disconnect that disk or relabel it first"
  done < <(blkid -c /dev/null -t LABEL="$label" -o device || true)
done

echo "Partitioning $disk..."
# wipefs opens the disk exclusively: a disk in use fails here, still untouched.
wipefs -qa "$disk" ||
  die "$disk is in use. If it holds LVM or RAID, run 'sudo vgchange -an' or 'sudo mdadm --stop --scan' first"
erased=yes
sgdisk --zap-all "$disk" >/dev/null
sgdisk -n1:0:+1G -t1:ef00 -c1:MONO_BOOT -n2:0:0 -t2:8300 -c2:mono_root "$disk" >/dev/null
udevadm settle
# Signatures left at the same offsets by an older layout would confuse the
# by-label lookup at boot.
wipefs -qa "${part}1" "${part}2"
mkfs.fat -F32 -n MONO_BOOT "${part}1" >/dev/null
mkfs.ext4 -qF -L mono_root "${part}2"

# Explicit types: right after mkfs, mount's own detection still sees a blank
# partition, and its fallback only tries filesystems the live kernel has loaded.
mount -t ext4 "${part}2" /mnt
mount -t vfat --mkdir -o umask=0077 "${part}1" /mnt/boot

echo "Copying the system (several minutes)..."
nixos-install --root /mnt --system "$SYSTEM" --no-root-passwd --no-channel-copy

echo "Setting up $USERNAME..."
home=/home/$USERNAME
cp -r "$SOURCE" "/mnt$home/nixos-config"
chmod -R u+w "/mnt$home/nixos-config"
nixos-enter --root /mnt --silent -c "chown -R $USERNAME:users $home/nixos-config"
nixos-enter --root /mnt --silent -c chpasswd <<<"$USERNAME:$password"
# Nothing else can log in (root is locked, ssh takes keys only), so check it.
grep -q "^$USERNAME:[$]" /mnt/etc/shadow || die "the password was not set"

umount -R /mnt
echo
echo "Done. Remove the USB drive and run: reboot"
echo "Log in as $USERNAME. This configuration is in $home/nixos-config."
