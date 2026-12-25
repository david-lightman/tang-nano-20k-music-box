#!/usr/bin/env python3
"""
Tang Nano 20K C64 Music Box — SD Card Importer & Playlist Builder

Usage:
  python3 import_sd.py <source_dir> [sd_mount_dir] [options]

The <source_dir> you specify becomes ROOT on the SD card:
  - .sid / .bin files in <source_dir> are placed in ROOT (up to 16 tracks)
  - Subdirectories in <source_dir> become FAT32 folders (up to 7 subfolders, 16 tracks each)
  - Saves PLAYLIST.JSON & PLAYLIST.TXT alongside the converted SID25 .BIN files
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys
from py65.devices.mpu6502 import MPU
from py65.memory import ObservableMemory


def parse_sid(filepath):
    with open(filepath, "rb") as f:
        raw = f.read()

    magic = raw[0:4]
    if magic not in (b"PSID", b"RSID"):
        raise ValueError(f"{filepath}: Not a PSID/RSID file ({magic!r})")

    version, data_offset, load_addr, init_addr, play_addr, songs, start_song, speed = struct.unpack(
        ">HHHHHHHI", raw[4:22]
    )
    name = raw[0x16:0x36].split(b"\x00")[0].decode("ascii", errors="replace").strip()
    author = raw[0x36:0x56].split(b"\x00")[0].decode("ascii", errors="replace").strip()

    payload = raw[data_offset:]
    if load_addr == 0:
        load_addr = struct.unpack("<H", payload[0:2])[0]
        payload = payload[2:]

    return {
        "raw": raw,
        "md5": hashlib.md5(raw).hexdigest().lower(),
        "magic": magic,
        "version": version,
        "load_addr": load_addr,
        "init_addr": init_addr,
        "play_addr": play_addr,
        "songs": songs,
        "start_song": start_song,
        "speed": speed,
        "name": name,
        "author": author,
        "payload": payload,
    }


def sanitize_83_name(name, fallback="ITEM"):
    """Sanitize a string into an uppercase 8-character FAT32-safe base name."""
    cleaned = re.sub(r"[^A-Z0-9_-]", "", name.upper())
    return (cleaned[:8] or fallback)


def parse_mmss(text):
    """Parse 'MM:SS' or integer seconds into seconds."""
    text = text.strip()
    if ":" in text:
        parts = text.split(":", 1)
        return int(parts[0]) * 60 + int(parts[1])
    return int(text)


def fmt_mmss(seconds):
    return f"{seconds // 60}:{seconds % 60:02d}"


def load_songlengths(md5_path):
    """Load HVSC Songlengths.md5 into {md5: [sec1, sec2, ...]} if file exists."""
    db = {}
    if not md5_path or not os.path.isfile(md5_path):
        return db
    with open(md5_path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith(";") or line.startswith("[") or "=" not in line:
                continue
            md5_hex, times_str = line.split("=", 1)
            durations = []
            for tok in times_str.split():
                tok = tok.split(".")[0]  # strip milliseconds if present
                if ":" in tok:
                    m, s = tok.split(":", 1)
                    durations.append(int(m) * 60 + int(s))
            if durations:
                db[md5_hex.strip().lower()] = durations
    return db


def emulate_sid_to_frames(info, subtune, target_frames=None, max_frames=15000):
    """
    Execute 6502 init() + play() at 50 Hz and capture 25-byte SID register frames.
    If target_frames is None, runs frequency+gate loop detection up to max_frames.
    Returns (frames, detected_loop_bool).
    """
    song_idx = subtune - 1
    mem = ObservableMemory(subject=bytearray(65536))
    sid_regs = bytearray(25)

    def on_sid_write(addr, val):
        reg = addr - 0xD400
        if 0 <= reg < 25:
            sid_regs[reg] = val & 0xFF

    mem.subscribe_to_write(range(0xD400, 0xD419), on_sid_write)
    load_addr = info["load_addr"]
    payload = info["payload"]
    mem[load_addr : load_addr + len(payload)] = payload
    mem[0x0001] = 0x37
    mem[0x00FF] = 0x00  # BRK sentinel

    mpu = MPU(memory=mem)

    def call_sub(addr, a_reg=0, max_steps=100000):
        mpu.sp = 0xFD
        mem[0x01FF] = 0x00
        mem[0x01FE] = 0xFE
        mpu.pc = addr
        mpu.a = a_reg
        mpu.x = 0
        mpu.y = 0
        mpu.p = 0x24
        steps = 0
        while steps < max_steps:
            if mpu.pc == 0x00FF or mem[mpu.pc] == 0x00:
                break
            mpu.step()
            steps += 1

    call_sub(info["init_addr"], a_reg=song_idx)

    play_addr = info["play_addr"]
    if play_addr == 0:
        play_addr = mem[0x0314] | (mem[0x0315] << 8)
        if play_addr == 0:
            play_addr = mem[0xFFFE] | (mem[0xFFFF] << 8)

    limit = target_frames if target_frames is not None else max_frames
    frames = []
    # Frequency + Gate/Ctrl bytes for all 3 voices (ignores slow PWM/filter drift)
    sig_history = []
    seen = {}
    win_len = 500           # 10s window to avoid false mid-song verse/chorus matches
    min_loop = 2000         # 40s minimum
    detected_loop = False

    for f_idx in range(limit):
        call_sub(play_addr, a_reg=0, max_steps=50000)
        fr = bytes(sid_regs)
        frames.append(fr)

        if target_frames is None:
            key = bytes([
                fr[0], fr[1], fr[4],
                fr[7], fr[8], fr[11],
                fr[14], fr[15], fr[18],
            ])
            sig_history.append(key)
            if f_idx >= win_len:
                win_sig = b"".join(sig_history[f_idx - win_len : f_idx])
                if f_idx >= min_loop and win_sig in seen:
                    if f_idx - seen[win_sig] >= 1000:
                        frames = frames[: f_idx - win_len]
                        detected_loop = True
                        break
                elif win_sig not in seen:
                    seen[win_sig] = f_idx

    return frames, detected_loop


def write_sid25(out_path, title, artist, frames):
    title_b = title.upper()[:31].encode("ascii", errors="replace").ljust(32, b"\x00")
    artist_b = artist.upper()[:31].encode("ascii", errors="replace").ljust(32, b"\x00")
    comment_b = b"SID25 PLAYLIST".ljust(16, b"\x00")
    header = (
        b"SID25\x00"
        + title_b
        + artist_b
        + comment_b
        + struct.pack("B", 50)
        + struct.pack("<I", len(frames))
    ).ljust(512, b"\x00")

    with open(out_path, "wb") as f:
        f.write(header)
        for fr in frames:
            f.write(fr)
        cur_len = f.tell()
        pad = (512 - (cur_len % 512)) % 512
        if pad:
            f.write(b"\x00" * pad)


def collect_sources(source_dir):
    """
    Scan <source_dir> as ROOT:
      - Root files (.sid / .bin) -> folder "ROOT"
      - Subdirectories (up to 7) -> matching folders
    """
    folders = []
    root_files = sorted(
        f for f in os.listdir(source_dir)
        if not f.startswith(".") and os.path.isfile(os.path.join(source_dir, f))
        and f.lower().endswith((".sid", ".bin"))
    )
    if root_files:
        folders.append(("ROOT", source_dir, root_files[:16]))

    subdirs = sorted(
        d for d in os.listdir(source_dir)
        if not d.startswith(".") and os.path.isdir(os.path.join(source_dir, d))
    )
    for d in subdirs[:7]:
        d_path = os.path.join(source_dir, d)
        d_files = sorted(
            f for f in os.listdir(d_path)
            if not f.startswith(".") and os.path.isfile(os.path.join(d_path, f))
            and f.lower().endswith((".sid", ".bin"))
        )
        if d_files:
            folders.append((sanitize_83_name(d, "FOLDER"), d_path, d_files[:16]))

    return folders


def main():
    parser = argparse.ArgumentParser(
        description="Import a directory of .sid/.bin files into a Tang Nano 20K C64 Music Box SD card."
    )
    parser.add_argument("source_dir", help="Source directory (becomes ROOT on the SD card)")
    parser.add_argument(
        "dest_dir",
        nargs="?",
        default="/Volumes/MUSICBOX",
        help="Destination SD card mount or output folder (default: /Volumes/MUSICBOX)",
    )
    parser.add_argument("--interview", "-i", action="store_true", help="Prompt to confirm/override subtune, title, and duration")
    parser.add_argument("--default-time", default="3:00", help="Fallback duration MM:SS if no loop is detected (default: 3:00)")
    parser.add_argument("--max-minutes", type=int, default=6, help="Max loop-search duration in minutes (default: 6)")
    parser.add_argument("--fade-out", type=int, default=3, help="Fade-out tail in seconds at end of track (0 to disable, default: 3)")
    parser.add_argument(
        "--songlengths",
        default=os.path.join(os.path.dirname(os.path.abspath(__file__)), ".cache", "Songlengths.md5"),
        help="Path to HVSC Songlengths.md5 (auto-detected in .cache/Songlengths.md5 if present)",
    )
    parser.add_argument("--clean", action="store_true", help="Remove existing .BIN files from destination before writing")
    args = parser.parse_args()

    source_dir = os.path.abspath(args.source_dir)
    dest_dir = os.path.abspath(args.dest_dir)

    if not os.path.isdir(source_dir):
        sys.exit(f"Error: source directory not found: {source_dir}")

    default_secs = parse_mmss(args.default_time)
    max_frames = args.max_minutes * 60 * 50

    # Load existing PLAYLIST.JSON if present (to preserve user overrides)
    existing_pl = {}
    pl_json_path = os.path.join(dest_dir, "PLAYLIST.JSON")
    if os.path.isfile(pl_json_path):
        try:
            with open(pl_json_path, "r", encoding="utf-8") as f:
                for entry in json.load(f).get("tracks", []):
                    existing_pl[(entry.get("folder", "ROOT"), entry.get("source_file", ""))] = entry
        except Exception:
            pass

    songlengths = load_songlengths(args.songlengths)
    folders = collect_sources(source_dir)
    if not folders:
        sys.exit(f"No .sid or .bin files found in {source_dir}")

    os.makedirs(dest_dir, exist_ok=True)
    if args.clean:
        for item in os.listdir(dest_dir):
            if item.upper().endswith(".BIN") or item.startswith("._"):
                p = os.path.join(dest_dir, item)
                if os.path.isfile(p):
                    os.remove(p)

    playlist_tracks = []
    print(f"==> Importing from {source_dir} -> {dest_dir}")

    for folder_name, folder_src, files in folders:
        out_folder_dir = dest_dir if folder_name == "ROOT" else os.path.join(dest_dir, folder_name)
        os.makedirs(out_folder_dir, exist_ok=True)
        print(f"\n[Folder: {folder_name}] ({len(files)} tracks)")

        for idx, fname in enumerate(files, 1):
            src_path = os.path.join(folder_src, fname)
            bin_name = f"TRK{idx:02d}.BIN"
            out_path = os.path.join(out_folder_dir, bin_name)

            if fname.lower().endswith(".bin"):
                shutil.copy2(src_path, out_path)
                print(f"  [{idx:02d}] Copied pre-built {fname} -> {bin_name}")
                playlist_tracks.append({
                    "folder": folder_name,
                    "source_file": fname,
                    "bin_file": bin_name,
                    "type": "bin",
                })
                continue

            info = parse_sid(src_path)
            prev = existing_pl.get((folder_name, fname), {})

            subtune = prev.get("subtune", info["start_song"])
            title = prev.get("title", info["name"] or os.path.splitext(fname)[0])
            artist = prev.get("artist", info["author"] or "UNKNOWN")
            preset_secs = prev.get("duration_sec")

            if preset_secs is None and info["md5"] in songlengths:
                sl = songlengths[info["md5"]]
                if 1 <= subtune <= len(sl):
                    preset_secs = sl[subtune - 1]

            if args.interview:
                if info["songs"] > 1:
                    ans = input(f"  {fname} has {info['songs']} subtunes. Subtune [{subtune}]: ").strip()
                    if ans:
                        subtune = max(1, min(info["songs"], int(ans)))
                ans = input(f"  Title [{title}]: ").strip()
                if ans:
                    title = ans
                ans = input(f"  Artist [{artist}]: ").strip()
                if ans:
                    artist = ans

            fade_frames = max(0, args.fade_out) * 50

            if preset_secs is not None:
                frames, _ = emulate_sid_to_frames(info, subtune, target_frames=preset_secs * 50 + fade_frames)
                dur_sec = preset_secs
                len_src = "playlist/db"
            else:
                frames, looped = emulate_sid_to_frames(info, subtune, target_frames=None, max_frames=max_frames)
                if looped:
                    dur_sec = len(frames) // 50
                    len_src = "loop-detected"
                else:
                    dur_sec = default_secs
                    frames = frames[: dur_sec * 50]
                    len_src = "default"
                if fade_frames > 0:
                    frames, _ = emulate_sid_to_frames(info, subtune, target_frames=dur_sec * 50 + fade_frames)

            if args.interview:
                ans = input(f"  Duration ({len_src}) [{fmt_mmss(dur_sec)}] (MM:SS or Enter to keep): ").strip()
                if ans:
                    dur_sec = parse_mmss(ans)
                    frames, _ = emulate_sid_to_frames(info, subtune, target_frames=dur_sec * 50 + fade_frames)
                    len_src = "custom"

            # Apply optional smooth fade-out tail on SID register 0x18 (bits 3..0)
            if fade_frames > 0 and len(frames) > fade_frames:
                tail_start = len(frames) - fade_frames
                for k in range(fade_frames):
                    fr = bytearray(frames[tail_start + k])
                    orig_vol = fr[24] & 0x0F
                    scaled_vol = (orig_vol * (fade_frames - 1 - k)) // fade_frames
                    fr[24] = (fr[24] & 0xF0) | scaled_vol
                    frames[tail_start + k] = bytes(fr)

            write_sid25(out_path, title, artist, frames)
            print(f"  [{idx:02d}] {title} - {artist} ({fmt_mmss(dur_sec)}, {len_src}) -> {bin_name}")

            playlist_tracks.append({
                "folder": folder_name,
                "source_file": fname,
                "bin_file": bin_name,
                "title": title,
                "artist": artist,
                "subtune": subtune,
                "duration_sec": dur_sec,
                "frames": len(frames),
            })

    # Write PLAYLIST.JSON & PLAYLIST.TXT
    with open(pl_json_path, "w", encoding="utf-8") as f:
        json.dump({"tracks": playlist_tracks}, f, indent=2)

    pl_txt_path = os.path.join(dest_dir, "PLAYLIST.TXT")
    with open(pl_txt_path, "w", encoding="utf-8") as f:
        f.write("COMMODORE 64 MUSIC BOX PLAYLIST\n\n")
        for t in playlist_tracks:
            if t.get("type") == "bin":
                f.write(f"[{t['folder']}] {t['bin_file']} (from {t['source_file']})\n")
            else:
                f.write(
                    f"[{t['folder']}] {t['bin_file']}: {t['title']} - {t['artist']} "
                    f"({fmt_mmss(t['duration_sec'])})\n"
                )

    # Strip macOS AppleDouble files if dot_clean exists
    if shutil.which("dot_clean"):
        subprocess.run(["dot_clean", "-m", dest_dir], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    print(f"\n==> Done! Wrote {len(playlist_tracks)} tracks and PLAYLIST.JSON/TXT to {dest_dir}")


if __name__ == "__main__":
    main()
