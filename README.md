# Commodore 64 Retro Music Box (Sipeed Tang Nano 20K)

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
* **Press `S1 + S2` together:** Toggle **Mute** (audio & meters drop to 0 while playback continues).

---

## Preparing Your MicroSD Card

### 1. Format the Card as FAT32
On macOS (replace `diskX` with your SD card identifier from `diskutil list`):
```bash
diskutil eraseDisk FAT32 MUSICBOX MBRFormat /dev/diskX
```

### 2. Convert `.sid` Files to `SID25` `.BIN` Format
Use [`sid2bin.py`](sid2bin.py) (requires `py65`: `pip3 install py65`) to execute any standard Commodore 64 `.sid` file via 6502 emulation and export a 25-byte/frame `SID25` `.BIN` file:

```python
from sid2bin import dump_sid_frames
dump_sid_frames("path/to/Tune.sid", "/Volumes/MUSICBOX/TUNE01.BIN", num_frames=4500)
```
Or run `python3 sid2bin.py /Volumes/MUSICBOX` to convert the bundled HVSC tracks into `sd_image/` or directly onto the card.

### 3. Organize Tracks & Optional Folders
* **Flat (No Folders):** Place `.BIN` files directly in the root of `MUSICBOX` (up to 16 tracks). `TRACK SELECT` will browse all `.BIN` files in `ROOT`.
* **With Folders (Optional):** Create up to **7 subfolders** in the root of `MUSICBOX` (e.g., `HUBBARD/`, `GALWAY/`, `TEL/`, `DEMOS/`—up to 8 characters in 8.3 FAT32 naming) and place up to **16 `.BIN` files** inside each folder.
  * Note: The hardware automatically ignores macOS `._*` AppleDouble files and hidden dot-folders, and reads each track's **Title** and **Artist** directly from its `SID25` header.

### 4. Clean macOS Hidden Files & Eject
Before ejecting on macOS, you can optionally strip AppleDouble `._*` files and eject cleanly:
```bash
dot_clean -m /Volumes/MUSICBOX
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
