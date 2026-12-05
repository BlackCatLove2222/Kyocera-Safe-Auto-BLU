# Kyocera Safe Auto BLU Tool

Windows + WSL2 (Ubuntu) 環境から、`usbipd-win` と `unmuda` を連携させて京セラ製 Android 端末（TORQUE 5G / KYG01 等、空 `sysprop` 搭載モデル対応）のブートローダーアンロック（BLU）を半自動化するバッチスクリプトです。

## 主な特徴

- **USB モード遷移の自動追従 (`usbipd` ポーリング)**
  - 通常起動 (`0482:0a9b`) → DIAG 構成 (`0482:0a9d`) → Fastboot (`18d1:d00d`) へと PID が変化するたびに、Windows 側で BUSID を自動検出して WSL2 へ強制バインド・アタッチします。
- **空 `sysprop` 端末（市販モデル）対応**
  - `CVE-2024-31317` を利用して `ctl.start fs_sys_call_diag` を直接起動するため、サービス用プロパティが空の市販個体でも動作します。
- **多層フェイルセーフ（文鎮化防止ガード）**
  1. **ベンダーID検証**: 京セラ機（VID `0482`）以外の誤操作をブロック。
  2. **バックアップ完全性検証**: `chkcode` パーティションを `524,288 bytes`（512 KiB）単位でダンプし、サイズ不一致時は書き込みを中止。
  3. **マジック書き込み照合**: `LOOTBFCK` 書き込み後に先頭バイトを再読込して検証し、失敗時は再起動をブロック。
  4. **ロック解除確認ガード**: `fastboot getvar unlocked` で `yes` が返るまで `LOOTBFCK` マジックの解除（書き戻し）をロック。
  5. **危険コマンド排除**: この機種でブートループの原因となる `fastboot -w` や `userdata` / `metadata` の消去処理は一切含みません。

---

## 動作環境・事前準備

1. **Windows 10 / 11**
   - [WSL2 (Ubuntu)](https://learn.microsoft.com/ja-jp/windows/wsl/install) が有効化されていること
   - [usbipd-win](https://github.com/dorssel/usbipd-win/releases) がインストールされていること
2. **WSL2 (Ubuntu)**
   - 初回実行時に必要なパッケージ（`adb`, `fastboot`, `python3`, `pyusb` 等）および [`unmuda`](https://github.com/E2r7hN07Fl47/unmuda) が自動セットアップされます。
3. **端末側の設定**
   - 「開発者向けオプション」＞「USBデバッグ」を有効化
   - 画面ロックを解除した状態で PC と USB 接続

---

## 使い方

1. `Kyocera_Safe_Auto_BLU.bat` をダウンロード（文字コードは **UTF-8 / BOMなし** を維持してください）。
2. ファイルを右クリックし、**「管理者として実行」** を選択します。
3. 画面の指示に従って進めます（基本的にすべて自動で進行します）。
   - 初回のみ、スマホ画面に「USBデバッグを許可しますか？」と表示されたら **許可** をタップしてください。
   - **重要**: 途中で表示される「ファイル転送を有効にする」のポップアップは操作せず放置してください（USB 再列挙による切断を防ぐため）。
4. 端末が Fastboot モードへ移行し確認画面が表示されたら、**音量上キー（Vol Up）** でアンロックを選択し、**電源キー** で確定します。
5. アンロック確認後、スクリプトが自動的に `chkcode` バックアップを書き戻して `LOOTBFCK` マジックを解除し、通常起動へ戻します。

---

## バックアップの保存先

取得された `chkcode` パーティションのバックアップは WSL2 内にタイムスタンプ付きで保存されます。
- パス: `/root/chkcode_backup_YYYYMMDD_HHMMSS.bin`
- Windows エクスプローラーのアドレスバーに `\\wsl.localhost\Ubuntu\root` と入力すると直接取り出せます。

---

## 注意事項・免責事項

- ブートローダーアンロックを実行すると**端末内のユーザーデータはすべて初期化（消去）**されます。事前に必要なデータのバックアップを行ってください。
- 本ツールの実行によって生じた端末の故障・文鎮化・保証失効等について、作成者は一切の責任を負いません。自己責任にてご使用ください。
- アンロック完了後、手動で `fastboot -w` や `fastboot erase userdata` / `metadata` を実行するとリカバリ不可能なブートループに陥るため絶対に実行しないでください。
- 自身が正当に所有する端末のセキュリティ研究・検証・開発目的での利用をお願いします

## クレジット

- Underlying exploit & DIAG tooling: [E2r7hN07Fl47/unmuda](https://github.com/E2r7hN07Fl47/unmuda)
