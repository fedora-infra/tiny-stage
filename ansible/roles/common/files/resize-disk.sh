#!/bin/sh

set -x

part_count=$(ls -1 /dev/vda? | wc -l)
echo ", +" | sfdisk -N $part_count -a --no-reread --no-tell-kernel /dev/vda
partprobe
dev_size=$(btrfs filesystem usage --raw / | awk '/Device size:/ { print $3 }')
dev_missing=$(btrfs filesystem usage --raw / | awk '/Device missing:/ { print $3 }')
dev_slack=$(btrfs filesystem usage --raw / | awk '/Device slack:/ { print $3 }')
fs_size=$(expr $dev_size + $dev_missing + $dev_slack)
part_size=$(blockdev --getsize64 /dev/vda3)
if [ "$fs_size" -eq "$part_size" ]; then
    echo "Nothing to resize"
    exit 0
fi
btrfs filesystem resize 1:max /

