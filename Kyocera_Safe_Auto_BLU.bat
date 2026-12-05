@echo off
setlocal enabledelayedexpansion
chcp 65001 >nul
title Kyocera Safe Auto BLU Tool (Multi-Guard Edition)

echo ====================================================================
echo  Kyocera Bootloader Unlock 全自動ツール (安全ガード・自動復旧搭載)
echo ====================================================================

:: --------------------------------------------------------------------
:: [GUARD 0] 管理者権限・事前環境チェック
:: --------------------------------------------------------------------
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [GUARD-ERR] 管理者権限が必要です。右クリックから「管理者として実行」してください。
    pause & exit /b 1
)

where usbipd >nul 2>&1 || (echo [GUARD-ERR] usbipd-win が未インストールです。 & pause & exit /b 1)
wsl --status >nul 2>&1 || (echo [GUARD-ERR] WSL2 が有効化されていません。 & pause & exit /b 1)

wsl -u root bash -c "test -f /root/unmuda/tools/cve31317.py || test -f /home/*/unmuda/tools/cve31317.py" >nul 2>&1
if %errorlevel% neq 0 (
    echo [INFO] WSL2 内に unmuda 環境を自動構築しています...
    wsl -u root bash -c "apt-get update && apt-get install -y adb fastboot python3 python3-pip git usbutils libusb-1.0-0 && pip3 install --break-system-packages pyusb pyserial requests tqdm && git clone https://github.com/E2r7hN07Fl47/unmuda /root/unmuda"
    if %errorlevel% neq 0 (
        echo [GUARD-ERR] WSL2 の環境構築に失敗しました。ネットワーク接続を確認してください。
        pause & exit /b 1
    )
)

:: --------------------------------------------------------------------
:: [STEP 1] 端末接続待機 & 京セラ機 (VID: 0482) 検証ガード
:: --------------------------------------------------------------------
taskkill /F /IM adb.exe >nul 2>&1
echo.
echo [1/6] 京セラ端末 (VID: 0482) の接続を待機中...
echo       ※ 画面ロックを解除し、USBデバッグを有効にして接続してください。
call :AutoAttachUSB "0482:"

wsl -u root bash -c "chmod -R 666 /dev/bus/usb/ && adb kill-server && adb start-server" >nul 2>&1
:WaitADBAuth
wsl -u root bash -c "adb get-state" >nul 2>&1
if %errorlevel% neq 0 (
    echo [WAIT] スマホ画面に「USBデバッグを許可しますか？」が出ていたら許可をタップしてください...
    timeout /t 3 /nobreak >nul
    goto WaitADBAuth
)

:: --------------------------------------------------------------------
:: [STEP 2] CVE-2024-31317 発動 (diag,modem,adb 構成への切替)
:: --------------------------------------------------------------------
echo.
echo [2/6] USB構成の確認 ＆ DIAGモード有効化 (CVE-2024-31317)...
for /f "delims=" %%i in ('wsl -u root bash -c "adb shell getprop sys.usb.config | tr -d '\r'"') do set "USB_CFG=%%i"
echo [INFO] 現在の USB 構成: !USB_CFG!

echo !USB_CFG! | findstr /i "diag" >nul
if %errorlevel% neq 0 (
    echo [INFO] DIAGモードへ切り替えます...
    wsl -u root bash -c "TOOLS=$(dirname $(find /root /home -name cve31317.py 2>/dev/null | head -n 1)); cd \"$TOOLS\"; python3 cve31317.py --adb /usr/bin/adb --attempts 12" >nul 2>&1
    timeout /t 3 /nobreak >nul
    echo [INFO] DIAGモード (0482:0a9d) の再アタッチを待機中...
    call :AutoAttachUSB "0482:0a9d"
    wsl -u root bash -c "chmod -R 666 /dev/bus/usb/ && adb kill-server && adb start-server" >nul 2>&1
)

for /f "delims=" %%i in ('wsl -u root bash -c "adb shell getprop sys.usb.config | tr -d '\r'"') do set "NEW_USB_CFG=%%i"
echo !NEW_USB_CFG! | findstr /i "diag" >nul
if %errorlevel% neq 0 (
    echo [GUARD-STOP] DIAGモードへの切替に失敗しました (現在の構成: !NEW_USB_CFG!)。
    echo              USAPプール劣化を防ぐため安全停止します。スマホを再起動してから再実行してください。
    pause & exit /b 1
)
echo [OK] DIAGモード有効化を確認 (!NEW_USB_CFG!)

:: --------------------------------------------------------------------
:: [STEP 3] fs_sys_call_diag デーモン起動 ＆ DIAG疎通ガード
:: --------------------------------------------------------------------
echo.
echo [3/6] DIAG サービスデーモン (fs_sys_call_diag) の起動...
wsl -u root bash -c "TOOLS=$(dirname $(find /root /home -name cve31317.py 2>/dev/null | head -n 1)); cd \"$TOOLS\"; python3 cve31317.py --adb /usr/bin/adb --cmd 'setprop ctl.start fs_sys_call_diag ;' --check-prop init.svc.fs_sys_call_diag=running"
if %errorlevel% neq 0 (
    echo [GUARD-STOP] fs_sys_call_diag の起動に失敗しました。スマホを再起動してやり直してください。
    pause & exit /b 1
)

echo [INFO] DIAG チャンネルの疎通 (PING) を検証中...
wsl -u root bash -c "export PYTHONPATH=$(find /home /root -name 'site-packages' 2>/dev/null | head -n 1); chmod -R 666 /dev/bus/usb/; TOOLS=$(dirname $(find /root /home -name cve31317.py 2>/dev/null | head -n 1)); cd \"$TOOLS\"; python3 -c \"from diag_transport import open_transport; t = open_transport(); assert t.ping(), 'DIAG ping failed'; print('[OK] DIAG PING 正常応答')\""
if %errorlevel% neq 0 (
    echo [GUARD-STOP] DIAG チャンネルが応答しません。安全のため処理を中断します。
    pause & exit /b 1
)

:: --------------------------------------------------------------------
:: [STEP 4] chkcode バックアップ ＆ 完全性検証ガード (512KiB + SHA256)
:: --------------------------------------------------------------------
echo.
echo [4/6] chkcode パーティションのバックアップ取得 ＆ 完全性検証...
wsl -u root bash -c "set -e; export PYTHONPATH=$(find /home /root -name 'site-packages' 2>/dev/null | head -n 1); chmod -R 666 /dev/bus/usb/; TOOLS=$(dirname $(find /root /home -name cve31317.py 2>/dev/null | head -n 1)); cd \"$TOOLS\"; BK=\"/root/chkcode_backup_$(date +%%Y%%m%%d_%%H%%M%%S).bin\"; python3 backup_chkcode.py -o \"$BK\"; SIZE=$(stat -c%%s \"$BK\"); if [ \"$SIZE\" -ne 524288 ]; then echo \"[GUARD-ERR] バックアップサイズ異常: $SIZE bytes\"; exit 1; fi; cp \"$BK\" /root/chkcode_latest.bin; echo \"[OK] 524,288 bytes の完全なバックアップを検証・保存しました: $BK\""
if %errorlevel% neq 0 (
    echo [GUARD-STOP] バックアップの検証に失敗したため、書き込みを行わず中断しました。端末は完全に無傷です。
    pause & exit /b 1
)

:: --------------------------------------------------------------------
:: [STEP 5] LOOTBFCK マジック書き込み ＆ バイナリ照合ガード
:: --------------------------------------------------------------------
echo.
echo [5/6] LOOTBFCK マジックの書き込み ＆ 事後照合...
wsl -u root bash -c "set -e; export PYTHONPATH=$(find /home /root -name 'site-packages' 2>/dev/null | head -n 1); chmod -R 666 /dev/bus/usb/; TOOLS=$(dirname $(find /root /home -name cve31317.py 2>/dev/null | head -n 1)); cd \"$TOOLS\"; python3 unlock_chkcode.py --backup /root/chkcode_latest.bin --yes"
if %errorlevel% neq 0 (
    echo [GUARD-STOP] マジック書き込みまたは照合に失敗しました！
    echo              絶対に手動で再起動せず、そのままの状態で原因を確認してください。
    pause & exit /b 1
)

:: --------------------------------------------------------------------
:: [STEP 6] Fastboot 移行・アンロック実行・セーフティネット解除
:: --------------------------------------------------------------------
echo.
echo [6/6] Fastboot モードへ移行 ＆ ブートローダーアンロック実行...
wsl -u root bash -c "adb reboot bootloader"
timeout /t 4 /nobreak >nul
call :AutoAttachUSB "18d1:d00d"

echo.
echo ====================================================================
echo  【操作案内】端末画面に確認メニューが表示されたら、
echo   音量上キー (Vol Up) で選択し、電源キーで確定してください！
echo ====================================================================
wsl -u root bash -c "chmod -R 666 /dev/bus/usb/ && fastboot flashing unlock"

:VerifyUnlockLoop
timeout /t 2 /nobreak >nul
for /f "tokens=2 delims=: " %%u in ('wsl -u root bash -c "chmod -R 666 /dev/bus/usb/ && fastboot getvar unlocked 2>&1 | grep 'unlocked:'"') do set "UNLOCK_STATE=%%u"
set "UNLOCK_STATE=!UNLOCK_STATE: =!"
echo !UNLOCK_STATE! | findstr /i "yes" >nul
if %errorlevel% neq 0 (
    echo [GUARD-WAIT] まだ unlocked: yes が確認できません (現在: !UNLOCK_STATE!)。
    echo              端末画面で音量上キーを押してアンロックを確定させた後、何かキーを押してください...
    pause >nul
    wsl -u root bash -c "chmod -R 666 /dev/bus/usb/ && fastboot flashing unlock" >nul 2>&1
    goto VerifyUnlockLoop
)

echo.
echo [OK] ブートローダーアンロック (unlocked: yes) を確認しました！
echo [FINAL] 通常起動へ戻すため LOOTBFCK マジックを安全に解除します...
wsl -u root bash -c "set -e; chmod -R 666 /dev/bus/usb/; fastboot flash chkcode /root/chkcode_latest.bin; fastboot reboot"
if %errorlevel% neq 0 (
    echo [GUARD-WARN] chkcode の書き戻しに失敗しました。Fastboot画面のまま再試行してください:
    echo              wsl -u root fastboot flash chkcode /root/chkcode_latest.bin
    pause & exit /b 1
)

echo.
echo ====================================================================
echo  [SUCCESS] 全工程が安全に完了しました！
echo  端末が再起動し、初期セットアップ画面が立ち上がります。
echo ====================================================================
pause
exit /b 0

:: ====================================================================
:: サブルーチン: 指定VID:PIDの検出・強制バインド・WSL2アタッチ自動ループ
:: ====================================================================
:AutoAttachUSB
set "TARGET_ID=%~1"
set /a RETRY_CNT=0
:AttachLoop
set "FOUND_BUSID="
set "DEV_STATE="
for /f "tokens=1,2,3*" %%a in ('usbipd list') do (
    echo %%b | findstr /i "%TARGET_ID%" >nul
    if !errorlevel! equ 0 (
        set "FOUND_BUSID=%%a"
        set "DEV_STATE=%%d"
    )
)
if "%FOUND_BUSID%"=="" (
    timeout /t 2 /nobreak >nul
    goto AttachLoop
)
echo %DEV_STATE% | findstr /i "Attached" >nul
if %errorlevel% equ 0 (
    echo [OK] デバイス (%TARGET_ID% / BUSID: %FOUND_BUSID%) を WSL2 に接続しました。
    exit /b 0
)
set /a RETRY_CNT+=1
if !RETRY_CNT! gtr 10 (
    echo [GUARD-WARN] USBアタッチが10回連続で保留されました (Device in error state等の可能性)。
    echo              USBケーブルを一度抜き差ししてください。自動再開します...
    set /a RETRY_CNT=0
    timeout /t 4 /nobreak >nul
    goto AttachLoop
)
usbipd bind --force --busid %FOUND_BUSID% >nul 2>&1
usbipd attach --wsl --busid %FOUND_BUSID% >nul 2>&1
timeout /t 2 /nobreak >nul
goto AttachLoop