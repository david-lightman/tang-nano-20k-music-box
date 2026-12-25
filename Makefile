# ------------------------------------------------------------------------------
# Tang Nano 20K (Gowin GW2AR-18) Music Box Build Rules
# ------------------------------------------------------------------------------

PROJECT         ?= music_box
TOP             ?= top
DEVICE          ?= GW2AR-LV18QN88C8/I7
FAMILY          ?= GW2A-18C
BUILD_DIR       ?= out
CST             ?= tang_nano_20k.cst

SRCS            ?= \
	hdl_hdmi/src/audio_clock_regeneration_packet.sv \
	hdl_hdmi/src/audio_info_frame.sv \
	hdl_hdmi/src/audio_sample_packet.sv \
	hdl_hdmi/src/auxiliary_video_information_info_frame.sv \
	hdl_hdmi/src/source_product_description_info_frame.sv \
	hdl_hdmi/src/packet_picker.sv \
	hdl_hdmi/src/packet_assembler.sv \
	hdl_hdmi/src/tmds_channel.sv \
	hdl_hdmi/src/hdmi.sv \
	sid_core/sid_acc.sv \
	sid_core/sid_wave.sv \
	sid_core/sid_env.sv \
	sid_core/sid_filter.sv \
	sid_core/mos6581.sv \
	font_rom.v \
	button_ctrl.v \
	volume_scaler.v \
	retro_osd.v \
	sid_player.v \
	sd_card_stream.v \
	top.v

CONTAINER_IMAGE ?= gatemate-toolchain
ROOT_DIR        := $(abspath ../..)

.PHONY: all build bitstream flash flash-flash clean container-build

all: build

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

# When inside the container (or if native Yosys is present), build bitstream directly.
# When on the Mac host, delegate to the container.
ifeq ($(wildcard /opt/oss-cad-suite/bin/yosys),/opt/oss-cad-suite/bin/yosys)
build: bitstream
else ifneq ($(shell command -v yosys 2>/dev/null),)
build: bitstream
else
build: container-build
endif

# Containerized build using repository's oss-cad-suite container
container-build:
	podman run --rm -v "$(ROOT_DIR):/work:Z" -w "/work/tang-nano-20k/music-box" $(CONTAINER_IMAGE) make bitstream

# 1. Synthesis: Verilog -> JSON netlist via Yosys
$(BUILD_DIR)/$(PROJECT)_synth.json: $(SRCS) $(CST) | $(BUILD_DIR)
	@echo "==> [1/3] Synthesizing $(PROJECT) with Yosys (synth_gowin)..."
	yosys -ql $(BUILD_DIR)/synth.log -p "read_verilog -sv $(SRCS); synth_gowin -top $(TOP) -json $@"

# 2. Place & Route: JSON -> PnR JSON via nextpnr-himbaechel or nextpnr-gowin
$(BUILD_DIR)/$(PROJECT)_pnr.json: $(BUILD_DIR)/$(PROJECT)_synth.json
	@echo "==> [2/3] Running Place & Route..."
	@if command -v nextpnr-himbaechel >/dev/null 2>&1; then \
		nextpnr-himbaechel -r --device $(DEVICE) --vopt family=$(FAMILY) --vopt cst=$(CST) --freq 27 --json $< --write $@ --log $(BUILD_DIR)/pnr.log; \
	else \
		nextpnr-gowin --device $(DEVICE) --family $(FAMILY) --cst $(CST) --json $< --write $@ --log $(BUILD_DIR)/pnr.log; \
	fi

# 3. Bitstream Packing: PnR JSON -> .fs via gowin_pack (Apycula)
$(BUILD_DIR)/$(PROJECT).fs: $(BUILD_DIR)/$(PROJECT)_pnr.json
	@echo "==> [3/3] Packing bitstream with gowin_pack..."
	gowin_pack -d $(FAMILY) -o $@ $<
	@echo ""
	@echo "==> SUCCESS! Bitstream generated at: $@"
	@echo ""

bitstream: $(BUILD_DIR)/$(PROJECT).fs

# Flash volatile SRAM (instant, temporary)
flash: $(BUILD_DIR)/$(PROJECT).fs
	@echo "==> Loading bitstream into FPGA SRAM..."
	openFPGALoader -b tangnano20k $<

# Flash persistent SPI Flash (persists after power disconnect)
flash-flash: $(BUILD_DIR)/$(PROJECT).fs
	@echo "==> Writing bitstream into onboard SPI Flash..."
	openFPGALoader -b tangnano20k -f $<

clean:
	rm -rf $(BUILD_DIR) build
