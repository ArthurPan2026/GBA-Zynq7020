# Resolve the package identity from the verified canonical release lock.
# The GBA consumer converts XRGB8888 to the EVIP RBG AXI stream and owns its
# fixed integer nearest-neighbor scaler and full-canvas game rendering.
set evip_lock_file [file normalize [file join [file dirname [info script]] ../../ip-repo/embedded-video-ip-DEPENDENCY-LOCK.json]]
if {![file isfile $evip_lock_file]} {
    error "EmbeddedVideoIP dependency lock is missing: $evip_lock_file"
}
set evip_lock_fd [open $evip_lock_file r]
set evip_lock_text [read $evip_lock_fd]
close $evip_lock_fd
if {![regexp {"version"\s*:\s*"([^"]+)"} $evip_lock_text -> evip_expected_version]} {
    error "EmbeddedVideoIP dependency lock has no version"
}
if {![regexp {"vlnv"\s*:\s*"([^"]+)"} $evip_lock_text -> evip_vlnv]} {
    error "EmbeddedVideoIP dependency lock has no VLNV"
}
set evip_enable_720p60 1
set evip_enable_1080p30 1
set evip_enable_1080p60 1
set evip_dvi_only 0
set evip_enable_hdmi_audio 1
set evip_audio_sample_rate_hz 48000
set evip_axi_addr_width 6
set evip_colorimetry 0
set evip_ycc_range 0
set evip_control_offset 0x43010000
set evip_video_cfg_control_offset 0x43120000
set evip_video_cfg_control_range 64K
set evip_subset_converter_vlnv xilinx.com:ip:axis_subset_converter:1.1
