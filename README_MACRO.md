# README_MACRO

FRLG02（あまいかおり色違い厳選）のMac版マクロを作成済みです。

## ルート成果物

- `samples/frlg02_startup_sync.json`
- `samples/frlg02_sweet_scent_shinyhunt.json`
- `samples/mash_a.json`

## 実装側（joycontrol-macos）

- `work/joycontrol-macos/samples/frlg02_startup_sync.json`
- `work/joycontrol-macos/samples/frlg02_sweet_scent_shinyhunt.json`
- `work/joycontrol-macos/samples/frlg02_sweet_scent_shinyhunt.generated.json`
- `work/joycontrol-macos/samples/mash_a.json`
- `work/joycontrol-macos/scripts/gen_frlg02_macro.sh`
- `work/joycontrol-macos/README_MACRO.md`

## 生成コマンド例

```bash
cd work/joycontrol-macos
./scripts/gen_frlg02_macro.sh \
  --slot 1 \
  --party 6 \
  --has-ability 0 \
  --ability-time 0 \
  --output samples/frlg02_sweet_scent_shinyhunt.generated.json
```

出力ログ: `logs/run.log`

