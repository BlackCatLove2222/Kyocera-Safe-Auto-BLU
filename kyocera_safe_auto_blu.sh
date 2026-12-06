#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Kyocera Bootloader Unlock Auto Tool [Linux Native Edition]
# ============================================================

if [ "$EUID" -ne 0 ]; then
    echo "[GUARD-ERR] Root privileges required. Run with: sudo bash $0"
    exit 1
fi

MM_WAS_ACTIVE=0
cleanup() {
    if [ "$MM_WAS_ACTIVE" -eq 1 ]; then
        systemctl start ModemManager 2>/dev/null || true
    fi
}
on_error() {
    local line=$1
    echo ""
    echo "[GUARD-STOP] Aborted or error occurred on line $line. Original chkcode (if backed up): /root/chkcode_latest.bin"
}
trap 'on_error $LINENO' ERR
trap cleanup EXIT

echo "============================================================"
echo "Kyocera Bootloader Unlock Auto Tool [Linux Native + Safe-Guard]"
echo "============================================================"
echo ""
echo "Select Target Device Profile:"
echo "  [1] KYG01 / BALMUDA Phone (Verified - Full Auto)"
echo "  [2] TORQUE G04 / DuraForce Pro 2 (Experimental - Manual Fastboot)"
echo "  [3] Other Kyocera Snapdragon (Generic Mode)"
echo "  [4] Safe Check Only (DIAG PING & Backup ONLY - No Write)"
echo "============================================================"
read -rp "Enter number [1-4]: " DEV_CHOICE

FB_METHOD="AUTO"
DRY_RUN=0
STRICT_SIZE=1

case "$DEV_CHOICE" in
    1) echo "[PROFILE] Verified mode selected." ;;
    2) echo "[PROFILE] Experimental mode selected [Manual Fastboot prompt enabled]."; FB_METHOD="MANUAL"; STRICT_SIZE=0 ;;
    3) echo "[PROFILE] Generic mode selected. Use at your own risk."; FB_METHOD="MANUAL"; STRICT_SIZE=0 ;;
    4) echo "[PROFILE] Safe Check Only mode selected. No partition will be modified."; DRY_RUN=1; STRICT_SIZE=0 ;;
    *) echo "[ERR] Invalid selection."; exit 1 ;;
esac

echo ""
echo "[0/8] Checking dependencies and unmuda tools..."
TOOLS_DIR=$(dirname "$(find /root /home -maxdepth 4 -name 'cve31317.py' 2>/dev/null | head -n 1)" 2>/dev/null || true)

if [ -z "$TOOLS_DIR" ] || [ "$TOOLS_DIR" = "." ]; then
    echo "[INFO] Installing dependencies and cloning unmuda..."
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update
        apt-get install -y adb fastboot python3 python3-pip git usbutils libusb-1.0-0
    fi
    pip3 install --break-system-packages pyusb pyserial requests tqdm 2>/dev/null || pip3 install pyusb pyserial requests tqdm
    git clone https://github.com/E2r7hN07Fl47/unmuda /root/unmuda
    TOOLS_DIR="/root/unmuda/tools"
fi

SITE_PKGS=$(find /home /root /usr -maxdepth 6 -name 'site-packages' 2>/dev/null | head -n 1 || true)
[ -n "$SITE_PKGS" ] && export PYTHONPATH="$SITE_PKGS:${PYTHONPATH:-}"
echo "[OK] Tools directory: $TOOLS_DIR"

if systemctl is-active --quiet ModemManager 2>/dev/null; then
    echo "[INFO] Temporarily stopping ModemManager to prevent DIAG port conflict..."
    systemctl stop ModemManager 2>/dev/null || true
    MM_WAS_ACTIVE=1
fi

echo ""
echo "[1/8] Waiting for Kyocera device [VID: 0482]..."
FOUND_USB=""
for _ in $(seq 1 15); do
    FOUND_USB=$(lsusb -d 0482: 2>/dev/null | head -n 1 || true)
    [ -n "$FOUND_USB" ] && break
    sleep 2
done

if [ -z "$FOUND_USB" ]; then
    echo "[GUARD-ERR] Kyocera device (VID: 0482) not found. Check USB cable and USB debugging."
    exit 1
fi
echo "[USB] Found: $FOUND_USB"

echo ""
echo "[2/8] Checking USB config and enabling DIAG mode [CVE-2024-31317]..."
adb start-server >/dev/null 2>&1
timeout 30 adb wait-for-device || { echo "[GUARD-ERR] adb device not ready (authorize USB debugging on the phone)."; exit 1; }
USB_CFG=$(adb shell getprop sys.usb.config 2>/dev/null | tr -d '\r\n ' || true)
echo "[INFO] Current USB config: $USB_CFG"

if [[ "$USB_CFG" != *"diag"* ]]; then
    echo "[INFO] Switching to DIAG mode..."
    cd "$TOOLS_DIR"
    if ! python3 cve31317.py --adb "$(command -v adb)"; then
        echo "[GUARD-STOP] CVE-2024-31317 injection failed. Reboot phone and retry."
        exit 1
    fi

    # Release ADB interface (class ff / subclass 66 / protocol 1) if previously claimed by option driver
    for _dev in /sys/bus/usb/devices/*; do
        [ -r "$_dev/idVendor" ] || continue
        [ "$(cat "$_dev/idVendor")" = "0482" ] || continue
        for _ifc in "$_dev":1.*; do
            [ -r "$_ifc/bInterfaceSubClass" ] || continue
            if [ "$(cat "$_ifc/bInterfaceSubClass")" = "66" ] && \
               [ "$(cat "$_ifc/bInterfaceProtocol" 2>/dev/null)" = "1" ]; then
                echo "[INFO] Releasing ADB interface $(basename "$_ifc") from option driver."
                echo -n "$(basename "$_ifc")" > /sys/bus/usb/drivers/option/unbind 2>/dev/null || true
                adb kill-server >/dev/null 2>&1 || true
            fi
        done
    done

    timeout 30 adb wait-for-device || true
    NEW_USB_CFG=$(adb shell getprop sys.usb.config 2>/dev/null | tr -d '\r\n ' || true)
    if [[ "$NEW_USB_CFG" != *"diag"* ]] && ! lsusb -d 0482:0a9d >/dev/null 2>&1; then
        echo "[GUARD-STOP] Failed to switch to DIAG mode [$NEW_USB_CFG]. Reboot phone and retry."
        exit 1
    fi
fi
echo "[OK] DIAG mode active."

echo ""
echo "[3/8] Starting DIAG service [fs_sys_call_diag] and verifying PING..."
chmod 666 /dev/ttyUSB* 2>/dev/null || true

SVC_STAT=$(adb shell getprop init.svc.fs_sys_call_diag 2>/dev/null | tr -d '\r\n ' || true)
if [ "$SVC_STAT" != "running" ]; then
    cd "$TOOLS_DIR"
    python3 cve31317.py --adb "$(command -v adb)" --cmd 'setprop ctl.start fs_sys_call_diag ;' --check-prop init.svc.fs_sys_call_diag=running
else
    echo "[OK] fs_sys_call_diag is already running."
fi

cd "$TOOLS_DIR"
python3 -c "from diag_transport import open_transport; t = open_transport(); assert t.ping(), 'DIAG ping failed'; print('[OK] DIAG PING success')"

echo ""
echo "[4/8] Backing up chkcode partition..."
cd "$TOOLS_DIR"
BK_FILE="/root/chkcode_backup_$(date +%Y%m%d_%H%M%S).bin"
python3 backup_chkcode.py -o "$BK_FILE"

BK_SIZE=$(stat -c%s "$BK_FILE")
if [ "$STRICT_SIZE" -eq 1 ] && [ "$BK_SIZE" -ne 524288 ]; then
    echo "[GUARD-STOP] Invalid backup size: $BK_SIZE bytes (expected 524,288 bytes). Aborting."
    exit 1
elif [ "$BK_SIZE" -le 0 ]; then
    echo "[GUARD-STOP] Backup file is empty (0 bytes). Aborting."
    exit 1
fi

cp "$BK_FILE" /root/chkcode_latest.bin
echo "[OK] Backup verified: $BK_FILE [$BK_SIZE bytes]"

if [ "$DRY_RUN" -eq 1 ]; then
    echo ""
    echo "============================================================"
    echo "[DRY-RUN COMPLETE] DIAG PING & chkcode backup succeeded!"
    echo "Backup saved at: /root/chkcode_latest.bin"
    echo "No partition was modified."
    echo "============================================================"
    exit 0
fi

echo ""
echo "[5/8] Writing unlock flag to chkcode [unlock_chkcode.py]..."
cd "$TOOLS_DIR"
python3 unlock_chkcode.py --backup /root/chkcode_latest.bin --yes

echo ""
echo "[6/8] Entering Bootloader [Fastboot] mode..."
if [ "$FB_METHOD" = "AUTO" ]; then
    adb reboot bootloader
else
    echo "============================================================"
    echo "[MANUAL FASTBOOT REQUIRED]"
    echo "Power off your device completely, then hold VOLUME DOWN + POWER"
    echo "until the Fastboot screen appears."
    read -rp "Press Enter once the device is in Fastboot mode..."
fi

echo "[WAIT] Waiting for Fastboot device..."
FB_FOUND=""
for _ in $(seq 1 20); do
    FB_FOUND=$(fastboot devices 2>/dev/null | head -n 1 || true)
    [ -n "$FB_FOUND" ] && break
    sleep 2
done

if [ -z "$FB_FOUND" ]; then
    echo "[GUARD-STOP] Fastboot device not detected."
    exit 1
fi
echo "[OK] Fastboot detected: $FB_FOUND"

echo ""
echo "[7/8] Sending 'fastboot flashing unlock'..."
echo "============================================================"
echo "[ACTION REQUIRED] Look at your phone screen now!"
echo "The phone will show the unlock confirmation."
echo "Press VOLUME UP on the phone to accept it."
echo "(this command blocks until you answer on the device)"
echo "============================================================"
fastboot flashing unlock || true
echo "[INFO] 'fastboot flashing unlock' returned."

echo ""
echo "[8/8] Restoring original chkcode partition and rebooting..."
sleep 2
if [ -z "$(fastboot devices 2>/dev/null)" ]; then
    echo "[WARN] Fastboot device not immediately visible (device may have rebooted into OS)."
    echo "       If the phone rebooted into Android OS, power it off and enter Fastboot"
    echo "       (VOLUME DOWN + POWER), then press Enter to restore chkcode."
    read -rp "Press Enter when ready in Fastboot mode..."
fi

fastboot flash chkcode /root/chkcode_latest.bin
fastboot reboot

echo ""
echo "============================================================"
echo "[SUCCESS] Bootloader unlocked and original chkcode restored!"
echo "Backup archive: $BK_FILE"
echo "============================================================"
