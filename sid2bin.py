#!/usr/bin/env python3
"""
Convert real Commodore 64 .sid (PSID) files into 25-byte/frame SID25 .BIN files
for the Tang Nano 20K C64 Music Box SD Card.

Uses py65 6502 CPU emulator to execute the .sid init() and play() routines
at 50 Hz and capture all writes to $D400-$D418.
"""

import os
import sys
import struct
from py65.devices.mpu6502 import MPU
from py65.memory import ObservableMemory


def parse_sid(filepath):
    with open(filepath, "rb") as f:
        data = f.read()

    magic = data[0:4]
    if magic not in (b"PSID", b"RSID"):
        raise ValueError(f"{filepath}: Not a PSID/RSID file ({magic})")

    version, data_offset, load_addr, init_addr, play_addr, songs, start_song, speed = struct.unpack(
        ">HHHHHHHI", data[4:22]
    )
    name = data[0x16:0x36].split(b"\x00")[0].decode("ascii", errors="replace").strip()
    author = data[0x36:0x56].split(b"\x00")[0].decode("ascii", errors="replace").strip()

    payload = data[data_offset:]
    if load_addr == 0:
        load_addr = struct.unpack("<H", payload[0:2])[0]
        payload = payload[2:]

    return {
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


def dump_sid_frames(sid_path, out_bin_path, max_frames=15000, subtune=None):
    info = parse_sid(sid_path)
    song_idx = (subtune if subtune is not None else info["start_song"]) - 1

    mem = ObservableMemory(subject=bytearray(65536))
    sid_regs = bytearray(25)

    def on_sid_write(addr, val):
        reg = addr - 0xD400
        if 0 <= reg < 25:
            sid_regs[reg] = val & 0xFF

    mem.subscribe_to_write(range(0xD400, 0xD419), on_sid_write)

    # Load C64 PRG payload into memory
    load_addr = info["load_addr"]
    payload = info["payload"]
    mem[load_addr : load_addr + len(payload)] = payload

    # Set up minimal C64 memory/ROM stubs (RTS at $EA31 / $FF48 / IRQ return)
    mem[0x0001] = 0x37  # C64 default bank config
    # Sentinel trampoline at $0100: JSR target; BRK (0x00)
    # Instead, we push $00FE as return address so RTS jumps to $00FF where $00 (BRK) sits.
    mem[0x00FF] = 0x00  # BRK

    mpu = MPU(memory=mem)

    def call_subroutine(addr, a_reg=0, max_steps=100000):
        mpu.sp = 0xFD
        # Push return address ($00FF - 1 = $00FE) onto stack (high byte first)
        mem[0x01FF] = 0x00
        mem[0x01FE] = 0xFE
        mpu.pc = addr
        mpu.a = a_reg
        mpu.x = 0
        mpu.y = 0
        mpu.p = 0x24  # Interrupt disable
        steps = 0
        while steps < max_steps:
            if mpu.pc == 0x00FF:
                break
            opcode = mem[mpu.pc]
            if opcode == 0x00:  # BRK
                break
            mpu.step()
            steps += 1
        return steps

    # 1. Run init()
    init_steps = call_subroutine(info["init_addr"], a_reg=song_idx)

    # 2. Run play() for num_frames (50 Hz PAL)
    play_addr = info["play_addr"]
    if play_addr == 0:
        # Some RSID/PSIDs install an IRQ vector at $0314/$0315 or $FFFE/$FFFF
        play_addr = mem[0x0314] | (mem[0x0315] << 8)
        if play_addr == 0:
            play_addr = mem[0xFFFE] | (mem[0xFFFF] << 8)

    frames = []
    window_seen = {}
    min_loop_frames = 1500  # 30s minimum before checking for loop
    win_len = 25            # 0.5s frame window signature

    for f_idx in range(max_frames):
        call_subroutine(play_addr, a_reg=0, max_steps=50000)
        fr = bytes(sid_regs)
        frames.append(fr)
        if f_idx >= win_len:
            sig = b"".join(frames[f_idx - win_len : f_idx])
            if f_idx >= min_loop_frames and sig in window_seen:
                first_idx = window_seen[sig]
                if f_idx - first_idx >= 1000:  # Genuine song loop (>= 20s)
                    frames = frames[: f_idx - win_len]
                    break
            elif sig not in window_seen:
                window_seen[sig] = f_idx

    # Write SID25 .BIN file (512-byte header + 25-byte/frame stream, sector-padded)
    title_b = info["name"].upper()[:31].encode("ascii", errors="replace").ljust(32, b"\x00")
    artist_b = info["author"].upper()[:31].encode("ascii", errors="replace").ljust(32, b"\x00")
    comment_b = b"HVSC SID25".ljust(16, b"\x00")
    header = (
        b"SID25\x00"
        + title_b
        + artist_b
        + comment_b
        + struct.pack("B", 50)
        + struct.pack("<I", len(frames))
    ).ljust(512, b"\x00")

    with open(out_bin_path, "wb") as f:
        f.write(header)
        for fr in frames:
            f.write(fr)
        cur_len = f.tell()
        pad = (512 - (cur_len % 512)) % 512
        if pad:
            f.write(b"\x00" * pad)
        total_kb = f.tell() // 1024

    # Compute simple activity check (unique frames)
    unique_frames = len(set(frames))
    dur_sec = len(frames) // 50
    print(
        f"  [+] {info['name']} ({info['author']}) -> {out_bin_path}: "
        f"{len(frames)} frames ({dur_sec // 60}:{dur_sec % 60:02d}, {unique_frames} unique), {total_kb} KB"
    )
    return info, len(frames), total_kb


if __name__ == "__main__":
    sids_dir = os.path.join(os.path.dirname(__file__), "sids")
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "sd_image")
    os.makedirs(out_dir, exist_ok=True)

    tracks = [
        ("TRACK01.BIN", "Commando.sid", 1),
        ("TRACK02.BIN", "Comic_Bakery.sid", 1),
        ("TRACK03.BIN", "Cybernoid_II.sid", 1),
        ("TRACK04.BIN", "Great_Giana_Sisters.sid", 1),
        ("TRACK05.BIN", "Last_Ninja.sid", 1),
    ]

    for out_name, sid_file, subtune in tracks:
        sid_path = os.path.join(sids_dir, sid_file)
        out_path = os.path.join(out_dir, out_name)
        dump_sid_frames(sid_path, out_path, max_frames=15000, subtune=subtune)
