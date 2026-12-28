#!/bin/busybox ash
# Messages go to the kernel log so they remain visible in dmesg/journalctl.
log() {
  echo "[marble-init] $*" > /dev/kmsg 2>/dev/null
  echo "[marble-init] $*" > /dev/console 2>/dev/null
}

cmdline=$(cat /proc/cmdline) || exit 1
case " $cmdline " in
  *" marble.debug=y "*) usb_role=device ;;
  *) usb_role=host ;;
esac

role_set=0
for role in /sys/class/usb_role/*/role; do
  [ -e "$role" ] || continue
  if printf '%s\n' "$usb_role" > "$role"; then
    role_set=1
    log "$role: $(cat "$role" 2>/dev/null)"
  else
    log "could not set $role to $usb_role"
  fi
done
[ "$role_set" -eq 1 ] || log "USB role $usb_role not set"

[ "$usb_role" = device ] || exit 0

log "starting USB RNDIS debug shell"

mkdir -p /sys/kernel/config
mount -t configfs configfs /sys/kernel/config 2>/dev/null || true

G=/sys/kernel/config/usb_gadget/g1
# In dual-role (OTG) mode dwc3 registers the UDC asynchronously after a role change.
UDC=
i=0
while [ "$i" -lt 15 ]; do
  UDC=$(ls /sys/class/udc 2>/dev/null | head -n 1)
  [ -n "$UDC" ] && break
  sleep 1
  i=$((i + 1))
done
if [ -z "$UDC" ]; then
  log "no UDC found"
  exit 0
fi
log "using UDC $UDC"

mkdir -p "$G/strings/0x409" "$G/configs/c.1/strings/0x409"
echo 0x18d1 > "$G/idVendor" 2>/dev/null || true
echo 0xd001 > "$G/idProduct" 2>/dev/null || true
echo Xiaomi > "$G/strings/0x409/manufacturer" 2>/dev/null || true
echo marble-debug > "$G/strings/0x409/serialnumber" 2>/dev/null || true
echo "marble debug" > "$G/strings/0x409/product" 2>/dev/null || true
echo "USB debug" > "$G/configs/c.1/strings/0x409/configuration" 2>/dev/null || true

FN=rndis.usb0
mkdir -p "$G/functions/$FN" 2>/dev/null || true
if [ ! -d "$G/functions/$FN" ]; then
  FN=ncm.usb0
  mkdir -p "$G/functions/$FN" 2>/dev/null || true
fi
ln -sfn "$G/functions/$FN" "$G/configs/c.1/$FN" 2>/dev/null || true

if [ -z "$(cat "$G/UDC" 2>/dev/null)" ]; then
  echo "$UDC" > "$G/UDC" 2>/dev/null || log "could not bind gadget $FN to $UDC"
fi

IFNAME=
i=0
while [ "$i" -lt 30 ]; do
  IFNAME=$(cat "$G/functions/$FN/ifname" 2>/dev/null) || IFNAME=
  [ -n "$IFNAME" ] && break
  sleep 1
  i=$((i + 1))
done
[ -n "$IFNAME" ] || IFNAME=rndis0

ifconfig "$IFNAME" 172.16.42.1 netmask 255.255.255.0 up 2>/dev/null || \
  ifconfig "$IFNAME" 172.16.42.1 2>/dev/null || true

killall telnetd 2>/dev/null || true
telnetd -p 23 -l /bin/sh 2>/dev/null || telnetd 2>/dev/null || true

log "telnet 172.16.42.1 ($IFNAME, UDC state $(cat /sys/class/udc/$UDC/state 2>/dev/null))"
