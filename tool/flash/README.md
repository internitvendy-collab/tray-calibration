# Flash helper — load saved calibration onto the Nasta Nano

The Nano dispenser keeps its tray table **compiled into the firmware**, so the
app cannot send saved coordinates over Bluetooth/USB. This helper loads them by
flashing a *generated copy* of the original sketch. The original hardware code
is never modified.

## One-time setup (PC)

1. Install [Arduino CLI](https://arduino.github.io/arduino-cli/).
2. Install the AVR core:
   ```
   arduino-cli core update-index
   arduino-cli core install arduino:avr
   ```

## Flash a machine

1. In the app: **Machine data → Export flash bundle**, then copy the exported
   `calibration.json` to the PC.
2. Connect the machine's Nano over USB and find its COM port.
3. Run:
   ```
   flash_nano.bat COM7 calibration.json "path\to\Nasta Vendy Hardware Code\Nano Dispencer\nano_dispenser_driver_v5\nano_dispenser_driver_v5.ino"
   ```

The script:
- copies the sketch into a temp folder,
- replaces `NUM_TRAYS`, `trayPositions[][]`, `DOOR_X_MM` and `DOOR_Y_MM` with
  the measured values from the export (unset trays become `{ -1, -1 }`),
- compiles and uploads the generated copy.

## Notes

- Unset tray positions are flashed as `{ -1, -1 }`, exactly how the original
  sketch marks unrecorded trays — the machine refuses those tray numbers.
- Nano clones usually use the old bootloader (`arduino:avr:nano`); if upload
  fails with a sync error, retry with `-Fqbn arduino:avr:nano:cpu=atmega328old`.
- Keep serial monitors closed while uploading.

## In-app Compiler Bridge (optional for custom C++ edits)

If you edit C++ code directly inside the app's **Code editor** tab (beyond the
calibrated `trayPositions` / `DOOR_X_MM` / `DOOR_Y_MM` coordinates), run:

```
start_compile_bridge.bat
```

The app talks to `compile_bridge.py` on port `8765` to compile your edited
`.ino` with `arduino-cli` and then flashes the resulting `.hex` directly from
your phone over USB OTG (or through a PC COM port).
