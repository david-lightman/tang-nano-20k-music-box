#!/usr/bin/env python3
"""
C64 SID Music Box SD Card Loader
Generates authentic 25-byte/frame C64 SID chiptune tracks and writes them
along with an INDEX.BIN master playlist directly to the SD card.
"""

import os
import sys
import struct

# SID Register Offsets
# Voice 1: 0x00-0x06 (FREQ_LO, FREQ_HI, PW_LO, PW_HI, CR, ATK_DCY, STN_RLS)
# Voice 2: 0x07-0x0D
# Voice 3: 0x0E-0x14
# Filter:  0x15-0x18 (FC_LO, FC_HI, RES_FILT, MODE_VOL)

# Frequency calculation for 1.000 MHz SID:
# F_sid = (F_hz * 16777216) / 1000000 = F_hz * 16.777216
def note_freq(note_num):
    """MIDI note number to 16-bit SID frequency register."""
    if note_num <= 0:
        return 0
    f_hz = 440.0 * (2.0 ** ((note_num - 69) / 12.0))
    f_sid = int(f_hz * 16.777216)
    return min(max(f_sid, 0), 65535)

# Standard C64 SID Notes (0-95)
NOTE_REST = 0
C_2, CS2, D_2, DS2, E_2, F_2, FS2, G_2, GS2, A_2, AS2, B_2 = range(36, 48)
C_3, CS3, D_3, DS3, E_3, F_3, FS3, G_3, GS3, A_3, AS3, B_3 = range(48, 60)
C_4, CS4, D_4, DS4, E_4, F_4, FS4, G_4, GS4, A_4, AS4, B_4 = range(60, 72)
C_5, CS5, D_5, DS5, E_5, F_5, FS5, G_5, GS5, A_5, AS5, B_5 = range(72, 84)
C_6, CS6, D_6, DS6, E_6, F_6, FS6, G_6, GS6, A_6, AS6, B_6 = range(84, 96)

# Control Register waveforms
WAVE_GATE     = 0x01
WAVE_SYNC     = 0x02
WAVE_RING     = 0x04
WAVE_TEST     = 0x08
WAVE_TRIANGLE = 0x10
WAVE_SAW      = 0x20
WAVE_PULSE    = 0x40
WAVE_NOISE    = 0x80

class TrackBuilder:
    def __init__(self, title, artist, bpm=125, frame_rate=50):
        self.title = title[:31]
        self.artist = artist[:31]
        self.bpm = bpm
        self.frame_rate = frame_rate
        # 50 Hz frames per step (16th note at BPM)
        # steps_per_sec = (bpm * 4) / 60
        # frames_per_step = frame_rate / steps_per_sec
        self.frames_per_step = (frame_rate * 60) / (bpm * 4)
        self.frames = []

    def export_file(self, filepath):
        """Export as standard 512-byte header + 25-byte/frame stream."""
        with open(filepath, 'wb') as f:
            # 512-byte Sector 0 Header
            magic = b"SID25\x00"
            title_b = self.title.encode('ascii').ljust(32, b'\x00')
            artist_b = self.artist.encode('ascii').ljust(32, b'\x00')
            comment_b = b"COMMODORE 64".ljust(16, b'\x00')
            fps_b = struct.pack('B', self.frame_rate)
            total_frames_b = struct.pack('<I', len(self.frames))
            
            header = magic + title_b + artist_b + comment_b + fps_b + total_frames_b
            header = header.ljust(512, b'\x00')
            f.write(header)

            # Raw 25-byte frame blocks
            for frame in self.frames:
                f.write(bytes(frame))

            # Pad file to 512-byte sector boundary
            cur_len = f.tell()
            pad = (512 - (cur_len % 512)) % 512
            if pad:
                f.write(b'\x00' * pad)
            final_kb = f.tell() // 1024

        print(f"  [+] Wrote: {filepath} ({len(self.frames)} frames, {final_kb} KB)")

def generate_track_commando():
    """Track 1: Rob Hubbard - Commando (Anthem Style)"""
    tb = TrackBuilder("COMMANDO THEME", "ROB HUBBARD (1985)", bpm=132)
    # E-Minor Chord Progression: Em - D - C - B
    chords = [
        ([E_4, G_4, B_4, E_5], E_2), # Em
        ([E_4, G_4, B_4, E_5], E_2),
        ([D_4, FS4, A_4, D_5], D_2), # D
        ([D_4, FS4, A_4, D_5], D_2),
        ([C_4, E_4, G_4, C_5], C_2), # C
        ([C_4, E_4, G_4, C_5], C_2),
        ([B_3, DS4, FS4, B_4], B_2), # B7
        ([B_3, DS4, FS4, B_4], B_2),
    ]

    total_measures = 16
    frame_count = int(total_measures * 16 * tb.frames_per_step)

    for f in range(frame_count):
        step = int(f / tb.frames_per_step)
        sub_step = int((f % tb.frames_per_step) / (tb.frames_per_step / 4))
        chord_idx = (step // 4) % len(chords)
        arp_notes, bass_note = chords[chord_idx]

        # Voice 1: Arp Lead (sweeping pulse width)
        v1_note = arp_notes[(f // 2) % len(arp_notes)]
        v1_freq = note_freq(v1_note)
        pw = int(2048 + 1500 * (0.5 + 0.5 * (f % 100) / 100)) # sweeping PW
        v1_gate = WAVE_PULSE | WAVE_GATE

        # Voice 2: Driving 16th Sawtooth Bass
        v2_gate = WAVE_SAW | (WAVE_GATE if (f % int(tb.frames_per_step)) < 3 else 0)
        v2_freq = note_freq(bass_note)

        # Voice 3: Drums (Kick on 0,8, Snare on 4,12, Hi-Hat on 2,6,10,14)
        step_16 = step % 16
        frame_in_step = f % int(tb.frames_per_step)
        v3_gate = 0
        v3_freq = 0
        v3_ad = 0x09
        v3_sr = 0x00

        if step_16 in [0, 8, 10]: # Kick Drum (falling triangle)
            v3_freq = max(note_freq(C_3) - frame_in_step * 300, 200)
            v3_gate = WAVE_TRIANGLE | (WAVE_GATE if frame_in_step < 4 else 0)
            v3_ad = 0x03
            v3_sr = 0x00
        elif step_16 in [4, 12]: # Snare Drum (white noise punch)
            v3_freq = note_freq(GS4)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 5 else 0)
            v3_ad = 0x08
            v3_sr = 0x00
        else: # Closed Hi-Hat
            v3_freq = note_freq(C_6)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 2 else 0)
            v3_ad = 0x02
            v3_sr = 0x00

        # Construct 25-byte register block
        regs = [
            # Voice 1 (Lead)
            v1_freq & 0xFF, (v1_freq >> 8) & 0xFF,
            pw & 0xFF, (pw >> 8) & 0x0F,
            v1_gate,
            0x29, # ATK=2, DCY=9
            0xAA, # STN=10, RLS=10
            # Voice 2 (Bass)
            v2_freq & 0xFF, (v2_freq >> 8) & 0xFF,
            0x00, 0x08,
            v2_gate,
            0x18, # ATK=1, DCY=8
            0x84, # STN=8, RLS=4
            # Voice 3 (Drums)
            v3_freq & 0xFF, (v3_freq >> 8) & 0xFF,
            0x00, 0x00,
            v3_gate,
            v3_ad,
            v3_sr,
            # Filter
            0x00, 0x80, # FC
            0x00,       # RES=0, Pass all
            0x0F        # Full Volume = 15
        ]
        tb.frames.append(regs)

    return tb

def generate_track_comic_bakery():
    """Track 2: Martin Galway - Comic Bakery Style (Bouncy Funk)"""
    tb = TrackBuilder("COMIC BAKERY", "MARTIN GALWAY (1984)", bpm=140)
    # C - Am - F - G bouncy progression
    progression = [
        ([C_4, E_4, G_4, C_5], C_2),
        ([A_3, C_4, E_4, A_4], A_2),
        ([F_3, A_3, C_4, F_4], F_2),
        ([G_3, B_3, D_4, G_4], G_2)
    ]

    total_measures = 16
    frame_count = int(total_measures * 16 * tb.frames_per_step)

    for f in range(frame_count):
        step = int(f / tb.frames_per_step)
        prog_idx = (step // 8) % len(progression)
        arp_notes, bass_note = progression[prog_idx]

        # Voice 1: Ultra-fast 60Hz arpeggiator
        v1_note = arp_notes[(f) % len(arp_notes)]
        v1_freq = note_freq(v1_note)
        v1_gate = WAVE_SAW | WAVE_GATE

        # Voice 2: Syncopated Pulse Bass
        step_sub = step % 4
        frame_in_step = f % int(tb.frames_per_step)
        v2_play = (step_sub in [0, 1, 3]) and (frame_in_step < 3)
        v2_freq = note_freq(bass_note if step_sub == 0 else bass_note + 12)
        v2_gate = WAVE_PULSE | (WAVE_GATE if v2_play else 0)

        # Voice 3: Funky Beat
        step_16 = step % 16
        v3_gate = 0
        v3_freq = 0
        v3_ad = 0x09
        v3_sr = 0x00
        if step_16 in [0, 6, 10]:
            v3_freq = max(note_freq(C_3) - frame_in_step * 250, 200)
            v3_gate = WAVE_TRIANGLE | (WAVE_GATE if frame_in_step < 4 else 0)
            v3_ad = 0x02
        elif step_16 in [4, 12]:
            v3_freq = note_freq(A_4)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 4 else 0)
            v3_ad = 0x09
        else:
            v3_freq = note_freq(B_5)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 2 else 0)
            v3_ad = 0x02

        regs = [
            # Voice 1
            v1_freq & 0xFF, (v1_freq >> 8) & 0xFF,
            0x00, 0x08,
            v1_gate,
            0x1A, 0x88,
            # Voice 2
            v2_freq & 0xFF, (v2_freq >> 8) & 0xFF,
            0x00, 0x04, # Narrow PW for punchy funk
            v2_gate,
            0x08, 0x64,
            # Voice 3
            v3_freq & 0xFF, (v3_freq >> 8) & 0xFF,
            0x00, 0x00,
            v3_gate,
            v3_ad, v3_sr,
            # Filter
            0x00, 0x90, 0x00, 0x0F
        ]
        tb.frames.append(regs)

    return tb

def generate_track_cybernoid():
    """Track 3: Jeroen Tel - Cybernoid Style (High-Tech Space Arps)"""
    tb = TrackBuilder("CYBERNOID II", "JEROEN TEL (1988)", bpm=138)
    progression = [
        ([D_4, F_4, A_4, D_5, F_5, A_5], D_2), # D minor
        ([AS3, D_4, F_4, AS4, D_5, F_5], AS2), # Bb
        ([C_4, E_4, G_4, C_5, E_5, G_5], C_2), # C
        ([A_3, CS4, E_4, A_4, CS5, E_5], A_2)  # A major
    ]

    total_measures = 16
    frame_count = int(total_measures * 16 * tb.frames_per_step)

    for f in range(frame_count):
        step = int(f / tb.frames_per_step)
        prog_idx = (step // 8) % len(progression)
        arp_notes, bass_note = progression[prog_idx]

        # Voice 1: Sweeping Octave Space Arp
        v1_note = arp_notes[(f) % len(arp_notes)]
        v1_freq = note_freq(v1_note)
        pw = int(2048 + 1800 * (0.5 + 0.5 * (f % 64) / 64))
        v1_gate = (WAVE_PULSE | WAVE_SAW) | WAVE_GATE

        # Voice 2: Driving 16th Synth Bass
        frame_in_step = f % int(tb.frames_per_step)
        v2_play = (frame_in_step < 3)
        v2_freq = note_freq(bass_note)
        v2_gate = WAVE_SAW | (WAVE_GATE if v2_play else 0)

        # Voice 3: Hi-Tech Percussion
        step_16 = step % 16
        v3_gate = 0
        v3_freq = 0
        v3_ad = 0x09
        v3_sr = 0x00
        if step_16 in [0, 7, 10]:
            v3_freq = max(note_freq(C_3) - frame_in_step * 300, 180)
            v3_gate = WAVE_TRIANGLE | (WAVE_GATE if frame_in_step < 4 else 0)
            v3_ad = 0x02
        elif step_16 in [4, 12]:
            v3_freq = note_freq(GS4)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 5 else 0)
            v3_ad = 0x0A
        else:
            v3_freq = note_freq(C_6)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 2 else 0)
            v3_ad = 0x02

        regs = [
            # Voice 1
            v1_freq & 0xFF, (v1_freq >> 8) & 0xFF,
            pw & 0xFF, (pw >> 8) & 0x0F,
            v1_gate,
            0x2A, 0xAA,
            # Voice 2
            v2_freq & 0xFF, (v2_freq >> 8) & 0xFF,
            0x00, 0x08,
            v2_gate,
            0x19, 0x82,
            # Voice 3
            v3_freq & 0xFF, (v3_freq >> 8) & 0xFF,
            0x00, 0x00,
            v3_gate,
            v3_ad, v3_sr,
            # Filter
            0x00, 0x88, 0x00, 0x0F
        ]
        tb.frames.append(regs)

    return tb

def generate_track_giana():
    """Track 4: Chris Hülsbeck - The Great Giana Sisters (Melodic Anthem)"""
    tb = TrackBuilder("GIANA SISTERS", "CHRIS HUELSBECK (1987)", bpm=128)
    progression = [
        ([C_4, G_4, C_5, E_5], C_2),
        ([G_3, D_4, G_4, B_4], G_2),
        ([A_3, E_4, A_4, C_5], A_2),
        ([F_3, C_4, F_4, A_4], F_2)
    ]

    total_measures = 16
    frame_count = int(total_measures * 16 * tb.frames_per_step)

    for f in range(frame_count):
        step = int(f / tb.frames_per_step)
        prog_idx = (step // 8) % len(progression)
        arp_notes, bass_note = progression[prog_idx]

        # Voice 1: Melodic Pulse Lead
        v1_note = arp_notes[(f // 2) % len(arp_notes)]
        v1_freq = note_freq(v1_note)
        pw = 0x0800 # 50% square
        v1_gate = WAVE_PULSE | WAVE_GATE

        # Voice 2: Warm Melodic Bass
        frame_in_step = f % int(tb.frames_per_step)
        v2_play = (frame_in_step < 4)
        v2_freq = note_freq(bass_note)
        v2_gate = WAVE_TRIANGLE | (WAVE_GATE if v2_play else 0)

        # Voice 3: Classic 80s Beat
        step_16 = step % 16
        v3_gate = 0
        v3_freq = 0
        v3_ad = 0x09
        v3_sr = 0x00
        if step_16 in [0, 8]:
            v3_freq = max(note_freq(C_3) - frame_in_step * 250, 200)
            v3_gate = WAVE_TRIANGLE | (WAVE_GATE if frame_in_step < 4 else 0)
            v3_ad = 0x02
        elif step_16 in [4, 12]:
            v3_freq = note_freq(A_4)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 4 else 0)
            v3_ad = 0x08
        else:
            v3_freq = note_freq(C_6)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 2 else 0)
            v3_ad = 0x02

        regs = [
            v1_freq & 0xFF, (v1_freq >> 8) & 0xFF,
            pw & 0xFF, (pw >> 8) & 0x0F,
            v1_gate,
            0x3A, 0xCC,
            v2_freq & 0xFF, (v2_freq >> 8) & 0xFF,
            0x00, 0x00,
            v2_gate,
            0x29, 0xAA,
            v3_freq & 0xFF, (v3_freq >> 8) & 0xFF,
            0x00, 0x00,
            v3_gate,
            v3_ad, v3_sr,
            0x00, 0x90, 0x00, 0x0F
        ]
        tb.frames.append(regs)

    return tb

def generate_track_last_ninja():
    """Track 5: Ben Daglish - The Last Ninja (Atmospheric Wilderness)"""
    tb = TrackBuilder("THE LAST NINJA", "BEN DAGLISH (1987)", bpm=115)
    # Pentatonic D-minor: D, F, G, A, C
    progression = [
        ([D_4, F_4, A_4, D_5], D_2),
        ([C_4, F_4, G_4, C_5], C_2),
        ([AS3, D_4, F_4, AS4], AS2),
        ([A_3, D_4, E_4, A_4], A_2)
    ]

    total_measures = 16
    frame_count = int(total_measures * 16 * tb.frames_per_step)

    for f in range(frame_count):
        step = int(f / tb.frames_per_step)
        prog_idx = (step // 8) % len(progression)
        arp_notes, bass_note = progression[prog_idx]

        # Voice 1: Haunting Pentatonic Lead (Sawtooth)
        v1_note = arp_notes[(f // 3) % len(arp_notes)]
        v1_freq = note_freq(v1_note)
        v1_gate = WAVE_SAW | WAVE_GATE

        # Voice 2: Echo / Harmony
        v2_note = arp_notes[(f // 3 + 1) % len(arp_notes)] - 12
        v2_freq = note_freq(v2_note)
        v2_gate = WAVE_TRIANGLE | WAVE_GATE

        # Voice 3: Heavy War Drums
        step_16 = step % 16
        frame_in_step = f % int(tb.frames_per_step)
        v3_gate = 0
        v3_freq = 0
        v3_ad = 0x09
        v3_sr = 0x00
        if step_16 in [0, 3, 6, 10, 12]:
            v3_freq = max(note_freq(D_3) - frame_in_step * 200, 150)
            v3_gate = WAVE_TRIANGLE | (WAVE_GATE if frame_in_step < 5 else 0)
            v3_ad = 0x02
        elif step_16 in [8, 14]:
            v3_freq = note_freq(F_4)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 5 else 0)
            v3_ad = 0x0A
        else:
            v3_freq = note_freq(D_6)
            v3_gate = WAVE_NOISE | (WAVE_GATE if frame_in_step < 2 else 0)
            v3_ad = 0x02

        regs = [
            v1_freq & 0xFF, (v1_freq >> 8) & 0xFF,
            0x00, 0x08,
            v1_gate,
            0x29, 0xAA,
            v2_freq & 0xFF, (v2_freq >> 8) & 0xFF,
            0x00, 0x00,
            v2_gate,
            0x38, 0x88,
            v3_freq & 0xFF, (v3_freq >> 8) & 0xFF,
            0x00, 0x00,
            v3_gate,
            v3_ad, v3_sr,
            0x00, 0x80, 0x00, 0x0F
        ]
        tb.frames.append(regs)

    return tb

def write_playlist_and_tracks(dest_dir):
    """Generates all tracks and writes them to dest_dir with PLAYLIST.BIN"""
    os.makedirs(dest_dir, exist_ok=True)
    print(f"==> Populating SD Card at: {dest_dir}")

    tracks = [
        ("TRACK01.BIN", generate_track_commando()),
        ("TRACK02.BIN", generate_track_comic_bakery()),
        ("TRACK03.BIN", generate_track_cybernoid()),
        ("TRACK04.BIN", generate_track_giana()),
        ("TRACK05.BIN", generate_track_last_ninja())
    ]

    playlist_entries = []

    for filename, tb in tracks:
        out_path = os.path.join(dest_dir, filename)
        tb.export_file(out_path)
        file_size = os.path.getsize(out_path)
        sectors = (file_size + 511) // 512
        playlist_entries.append({
            'filename': filename,
            'title': tb.title,
            'artist': tb.artist,
            'sectors': sectors,
            'frames': len(tb.frames)
        })

    # Write Master INDEX.BIN (512-byte Sector)
    index_path = os.path.join(dest_dir, "INDEX.BIN")
    with open(index_path, 'wb') as f:
        # Magic: 'CHIP', Track Count: uint16
        f.write(b"CHIP")
        f.write(struct.pack('<H', len(playlist_entries)))
        f.write(b"\x00" * 10) # 16 bytes header

        # Each entry: 64 bytes
        # [0..11]  Filename (12B ASCII)
        # [12..43] Title (32B ASCII)
        # [44..59] Artist (16B ASCII)
        # [60..61] Sectors count (uint16)
        # [62..63] Reserved (uint16)
        for entry in playlist_entries:
            fn = entry['filename'].encode('ascii').ljust(12, b'\x00')
            ti = entry['title'].encode('ascii')[:32].ljust(32, b'\x00')
            ar = entry['artist'].encode('ascii')[:16].ljust(16, b'\x00')
            sec = struct.pack('<H', entry['sectors'])
            res = b'\x00\x00'
            f.write(fn + ti + ar + sec + res)

        # Pad to 512 bytes
        pad = (512 - (f.tell() % 512)) % 512
        if pad:
            f.write(b'\x00' * pad)

    print(f"  [+] Wrote Master Playlist: {index_path} ({len(playlist_entries)} tracks)")

    # Also write a human-readable PLAYLIST.TXT
    txt_path = os.path.join(dest_dir, "PLAYLIST.TXT")
    with open(txt_path, 'w') as f:
        f.write("=== COMMODORE 64 FPGA MUSIC BOX PLAYLIST ===\n\n")
        for i, entry in enumerate(playlist_entries, 1):
            f.write(f"[{i:02d}] {entry['title']} - {entry['artist']}\n")
            f.write(f"     File: {entry['filename']} ({entry['frames']} frames, ~{entry['frames']//50} sec)\n\n")

    print(f"  [+] Wrote Text Playlist: {txt_path}")
    print("==> SD Card Music Library Generation Complete!\n")

if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else "/Volumes/MUSICBOX"
    write_playlist_and_tracks(target)
