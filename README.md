# Commodore 64 Retro Music Box (Sipeed Tang Nano 20K)

![Commodore 64 Music Box HDMI Output](screenshot.jpg)

A standalone, pure-silicon Commodore 64 (MOS 6581 SID) chiptune player for the **Sipeed Tang Nano 20K** (Gowin GW2AR-18 FPGA), outputting 720×480p @ 60 Hz HDMI video and 48.000 kHz 16-bit stereo L-PCM digital audio.

* **100% Baremetal RTL:** No OS, no soft-core CPU—hardware FAT32 SD streamer, MOS 6581 synthesizer, and HDMI OSD in Verilog/SystemVerilog.
* **Dynamic SD Card Library:** Reads folders, `.BIN` tracks, and real song titles/artists directly from the SD card's `SID25` headers (with a built-in demo fallback if no SD card is inserted, or `NO TRACKS FOUND` if a folder is empty).

---

## Controls (`S1` & `S2` Buttons)

* **Hold `S1` or `S2` (>0.8 s):** Cycle active mode:
  1. **Volume (`0..15`):** `S1` = Vol −, `S2` = Vol +
  2. **Folder Select:** `S1` = Prev Folder, `S2` = Next Folder
  3. **Track Select:** `S1` = Prev Track, `S2` = Next Track
  4. **Playback:** `S1` = Restart Track, `S2` = Pause / Play
* **Press `S1 + S2` together:** Toggle **Pause** (pauses playback & drops audio/meters to 0).

---

## Preparing Your MicroSD Card

### 1. Format the Card as FAT32
On macOS (replace `diskX` with your SD card identifier from `diskutil list`):
```bash
diskutil eraseDisk FAT32 MUSICBOX MBRFormat /dev/diskX
```

### 2. Organize Your `./sid_library` Folder
Place your `.sid` (or pre-converted `.bin`) files in `./sid_library`:
* **Root tracks:** `./sid_library/Commando.sid`, `./sid_library/Cybernoid_II.sid` (up to 16 tracks in `ROOT`).
* **Optional subfolders:** `./sid_library/Hubbard/Monty_on_the_Run.sid`, `./sid_library/Tel/Myth.sid` (up to 7 subfolders, up to 16 tracks each).

You can browse and download thousands of classic C64 `.sid` files from:
* **DeepSID** (interactive web player + `.sid` download): `https://deepsid.chordian.net/`
* **HVSC (High Voltage SID Collection):** `https://www.hvsc.c64.org/`

### 3. Import to the SD Card with `import_sd.py`
`import_sd.py` treats your chosen source directory as `ROOT`, converts `.sid` files to `SID25` `.BIN` format (using `py65`: `pip3 install py65`), auto-detects song loops (or uses `Songlengths.md5` / `--default-time`), and writes `PLAYLIST.JSON` & `PLAYLIST.TXT` alongside the folders:

```bash
# Automatic import (loop detection + sane defaults):
python3 import_sd.py ./sid_library /Volumes/MUSICBOX --clean

# Interactive interview mode (confirm or override subtune, title, artist, or MM:SS duration):
python3 import_sd.py ./sid_library /Volumes/MUSICBOX --interview

# Optional: disable or customize the 3-second end-of-track fade-out (default: 3s):
python3 import_sd.py ./sid_library /Volumes/MUSICBOX --fade-out 0

# Optional: use an HVSC Songlengths.md5 file for exact official durations:
python3 import_sd.py ./sid_library /Volumes/MUSICBOX --songlengths Songlengths.md5
```

### 4. Eject Cleanly
`import_sd.py` automatically runs `dot_clean -m` on macOS to strip AppleDouble `._*` files. Eject before moving the card to the Tang Nano 20K:
```bash
sync && diskutil eject /Volumes/MUSICBOX
```

---

## Build & Flash

```bash
# Build bitstream (uses Podman oss-cad-suite container if local Yosys is absent)
make build

# Flash volatile SRAM (temporary)
make flash

# Burn persistent onboard SPI Flash
make flash-flash
```
