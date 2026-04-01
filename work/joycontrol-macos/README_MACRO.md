# README_MACRO

FRLG02（あまいかおり色違い厳選）のArduinoコードを、`joycontrol-macos`のJSONマクロ形式へ移植したドキュメントです。

## 追加したマクロ

- `samples/frlg02_startup_sync.json`
  - Arduinoの`setup()`相当（`B`を4回押して1秒待機）。
- `samples/frlg02_sweet_scent_shinyhunt.json`
  - Arduino `frlg02_source_code`のメインループ相当。
  - 初期値は`party_count=6`, `sweet_scent_slot=1`, `hasAbility=0`。
- `samples/mash_a.json`
  - 動作確認用の最小サンプル。
- `samples/frlg02_sweet_scent_shinyhunt_macos_v2.json`
  - 参考サイトの基本ロジックを土台に、macOS/Pi bridge向けに単発実行前提で作り直した版。
- `samples/frlg02_sweet_scent_shinyhunt_macos_v2_prerequisites.txt`
  - 前提条件・危険条件・macOS版の運用ルールをまとめたテキスト。

## 可変パラメータつき生成

`scripts/gen_frlg02_macro.sh`で、元コードの主要パラメータを反映したJSONを生成できます。

```bash
./scripts/gen_frlg02_macro.sh \
  --slot 1 \
  --party 6 \
  --has-ability 0 \
  --ability-time 0 \
  --output samples/frlg02_sweet_scent_shinyhunt.generated.json
```

- `--slot`: あまいかおり使用ポケモンの手持ち位置（1..6）
- `--party`: 手持ち数（1..6）
- `--has-ability`: `0` or `1`
- `--ability-time`: 特性演出を待つ時間（ms）

`UP`入力の回数は元コードと同じく `party + 2 - slot` で自動計算されます。

## 実行方法（アプリUI）

1. アプリ起動
2. `Allow Pairing`をON
3. Switchで`Controllers -> Change Grip/Order`
4. `JSONマクロ`欄で `FRLG読込` を押す
5. `Macで実行`（単発）または `ループ開始`（連続）

## 実行方法（Pi Bridge）

1. macOSアプリの `Pi Remote` に Raspberry Pi の `host / user / password / Switch BT Addr` を入力
2. 初回は `PiとSwitchを接続` を押す
3. Switch で `Controllers -> Change Grip/Order` を開く
4. 2回目以降は `既存ペアで接続` を押す
5. `状態確認` を押して `Pi bridge 稼働中` または `Pi ペアリング待機中` を確認
6. `Pi Bridge` の `疎通確認` を押す
7. `FRLG 色違い厳選 実行` で `startup_sync -> shinyhunt_macos_v2` を1回実行
8. `samples/frlg02_sweet_scent_shinyhunt_macos_v2_prerequisites.txt` を必ず確認
9. `FRLGループ` は macOS v2 プロファイルでは停止中
10. `周回数` または `分` の自動停止は通常ループ用
11. 停止するときは `Pi停止`
12. 実行履歴は `logs/pi_bridge_history/` に保存

推奨運用:

1. 先に `samples/frlg02_startup_sync.json` を1回実行
2. 次に `samples/frlg02_sweet_scent_shinyhunt_macos_v2.json` を実行
