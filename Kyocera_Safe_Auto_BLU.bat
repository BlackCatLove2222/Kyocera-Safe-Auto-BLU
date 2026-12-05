@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title Kyocera Safe Auto BLU Tool [Full Auto]

echo ============================================================
echo Kyocera Bootloader Unlock Auto Tool [Full Auto + Restore]
echo ============================================================
echo.

echo [0/8] Checking WSL2 and unmuda tools...
wsl -u root bash -c "test -n \"$(find /root /home -maxdepth 4 -name cve31317.py 2>/dev/null | head -n 1)\"" >nul 2>&1
if errorlevel 1 (
    echo [INFO] Installing dependencies and cloning unmuda in WSL2...
    wsl -u root bash -c "apt-get update && apt-get install -y adb fastboot python3 python3-pip git usbutils libusb-1.0-0 && pip3 install --break-system-packages pyusb pyserial requests tqdm && git clone https://github.com/E2r7hN07Fl47/unmuda /root/unmuda"
    if errorlevel 1 (
        echo [GUARD-ERR] Failed to setup WSL2 environment.
        goto :ERR_EXIT
    )
)

echo [1/8] Waiting for Kyocera device [VID: 0482]...
call :AttachUSB "0482:"
if errorlevel 1 goto :ERR_EXIT

echo.
echo [2/8] Checking USB config and enabling DIAG mode [CVE-2024-31317]...
wsl -u root bash -c "chmod -R 666 /dev/bus/usb/ 2>/dev/null; adb start-server >/dev/null 2>&1"
for /f "delims=" %%i in ('wsl -u root adb shell getprop sys.usb.config 2^>nul') do set "USB_CFG=%%i"
set "USB_CFG=!USB_CFG: =!"
echo [INFO] Current USB config: !USB_CFG!

echo !USB_CFG! | findstr /i "diag" >nul
if errorlevel 1 (
    echo [INFO] Switching to DIAG mode...
    wsl -u root bash -c "TOOLS=$(dirname $(find /root /home -maxdepth 4 -name cve31317.py 2>/dev/null | head -n 1)); cd \"$TOOLS\" && (python3 cve31317.py --adb /usr/bin/adb --cmd 'echo c2V0cHJvcCBzeXMudXNiLmNvbmZpZyBkaWFnLG1vZGVtLGFkYg== | base64 -d | sh ;' >/dev/null 2>&1 &) && sleep 2 && adb shell am start -n com.android.settings/.Settings\$DevelopmentSettingsDashboardActivity >/dev/null 2>&1 && sleep 4"
    echo [WAIT] Waiting for DIAG device re-attach...
    timeout /t 3 /nobreak >nul
    call :AttachUSB "0482:"
    if errorlevel 1 goto :ERR_EXIT
    wsl -u root bash -c "chmod -R 666 /dev/bus/usb/ 2>/dev/null; adb start-server >/dev/null 2>&1"
    for /f "delims=" %%i in ('wsl -u root adb shell getprop sys.usb.config 2^>nul') do set "NEW_USB_CFG=%%i"
    echo !NEW_USB_CFG! | findstr /i "diag" >nul
    if errorlevel 1 (
        echo [GUARD-STOP] Failed to switch to DIAG mode [!NEW_USB_CFG!]. Reboot phone and retry.
        goto :ERR_EXIT
    )
)
echo [OK] DIAG mode active.

echo.
echo [3/8] Starting DIAG service [fs_sys_call_diag] and verifying PING...
wsl -u root bash -c "modprobe option 2>/dev/null; PID=$(lsusb -d 0482: 2>/dev/null | head -n 1 | awk '{print $6}' | cut -d: -f2); [ -n \"$PID\" ] && echo \"0482 $PID\" > /sys/bus/usb-serial/drivers/option1/new_id 2>/dev/null; sleep 1; chmod 666 /dev/ttyUSB* /dev/bus/usb/*/* 2>/dev/null"

for /f "delims=" %%i in ('wsl -u root adb shell getprop init.svc.fs_sys_call_diag 2^>nul') do set "SVC_STAT=%%i"
echo !SVC_STAT! | findstr /i "running" >nul
if errorlevel 1 (
    wsl -u root bash -c "TOOLS=$(dirname $(find /root /home -maxdepth 4 -name cve31317.py 2>/dev/null | head -n 1)); cd \"$TOOLS\" && python3 cve31317.py --adb /usr/bin/adb --cmd 'setprop ctl.start fs_sys_call_diag ;' --check-prop init.svc.fs_sys_call_diag=running"
    if errorlevel 1 (
        echo [GUARD-STOP] Failed to start fs_sys_call_diag. Reboot phone and retry.
        goto :ERR_EXIT
    )
) else (
    echo [OK] fs_sys_call_diag is already running.
)

wsl -u root bash -c "set -e; export PYTHONPATH=$(find /home /root -maxdepth 6 -name 'site-packages' 2>/dev/null | head -n 1); chmod 666 /dev/ttyUSB* 2>/dev/null || true; TOOLS=$(dirname $(find /root /home -maxdepth 4 -name cve31317.py 2>/dev/null | head -n 1)); cd \"$TOOLS\"; python3 -c \"from diag_transport import open_transport; t = open_transport(); assert t.ping(), 'DIAG ping failed'; print('[OK] DIAG PING success')\""
if errorlevel 1 (
    echo [GUARD-STOP] DIAG PING failed. Check USB cable or reboot phone.
    goto :ERR_EXIT
)

echo.
echo [4/8] Backing up chkcode partition [524,288 bytes]...
wsl -u root bash -c "echo c2V0IC1lCmV4cG9ydCBQWVRIT05QQVRIPSQoZmluZCAvaG9tZSAvcm9vdCAtbWF4ZGVwdGggNiAtbmFtZSAnc2l0ZS1wYWNrYWdlcycgMj4vZGV2L251bGwgfCBoZWFkIC1uIDEpClRPT0xTPSQoZGlybmFtZSAkKGZpbmQgL3Jvb3QgL2hvbWUgLW1heGRlcHRoIDQgLW5hbWUgY3ZlMzEzMTcucHkgMj4vZGV2L251bGwgfCBoZWFkIC1uIDEpKQpjZCAiJFRPT0xTIgpCSz0iL3Jvb3QvY2hrY29kZV9iYWNrdXBfJChkYXRlICslWSVtJWRfJUglTSVTKS5iaW4iCnB5dGhvbjMgYmFja3VwX2Noa2NvZGUucHkgLW8gIiRCSyIKU0laRT0kKHN0YXQgLWMlcyAiJEJLIikKaWYgWyAiJFNJWkUiIC1uZSA1MjQyODggXTsgdGhlbiBlY2hvICJbR1VBUkQtRVJSXSBJbnZhbGlkIGJhY2t1cCBzaXplOiAkU0laRSBieXRlcyI7IGV4aXQgMTsgZmkKY3AgIiRCSyIgL3Jvb3QvY2hrY29kZV9sYXRlc3QuYmluCmVjaG8gIltPS10gQmFja3VwIHZlcmlmaWVkOiAkQksgWzUyNCwyODggYnl0ZXNdIgo= | base64 -d | bash"
if errorlevel 1 (
    echo [GUARD-STOP] Backup failed. Aborting before any write operation.
    goto :ERR_EXIT
)

echo.
echo [5/8] Writing unlock flag to chkcode [unlock_chkcode.py]...
wsl -u root bash -c "set -e; export PYTHONPATH=$(find /home /root -maxdepth 6 -name 'site-packages' 2>/dev/null | head -n 1); TOOLS=$(dirname $(find /root /home -maxdepth 4 -name cve31317.py 2>/dev/null | head -n 1)); cd \"$TOOLS\"; python3 unlock_chkcode.py --backup /root/chkcode_latest.bin --yes"
if errorlevel 1 (
    echo [GUARD-STOP] unlock_chkcode.py failed.
    goto :ERR_EXIT
)

echo.
echo [6/8] Rebooting to Bootloader [Fastboot] mode...
wsl -u root adb reboot bootloader
timeout /t 5 /nobreak >nul
call :AttachFastboot
if errorlevel 1 (
    echo [GUARD-STOP] Fastboot device not detected. Ensure device is in Fastboot mode.
    goto :ERR_EXIT
)
wsl -u root bash -c "chmod -R 666 /dev/bus/usb/ 2>/dev/null"

echo.
echo [7/8] Sending 'fastboot flashing unlock'...
echo ============================================================
echo [ACTION REQUIRED] Look at your phone screen now!
echo Press VOLUME UP on your phone to confirm Bootloader Unlock.
echo After confirming on the phone, press any key here to restore chkcode.
echo ============================================================
wsl -u root fastboot flashing unlock
pause

echo.
echo [8/8] Restoring original chkcode partition and rebooting...
call :AttachFastboot
wsl -u root bash -c "set -e; chmod -R 666 /dev/bus/usb/ 2>/dev/null; fastboot flash chkcode /root/chkcode_latest.bin && fastboot reboot"
if errorlevel 1 (
    echo [GUARD-WARN] Auto-restore failed (device may have rebooted into OS).
    echo              Boot into Fastboot manually and run:
    echo              wsl -u root fastboot flash chkcode /root/chkcode_latest.bin
    goto :ERR_EXIT
)

echo.
echo [SUCCESS] Bootloader unlocked and original chkcode restored!
pause
exit /b 0

:AttachUSB
set "TARGET_ID=%~1"
set "FOUND_BUS="
for /l %%n in (1,1,15) do (
    for /f "tokens=1,2,*" %%a in ('usbipd list 2^>nul ^| findstr /i "%TARGET_ID%"') do (
        set "FOUND_BUS=%%a"
        set "FOUND_VID=%%b"
        set "FOUND_STATE=%%c"
    )
    if defined FOUND_BUS goto :DO_ATTACH
    timeout /t 2 /nobreak >nul
)
echo [GUARD-ERR] Device %TARGET_ID% not found via usbipd.
exit /b 1

:AttachFastboot
set "FOUND_BUS="
for /l %%n in (1,1,15) do (
    for /f "tokens=1,2,*" %%a in ('usbipd list 2^>nul ^| findstr /i "0482: 18d1:"') do (
        set "FOUND_BUS=%%a"
        set "FOUND_VID=%%b"
        set "FOUND_STATE=%%c"
    )
    if defined FOUND_BUS goto :DO_ATTACH
    timeout /t 2 /nobreak >nul
)
exit /b 1

:DO_ATTACH
echo [USB] Found BUSID=!FOUND_BUS! ID=!FOUND_VID!
echo !FOUND_STATE! | findstr /i "Attached" >nul
if errorlevel 1 (
    usbipd bind --force --busid !FOUND_BUS! >nul 2>&1
    usbipd attach --wsl --busid !FOUND_BUS! >nul 2>&1
    timeout /t 2 /nobreak >nul
)
exit /b 0

:ERR_EXIT
echo.
pause
exit /b 1
